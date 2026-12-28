package governeddelegation

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent/delegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type runnerFunc func(context.Context, delegation.SubagentRequest) (delegation.SubagentResult, error)

func (f runnerFunc) Run(ctx context.Context, req delegation.SubagentRequest) (delegation.SubagentResult, error) {
	return f(ctx, req)
}

func testContext(t *testing.T) context.Context {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	t.Cleanup(cancel)
	return ctx
}

func managed(t *testing.T, n *Node, workers, capacity int) *Manager {
	t.Helper()
	m, err := NewManager(n, workers, capacity)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := m.Close(ctx); err != nil {
			t.Error(err)
		}
	})
	return m
}

func TestQueuedCancellationNeverEntersNativeRunner(t *testing.T) {
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{ChildRuns: 1, ModelCalls: 1, MaxDepth: 1})
	claimed, gate := make(chan struct{}), make(chan struct{})
	var first, release sync.Once
	var entries atomic.Int32
	runner := runnerFunc(func(ctx context.Context, req delegation.SubagentRequest) (delegation.SubagentResult, error) {
		entries.Add(1)
		return (nativeRunner{}).Run(ctx, req)
	})
	m, err := newManager(n, 1, 2, runner, func() {
		first.Do(func() { close(claimed) })
		<-gate
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		release.Do(func() { close(gate) })
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := m.Close(ctx); err != nil {
			t.Error(err)
		}
	})
	h, err := m.LaunchJSON(m.Root(), []byte(`{"prompt":"run","tools":[]}`))
	if err != nil {
		t.Fatal(err)
	}
	ctx := testContext(t)
	select {
	case <-claimed:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if err := m.Cancel(h); err != nil {
		t.Fatal(err)
	}
	task, err := m.Wait(ctx, h)
	if err != nil || task.Status != delegation.SubagentCanceled {
		t.Fatalf("queued cancellation: %+v %v", task, err)
	}
	release.Do(func() { close(gate) })
	if err := m.Close(ctx); err != nil {
		t.Fatal(err)
	}
	if entries.Load() != 0 || n.Usage() != [3]int{1, 0, 0} {
		t.Fatalf("runner entries=%d usage=%v", entries.Load(), n.Usage())
	}
}

func TestManagerNativeRunsShareLedger(t *testing.T) {
	n, effect := root(t, modelFunc(toolRequest), policyFunc(allow), Limits{ChildRuns: 32, ModelCalls: 64, ToolCalls: 1, MaxDepth: 2})
	m := managed(t, n, 8, 32)
	var handles []*Handle
	for i := 0; i < 32; i++ {
		h, err := m.LaunchJSON(m.Root(), []byte(`{"prompt":"read","tools":["read"]}`))
		if err != nil {
			t.Fatal(err)
		}
		handles = append(handles, h)
	}
	ctx := testContext(t)
	var completed, failed int
	for _, h := range handles {
		task, err := m.Wait(ctx, h)
		if err != nil {
			t.Fatal(err)
		}
		switch task.Status {
		case delegation.SubagentCompleted:
			completed++
		case delegation.SubagentFailed:
			failed++
		default:
			t.Fatalf("unexpected status: %+v", task)
		}
	}
	if completed != 1 || failed != 31 || effect.effects.Load() != 1 || n.Usage() != [3]int{32, 33, 1} {
		t.Fatalf("completed=%d failed=%d effects=%d usage=%v", completed, failed, effect.effects.Load(), n.Usage())
	}
}

func TestManagerRejectsForgedParentAndResetBeforeAdmission(t *testing.T) {
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{ChildRuns: 2, ModelCalls: 1, MaxDepth: 2})
	m := managed(t, n, 1, 2)
	for _, fake := range []*Handle{nil, {manager: m, node: n, id: "root"}, {manager: m, node: n, id: "unknown"}} {
		if _, err := m.Launch(fake, "run", nil, nil); !errors.Is(err, errParent) {
			t.Fatalf("forged parent accepted: %v", err)
		}
	}
	for _, field := range []string{`"depth":0`, `"limits":{"toolCalls":99}`, `"allowNoPolicy":true`, `"parent":"root"`} {
		raw := []byte(`{"prompt":"run","tools":[],` + field + `}`)
		if _, err := m.LaunchJSON(m.Root(), raw); !errors.Is(err, errReset) {
			t.Fatalf("reset accepted: %s %v", field, err)
		}
	}
	if n.Usage() != [3]int{} {
		t.Fatalf("rejected request charged: %v", n.Usage())
	}
}

