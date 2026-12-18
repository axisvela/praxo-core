package delegation

import (
	"context"
	"errors"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type fakeSubRunner struct {
	once    sync.Once
	started chan struct{}
	release chan struct{}
	mu      sync.Mutex
	updates []string
	calls   atomic.Int32
}

func newFakeSubRunner() *fakeSubRunner {
	return &fakeSubRunner{started: make(chan struct{}), release: make(chan struct{})}
}

func (r *fakeSubRunner) Run(ctx context.Context, req SubagentRequest) (SubagentResult, error) {
	r.calls.Add(1)
	r.once.Do(func() { close(r.started) })
	select {
	case <-r.release:
		return SubagentResult{TaskID: "task", AgentID: req.AgentID, Output: "child result"}, nil
	case <-ctx.Done():
		return SubagentResult{}, ctx.Err()
	}
}

func (r *fakeSubRunner) Update(_ context.Context, taskID, prompt string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.updates = append(r.updates, taskID+":"+prompt)
	return nil
}

type stubbornSubRunner struct {
	once    sync.Once
	started chan struct{}
	release chan struct{}
	calls   atomic.Int32
}

func newStubbornSubRunner() *stubbornSubRunner {
	return &stubbornSubRunner{started: make(chan struct{}), release: make(chan struct{})}
}

func (r *stubbornSubRunner) Run(_ context.Context, req SubagentRequest) (SubagentResult, error) {
	r.calls.Add(1)
	r.once.Do(func() { close(r.started) })
	<-r.release
	return SubagentResult{TaskID: "task", AgentID: req.AgentID, Output: "completed despite cancel"}, nil
}

func (r *stubbornSubRunner) Update(context.Context, string, string) error {
	return nil
}

func waitStatus(t *testing.T, m *SubagentManager, id string, want SubagentStatus) SubagentTask {
	t.Helper()
	deadline := time.Now().Add(3 * time.Second)
	for {
		task, ok := m.Check(id)
		if !ok {
			t.Fatalf("task %s missing", id)
		}
		if task.Status == want {
			return task
		}
		if time.Now().After(deadline) {
			t.Fatalf("task status = %s, want %s", task.Status, want)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestSubagentManagerCompletes(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child", Prompt: "work"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	close(r.release)
	done := waitStatus(t, m, task.ID, SubagentCompleted)
	if done.Output != "child result" {
		t.Fatalf("output = %q", done.Output)
	}
}

func TestSubagentManagerCancel(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	if err := m.Cancel(task.ID); err != nil {
		t.Fatal(err)
	}
	waitStatus(t, m, task.ID, SubagentCanceled)
}

func TestSubagentManagerCancelQueuedNeverRuns(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	entered := make(chan struct{})
	release := make(chan struct{})
	m.beforeClaim = func() {
		close(entered)
		<-release
	}
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-entered
	if err := m.Cancel(task.ID); err != nil {
		t.Fatal(err)
	}
	queued, ok := m.Check(task.ID)
	if !ok || queued.Status != SubagentCanceled {
		t.Fatalf("task = %#v", queued)
	}
	close(release)
	m.wg.Wait()
	if r.calls.Load() != 0 {
		t.Fatalf("runner calls = %d, want 0", r.calls.Load())
	}
	done, err := m.Wait(context.Background(), task.ID)
	if err != nil {
		t.Fatal(err)
	}
	if done.Status != SubagentCanceled {
		t.Fatalf("status = %s, want canceled", done.Status)
	}
}

func TestSubagentManagerCancelRunningWaitsForRunnerExit(t *testing.T) {
	r := newStubbornSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	if err := m.Cancel(task.ID); err != nil {
		t.Fatal(err)
	}
	running, ok := m.Check(task.ID)
	if !ok || running.Status != SubagentRunning {
		t.Fatalf("task = %#v, want running", running)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if _, err := m.Wait(ctx, task.ID); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("wait error = %v, want deadline exceeded", err)
	}
	close(r.release)
	m.wg.Wait()
	done, err := m.Wait(context.Background(), task.ID)
	if err != nil {
		t.Fatal(err)
	}
	if done.Status != SubagentCanceled {
		t.Fatalf("status = %s, want canceled", done.Status)
	}
}

func TestSubagentManagerUpdateAfterCancelFails(t *testing.T) {
	r := newStubbornSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	if err := m.Cancel(task.ID); err != nil {
		t.Fatal(err)
	}
	if err := m.Update(context.Background(), task.ID, "late"); err == nil {
		t.Fatal("expected an error updating a canceling task")
	}
	close(r.release)
	m.wg.Wait()
}

func TestSubagentManagerUpdate(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	defer close(r.release)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	if err := m.Update(context.Background(), task.ID, "steer"); err != nil {
		t.Fatal(err)
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.updates) != 1 || r.updates[0] != task.ID+":steer" {
		t.Fatalf("updates = %v", r.updates)
	}
}

func TestSubagentManagerListFiltersParent(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	defer close(r.release)
	a, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p1", AgentID: "a"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p2", AgentID: "b"}); err != nil {
		t.Fatal(err)
	}
	list := m.List("p1")
	if len(list) != 1 || list[0].ID != a.ID {
		t.Fatalf("list = %+v", list)
	}
}

func TestSubagentManagerCancelAfterCompletedIsNoop(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	close(r.release)
	waitStatus(t, m, task.ID, SubagentCompleted)
	if err := m.Cancel(task.ID); err != nil {
		t.Fatal(err)
	}
	got, ok := m.Check(task.ID)
	if !ok || got.Status != SubagentCompleted || got.Output != "child result" {
		t.Fatalf("task = %#v", got)
	}
}

func TestSubagentManagerUpdateTerminalFails(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	close(r.release)
	waitStatus(t, m, task.ID, SubagentCompleted)
	if err := m.Update(context.Background(), task.ID, "late"); err == nil {
		t.Fatal("expected an error updating a completed task")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.updates) != 0 {
		t.Fatalf("updates = %v", r.updates)
	}
}

func TestSubagentManagerPrune(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	close(r.release)
	waitStatus(t, m, task.ID, SubagentCompleted)
	if removed := m.Prune(0); removed != 1 {
		t.Fatalf("removed = %d", removed)
	}
	if _, ok := m.Check(task.ID); ok {
		t.Fatal("completed task was not pruned")
	}
}

func TestSubagentManagerPruneKeepsRunning(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	defer close(r.release)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	if removed := m.Prune(0); removed != 0 {
		t.Fatalf("removed = %d", removed)
	}
	if _, ok := m.Check(task.ID); !ok {
		t.Fatal("running task was pruned")
	}
}

func TestSubagentManagerWait(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	go func() {
		time.Sleep(10 * time.Millisecond)
		close(r.release)
	}()
	done, err := m.Wait(context.Background(), task.ID)
	if err != nil {
		t.Fatal(err)
	}
	if done.Status != SubagentCompleted || done.Output != "child result" {
		t.Fatalf("task = %#v", done)
	}
}

func TestSubagentManagerWaitContextCanceled(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := m.Wait(ctx, task.ID); !errors.Is(err, context.Canceled) {
		t.Fatalf("err = %v", err)
	}
	if err := m.Cancel(task.ID); err != nil {
		t.Fatal(err)
	}
}

func TestSubagentManagerWaitUnknown(t *testing.T) {
	if _, err := NewSubagentManager(newFakeSubRunner()).Wait(context.Background(), "missing"); err == nil {
		t.Fatal("expected an error")
	}
}

func TestSubagentManagerWaitAllWaitersSeeTerminalSnapshotAfterPrune(t *testing.T) {
	r := newFakeSubRunner()
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started

	const waiters = 4
	type outcome struct {
		task SubagentTask
		err  error
	}
	results := make(chan outcome, waiters)
	var launched sync.WaitGroup
	launched.Add(waiters)
	for i := 0; i < waiters; i++ {
		go func() {
			launched.Done()
			done, err := m.Wait(context.Background(), task.ID)
			results <- outcome{task: done, err: err}
		}()
	}
	launched.Wait()
	time.Sleep(20 * time.Millisecond)
	close(r.release)
	waitStatus(t, m, task.ID, SubagentCompleted)
	if removed := m.Prune(0); removed != 1 {
		t.Fatalf("removed = %d", removed)
	}
	for i := 0; i < waiters; i++ {
		select {
		case result := <-results:
			if result.err != nil {
				t.Fatal(result.err)
			}
			if result.task.Status != SubagentCompleted || result.task.Output != "child result" {
				t.Fatalf("waiter task = %#v", result.task)
			}
		case <-time.After(3 * time.Second):
			t.Fatal("waiter did not return")
		}
	}
	if _, ok := m.Check(task.ID); ok {
		t.Fatal("completed task was not pruned")
	}
}

type taskIDRunner struct {
	started chan struct{}
	release chan struct{}
	got     chan string
}

func (r *taskIDRunner) Run(_ context.Context, req SubagentRequest) (SubagentResult, error) {
	r.got <- req.TaskID
	close(r.started)
	<-r.release
	return SubagentResult{TaskID: req.TaskID, AgentID: req.AgentID, Output: "ok"}, nil
}

func (r *taskIDRunner) Update(context.Context, string, string) error { return nil }

func TestSubagentManagerPassesTaskIDToRunner(t *testing.T) {
	r := &taskIDRunner{
		started: make(chan struct{}),
		release: make(chan struct{}),
		got:     make(chan string, 1),
	}
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	if got := <-r.got; got != task.ID {
		t.Fatalf("runner task id = %q, want %q", got, task.ID)
	}
	close(r.release)
	waitStatus(t, m, task.ID, SubagentCompleted)
}

func TestSubagentManagerAlreadyCanceledParentNeverRuns(t *testing.T) {
	r := newStubbornSubRunner()
	m := NewSubagentManager(r)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	task, err := m.Launch(ctx, SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	m.wg.Wait()
	if r.calls.Load() != 0 {
		t.Fatalf("runner calls = %d, want 0", r.calls.Load())
	}
	done, err := m.Wait(context.Background(), task.ID)
	if err != nil {
		t.Fatal(err)
	}
	if done.Status != SubagentCanceled {
		t.Fatalf("status = %s, want canceled", done.Status)
	}
}

type captureCtxRunner struct {
	started chan struct{}
	release chan struct{}
	ctx     chan context.Context
}

func (r *captureCtxRunner) Run(ctx context.Context, _ SubagentRequest) (SubagentResult, error) {
	r.ctx <- ctx
	close(r.started)
	<-r.release
	return SubagentResult{Output: "done"}, nil
}

func (r *captureCtxRunner) Update(context.Context, string, string) error { return nil }

func TestSubagentManagerReleasesRunnerContext(t *testing.T) {
	r := &captureCtxRunner{
		started: make(chan struct{}),
		release: make(chan struct{}),
		ctx:     make(chan context.Context, 1),
	}
	m := NewSubagentManager(r)
	task, err := m.Launch(context.Background(), SubagentRequest{ParentSessionID: "p", AgentID: "child"})
	if err != nil {
		t.Fatal(err)
	}
	<-r.started
	runCtx := <-r.ctx
	close(r.release)
	waitStatus(t, m, task.ID, SubagentCompleted)
	m.wg.Wait()
	select {
	case <-runCtx.Done():
	default:
		t.Fatal("runner context was not canceled after completion")
	}
}
