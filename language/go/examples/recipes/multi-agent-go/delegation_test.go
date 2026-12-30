package multi_agent_recipe

import (
	"context"
	"errors"
	"sync"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/contract04"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent/delegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

type scriptModel struct {
	started      chan struct{}
	release      chan struct{}
	err          error
	calls        int
	ignoreCancel bool
}

func (m *scriptModel) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	m.calls++
	if m.started != nil {
		select {
		case m.started <- struct{}{}:
		default:
		}
	}
	if m.release != nil {
		if m.ignoreCancel {
			<-m.release
		} else {
			select {
			case <-m.release:
			case <-ctx.Done():
				return model.Response{}, ctx.Err()
			}
		}
	}
	if m.err != nil {
		return model.Response{}, m.err
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "child result"}}, nil
}

func allowPolicy() policy.Hook {
	return policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
		return policy.Decision{Allowed: true}, nil
	})
}

func governedManager(t *testing.T, source model.Model, limits contract04.Limits) *contract04.Manager {
	t.Helper()
	root, err := contract04.NewRoot(context.Background(), source, nil, nil, nil, allowPolicy(), limits)
	if err != nil {
		t.Fatal(err)
	}
	manager, err := contract04.NewManager(root, 1, 4)
	if err != nil {
		root.Cancel()
		t.Fatal(err)
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		if err := manager.Close(ctx); err != nil {
			t.Errorf("close: %v", err)
		}
	})
	return manager
}

func launch(t *testing.T, manager *contract04.Manager, parent *contract04.Handle, prompt string) *contract04.Handle {
	t.Helper()
	handle, err := manager.Launch(parent, prompt, []string{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	return handle
}

func TestLaunchAndWaitCompletes(t *testing.T) {
	manager := governedManager(t, &scriptModel{}, contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	handle := launch(t, manager, manager.Root(), "do the work")
	finished, err := manager.Wait(context.Background(), handle)
	if err != nil {
		t.Fatal(err)
	}
	if finished.Status != delegation.SubagentCompleted || finished.Output != "child result" {
		t.Fatalf("finished = %#v", finished)
	}
}

func TestLaunchRequiresTrustedParent(t *testing.T) {
	manager := governedManager(t, &scriptModel{}, contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	if _, err := manager.Launch(nil, "run", []string{}, nil); err == nil {
		t.Fatal("nil parent accepted")
	}
	if _, err := manager.LaunchJSON(manager.Root(), []byte(`{"prompt":"run","tools":[],"depth":0}`)); err == nil {
		t.Fatal("depth reset accepted")
	}
}

func TestFailureStatus(t *testing.T) {
	manager := governedManager(t, &scriptModel{err: errors.New("child failed")}, contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	handle := launch(t, manager, manager.Root(), "do the work")
	finished, err := manager.Wait(context.Background(), handle)
	if err != nil {
		t.Fatal(err)
	}
	if finished.Status != delegation.SubagentFailed || finished.Error == "" {
		t.Fatalf("finished = %#v", finished)
	}
}

func TestCancelRunningTask(t *testing.T) {
	model := &scriptModel{started: make(chan struct{}, 1), release: make(chan struct{})}
	manager := governedManager(t, model, contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	handle := launch(t, manager, manager.Root(), "wait")
	select {
	case <-model.started:
	case <-time.After(2 * time.Second):
		t.Fatal("model did not start")
	}
	if err := manager.Cancel(handle); err != nil {
		t.Fatal(err)
	}
	finished, err := manager.Wait(context.Background(), handle)
	if err != nil {
		t.Fatal(err)
	}
	if finished.Status != delegation.SubagentCanceled || finished.Output != "" {
		t.Fatalf("finished = %#v", finished)
	}
}

func TestCloseBoundedWhileRunning(t *testing.T) {
	model := &scriptModel{started: make(chan struct{}, 1), release: make(chan struct{}), ignoreCancel: true}
	root, err := contract04.NewRoot(context.Background(), model, nil, nil, nil, allowPolicy(),
		contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	if err != nil {
		t.Fatal(err)
	}
	manager, err := contract04.NewManager(root, 1, 2)
	if err != nil {
		t.Fatal(err)
	}
	handle, err := manager.Launch(manager.Root(), "hold", []string{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	select {
	case <-model.started:
	case <-time.After(2 * time.Second):
		t.Fatal("model did not start")
	}
	short, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if err := manager.Close(short); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("close error = %v, want deadline exceeded", err)
	}
	close(model.release)
	done, err := manager.Wait(context.Background(), handle)
	if err != nil || done.Status != delegation.SubagentCanceled || done.Output != "" {
		t.Fatalf("task after close = %#v %v", done, err)
	}
	if err := manager.Close(context.Background()); err != nil {
		t.Fatal(err)
	}
}

func TestSharedModelBudget(t *testing.T) {
	model := &scriptModel{}
	manager := governedManager(t, model, contract04.Limits{ChildRuns: 3, ModelCalls: 2, MaxDepth: 1})
	first := launch(t, manager, manager.Root(), "one")
	second := launch(t, manager, manager.Root(), "two")
	var wg sync.WaitGroup
	statuses := make([]delegation.SubagentStatus, 2)
	for index, handle := range []*contract04.Handle{first, second} {
		wg.Add(1)
		go func(index int, handle *contract04.Handle) {
			defer wg.Done()
			task, _ := manager.Wait(context.Background(), handle)
			statuses[index] = task.Status
		}(index, handle)
	}
	wg.Wait()
	completed, failed := 0, 0
	for _, status := range statuses {
		switch status {
		case delegation.SubagentCompleted:
			completed++
		case delegation.SubagentFailed:
			failed++
		default:
			t.Fatalf("unexpected status %s", status)
		}
	}
	if model.calls != 2 || completed > 2 || failed+completed != 2 {
		t.Fatalf("calls=%d statuses=%v", model.calls, statuses)
	}
}

func TestWaitContextCanceled(t *testing.T) {
	model := &scriptModel{started: make(chan struct{}, 1), release: make(chan struct{})}
	manager := governedManager(t, model, contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	handle := launch(t, manager, manager.Root(), "wait")
	select {
	case <-model.started:
	case <-time.After(2 * time.Second):
		t.Fatal("model did not start")
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := manager.Wait(ctx, handle); !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v, want context.Canceled", err)
	}
	_ = manager.Cancel(handle)
	close(model.release)
	_, _ = manager.Wait(context.Background(), handle)
}

func TestWaitUnknownHandle(t *testing.T) {
	manager := governedManager(t, &scriptModel{}, contract04.Limits{ChildRuns: 2, ModelCalls: 4, MaxDepth: 1})
	if _, err := manager.Wait(context.Background(), nil); err == nil {
		t.Fatal("nil handle accepted")
	}
	if _, err := manager.Wait(context.Background(), manager.Root()); err == nil {
		t.Fatal("root handle accepted as child")
	}
}