func TestManagerCancellationPropagatesToRunningDescendant(t *testing.T) {
	entered := make(chan struct{})
	source := modelFunc(func(ctx context.Context, req model.Request) (model.Response, error) {
		if req.Messages[len(req.Messages)-1].Content == "parent" {
			return complete(ctx, req)
		}
		close(entered)
		<-ctx.Done()
		return model.Response{}, ctx.Err()
	})
	n, _ := root(t, source, policyFunc(allow), Limits{ChildRuns: 2, ModelCalls: 2, MaxDepth: 2})
	m := managed(t, n, 1, 2)
	parent, err := m.Launch(m.Root(), "parent", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx := testContext(t)
	parentTask, err := m.Wait(ctx, parent)
	if err != nil || parentTask.Status != delegation.SubagentCompleted {
		t.Fatalf("parent: %+v %v", parentTask, err)
	}
	child, err := m.Launch(parent, "run", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	select {
	case <-entered:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if err := m.Cancel(parent); err != nil {
		t.Fatal(err)
	}
	task, err := m.Wait(ctx, child)
	if err != nil || task.Status != delegation.SubagentCanceled || task.Output != "" {
		t.Fatalf("descendant: %+v %v", task, err)
	}
	if n.Usage() != [3]int{2, 2, 0} {
		t.Fatalf("started call refunded: %v", n.Usage())
	}
}

func TestManagerCloseIsBoundedForUncooperativeCall(t *testing.T) {
	entered, release := make(chan struct{}), make(chan struct{})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	n, _ := root(t, modelFunc(func(context.Context, model.Request) (model.Response, error) {
		close(entered)
		<-release
		return complete(context.Background(), model.Request{})
	}), policyFunc(allow), Limits{ChildRuns: 2, ModelCalls: 1, MaxDepth: 1})
	m, err := NewManager(n, 1, 2)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		once.Do(func() { close(release) })
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := m.Close(ctx); err != nil {
			t.Error(err)
		}
	})
	running, err := m.Launch(m.Root(), "run", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx := testContext(t)
	select {
	case <-entered:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	queued, err := m.Launch(m.Root(), "queued", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	expired, cancel := context.WithCancel(context.Background())
	cancel()
	if err := m.Close(expired); !errors.Is(err, context.Canceled) {
		t.Fatalf("close pretended to stop remote call: %v", err)
	}
	task, err := m.Wait(ctx, queued)
	if err != nil || task.Status != delegation.SubagentCanceled {
		t.Fatalf("queued shutdown: %+v %v", task, err)
	}
	if _, err := m.Wait(expired, running); !errors.Is(err, context.Canceled) {
		t.Fatalf("running call reported stopped early: %v", err)
	}
	once.Do(func() { close(release) })
	if err := m.Close(ctx); err != nil {
		t.Fatal(err)
	}
	task, err = m.Wait(ctx, running)
	if err != nil || task.Status != delegation.SubagentCanceled || task.Output != "" || n.Usage() != [3]int{2, 1, 0} {
		t.Fatalf("late completion: %+v %v usage=%v", task, err, n.Usage())
	}
}

func TestQueueCapacityRejectsBeforeAdmission(t *testing.T) {
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{ChildRuns: 3, ModelCalls: 3, MaxDepth: 1})
	claimed, gate := make(chan struct{}), make(chan struct{})
	var first, release sync.Once
	m, err := newManager(n, 1, 1, nativeRunner{}, func() {
		first.Do(func() { close(claimed) })
		<-gate
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		m.shutdown()
		release.Do(func() { close(gate) })
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := m.Close(ctx); err != nil {
			t.Error(err)
		}
	})
	if _, err := m.Launch(m.Root(), "first", nil, nil); err != nil {
		t.Fatal(err)
	}
	ctx := testContext(t)
	select {
	case <-claimed:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if _, err := m.Launch(m.Root(), "second", nil, nil); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Launch(m.Root(), "third", nil, nil); err == nil {
		t.Fatal("full queue accepted another admission")
	}
	if n.Usage() != [3]int{2, 0, 0} {
		t.Fatalf("queue rejection charged admission: %v", n.Usage())
	}
}

func TestQueuedCancelReleasesQueueCapacity(t *testing.T) {
	started, release := make(chan struct{}), make(chan struct{})
	var once sync.Once
	source := modelFunc(func(ctx context.Context, req model.Request) (model.Response, error) {
		once.Do(func() { close(started) })
		<-release
		return complete(ctx, req)
	})
	n, _ := root(t, source, policyFunc(allow), Limits{ChildRuns: 4, ModelCalls: 4, MaxDepth: 1})
	m, err := newManager(n, 1, 1, nativeRunner{}, nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx := testContext(t)
	first, err := m.Launch(m.Root(), "first", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	second, err := m.Launch(m.Root(), "second", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := m.Cancel(second); err != nil {
		t.Fatal(err)
	}
	if task, err := m.Wait(ctx, second); err != nil || task.Status != delegation.SubagentCanceled {
		t.Fatalf("second cancellation: %+v %v", task, err)
	}
	third, err := m.Launch(m.Root(), "third", nil, nil)
	if err != nil {
		t.Fatalf("queued cancel did not release capacity: %v", err)
	}
	close(release)
	if task, err := m.Wait(ctx, first); err != nil || task.Status != delegation.SubagentCompleted {
		t.Fatalf("first completion: %+v %v", task, err)
	}
	if task, err := m.Wait(ctx, third); err != nil || task.Status != delegation.SubagentCompleted {
		t.Fatalf("third completion: %+v %v", task, err)
	}
	if n.Usage() != [3]int{3, 2, 0} {
		t.Fatalf("usage = %v", n.Usage())
	}
	if err := m.Close(ctx); err != nil {
		t.Fatal(err)
	}
}

func TestRunningCancelWaitsForRunnerExit(t *testing.T) {
	started, release := make(chan struct{}), make(chan struct{})
	runner := runnerFunc(func(ctx context.Context, req delegation.SubagentRequest) (delegation.SubagentResult, error) {
		close(started)
		<-release
		return delegation.SubagentResult{Output: "late"}, nil
	})
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{ChildRuns: 2, ModelCalls: 2, MaxDepth: 1})
	m, err := newManager(n, 1, 2, runner, nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx := testContext(t)
	h, err := m.Launch(m.Root(), "hold", nil, nil)
	if err != nil {
		t.Fatal(err)
	}
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	if err := m.Cancel(h); err != nil {
		t.Fatal(err)
	}
	short, cancel := context.WithTimeout(ctx, 100*time.Millisecond)
	_, err = m.Wait(short, h)
	cancel()
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("wait did not report incomplete: %v", err)
	}
	close(release)
	task, err := m.Wait(ctx, h)
	if err != nil || task.Status != delegation.SubagentCanceled || task.Output != "" {
		t.Fatalf("canceled task: %+v %v", task, err)
	}
	if err := m.Close(ctx); err != nil {
		t.Fatal(err)
	}
}

func TestManagerInvalidHandlesAndConstruction(t *testing.T) {
	n, _ := root(t, modelFunc(complete), policyFunc(allow), Limits{})
	for _, root := range []*Node{nil, {}} {
		if _, err := NewManager(root, 1, 1); !errors.Is(err, errInput) {
			t.Fatalf("invalid root: %v", err)
		}
	}
	for _, sizes := range [][2]int{{0, 1}, {1, 0}, {-1, 1}, {1025, 1}, {1, 65537}} {
		if _, err := NewManager(n, sizes[0], sizes[1]); !errors.Is(err, errInput) {
			t.Fatalf("invalid sizes %v: %v", sizes, err)
		}
	}
	m := managed(t, n, 1, 1)
	if err := m.Cancel(nil); !errors.Is(err, errParent) {
		t.Fatal(err)
	}
	if _, err := m.Wait(context.Background(), m.Root()); !errors.Is(err, errParent) {
		t.Fatal(err)
	}
	if _, err := (nativeRunner{}).Run(context.Background(), delegation.SubagentRequest{}); !errors.Is(err, errParent) {
		t.Fatal(err)
	}
	var nilContext context.Context
	if _, err := New(nilContext, modelFunc(complete), nil, nil, nil, policyFunc(allow), Limits{}); !errors.Is(err, errInput) {
		t.Fatal(err)
	}
}
