package delegation

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"sync"
	"sync/atomic"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

// SubagentMode selects how a child run receives context.
type SubagentMode string

const (
	// SubagentIsolated starts the child with only the request prompt/context.
	SubagentIsolated SubagentMode = "isolated"
	// SubagentFork starts the child with the parent's full message history.
	SubagentFork SubagentMode = "fork"
)

// SubagentStatus is the lifecycle state of one delegated task.
type SubagentStatus string

// Subagent task statuses.
const (
	SubagentQueued    SubagentStatus = "queued"
	SubagentRunning   SubagentStatus = "running"
	SubagentCompleted SubagentStatus = "completed"
	SubagentFailed    SubagentStatus = "failed"
	SubagentCanceled  SubagentStatus = "canceled"
)

// SubagentRequest describes one delegated child run.
type SubagentRequest struct {
	ParentSessionID string
	AgentID         string
	TaskID          string
	Prompt          string
	Context         map[string]any
	Mode            SubagentMode
	History         []model.Message
}

// SubagentResult is the outcome of one child run.
type SubagentResult struct {
	TaskID  string
	AgentID string
	Output  string
	Usage   model.Usage
}

// SubagentRunner executes a delegated child run.
type SubagentRunner interface {
	Run(ctx context.Context, req SubagentRequest) (SubagentResult, error)
}

// ControllableRunner optionally supports mid-flight steering.
type ControllableRunner interface {
	SubagentRunner
	Update(ctx context.Context, taskID, prompt string) error
}

// SubagentTask is the observable state of one delegated task.
type SubagentTask struct {
	ID              string         `json:"id"`
	ParentSessionID string         `json:"parentSessionId"`
	AgentID         string         `json:"agentId"`
	Mode            SubagentMode   `json:"mode"`
	Status          SubagentStatus `json:"status"`
	Output          string         `json:"output,omitempty"`
	Error           string         `json:"error,omitempty"`
	CreatedAt       time.Time      `json:"createdAt"`
	UpdatedAt       time.Time      `json:"updatedAt"`
}

// ErrSubagentUpdateUnsupported reports that a runner cannot accept an update.
var ErrSubagentUpdateUnsupported = errors.New("agent: subagent update unsupported")

type subagentState struct {
	task            SubagentTask
	cancel          context.CancelFunc
	done            chan struct{}
	cancelRequested bool
}

// SubagentManager owns asynchronous delegated tasks over a SubagentRunner.
type SubagentManager struct {
	runner      SubagentRunner
	mu          sync.Mutex
	tasks       map[string]*subagentState
	seq         atomic.Uint64
	wg          sync.WaitGroup
	beforeClaim func()
}

// NewSubagentManager returns a manager over runner.
func NewSubagentManager(runner SubagentRunner) *SubagentManager {
	return &SubagentManager{runner: runner, tasks: make(map[string]*subagentState)}
}

// Launch starts a child run and returns its initial task state.
func (m *SubagentManager) Launch(ctx context.Context, req SubagentRequest) (SubagentTask, error) {
	if m.runner == nil {
		return SubagentTask{}, errors.New("agent: subagent runner is required")
	}
	if req.ParentSessionID == "" || req.AgentID == "" {
		return SubagentTask{}, errors.New("agent: subagent parent session and agent id are required")
	}
	if req.Mode == "" {
		req.Mode = SubagentIsolated
	}
	now := time.Now().UTC()
	id := fmt.Sprintf("subagent-%d", m.seq.Add(1))
	req.TaskID = id
	runCtx, cancel := context.WithCancel(ctx)
	task := SubagentTask{
		ID: id, ParentSessionID: req.ParentSessionID, AgentID: req.AgentID,
		Mode: req.Mode, Status: SubagentQueued, CreatedAt: now, UpdatedAt: now,
	}
	m.mu.Lock()
	m.tasks[id] = &subagentState{task: task, cancel: cancel, done: make(chan struct{})}
	m.mu.Unlock()

	m.wg.Add(1)
	go func() {
		defer m.wg.Done()
		defer cancel()
		if m.beforeClaim != nil {
			m.beforeClaim()
		}
		m.mu.Lock()
		current, ok := m.tasks[id]
		if !ok || terminal(current.task.Status) {
			m.mu.Unlock()
			return
		}
		if runCtx.Err() != nil || current.cancelRequested {
			current.task.Status = SubagentCanceled
			current.task.UpdatedAt = time.Now().UTC()
			closeDone(current)
			m.mu.Unlock()
			return
		}
		current.task.Status = SubagentRunning
		current.task.UpdatedAt = time.Now().UTC()
		m.mu.Unlock()

		res, err := m.runner.Run(runCtx, req)

		m.mu.Lock()
		current, ok = m.tasks[id]
		if !ok || terminal(current.task.Status) {
			m.mu.Unlock()
			return
		}
		if runCtx.Err() != nil || current.cancelRequested {
			current.task.Status = SubagentCanceled
			current.task.Output = ""
			current.task.Error = ""
		} else if err != nil {
			current.task.Status = SubagentFailed
			current.task.Output = ""
			current.task.Error = err.Error()
		} else {
			current.task.Status = SubagentCompleted
			current.task.Output = res.Output
			current.task.Error = ""
		}
		current.task.UpdatedAt = time.Now().UTC()
		closeDone(current)
		m.mu.Unlock()
	}()
	task, _ = m.Check(id)
	return task, nil
}

// Check returns the current state of a task.
func (m *SubagentManager) Check(taskID string) (SubagentTask, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	st, ok := m.tasks[taskID]
	if !ok {
		return SubagentTask{}, false
	}
	return st.task, true
}

// Wait blocks until a task reaches a terminal state or ctx is done.
func (m *SubagentManager) Wait(ctx context.Context, taskID string) (SubagentTask, error) {
	m.mu.Lock()
	st, ok := m.tasks[taskID]
	if !ok {
		m.mu.Unlock()
		return SubagentTask{}, fmt.Errorf("agent: unknown subagent task %q", taskID)
	}
	if terminal(st.task.Status) || st.done == nil {
		task := st.task
		m.mu.Unlock()
		return task, nil
	}
	done := st.done
	m.mu.Unlock()
	select {
	case <-done:
		m.mu.Lock()
		task := st.task
		m.mu.Unlock()
		return task, nil
	case <-ctx.Done():
		return SubagentTask{}, ctx.Err()
	}
}

// Update forwards a mid-flight steering prompt when the runner supports it.
func (m *SubagentManager) Update(ctx context.Context, taskID, prompt string) error {
	runner, ok := m.runner.(ControllableRunner)
	if !ok {
		return ErrSubagentUpdateUnsupported
	}
	m.mu.Lock()
	st, exists := m.tasks[taskID]
	if !exists {
		m.mu.Unlock()
		return fmt.Errorf("agent: unknown subagent task %q", taskID)
	}
	if st.task.Status != SubagentRunning || st.cancelRequested {
		status := string(st.task.Status)
		if st.cancelRequested {
			status = "canceling"
		}
		m.mu.Unlock()
		return fmt.Errorf("agent: subagent task %q is not running (%s)", taskID, status)
	}
	m.mu.Unlock()
	return runner.Update(ctx, taskID, prompt)
}

// Cancel requests cancellation. A queued task is canceled before the runner
// starts. A running task is reported canceled only after the runner returns.
func (m *SubagentManager) Cancel(taskID string) error {
	m.mu.Lock()
	st, ok := m.tasks[taskID]
	if !ok {
		m.mu.Unlock()
		return fmt.Errorf("agent: unknown subagent task %q", taskID)
	}
	if terminal(st.task.Status) {
		m.mu.Unlock()
		return nil
	}
	st.cancel()
	st.task.UpdatedAt = time.Now().UTC()
	if st.task.Status == SubagentQueued {
		st.task.Status = SubagentCanceled
		closeDone(st)
		m.mu.Unlock()
		return nil
	}
	st.cancelRequested = true
	m.mu.Unlock()
	return nil
}

// Prune removes terminal tasks that have not changed for olderThan. A zero
// duration removes all terminal tasks.
func (m *SubagentManager) Prune(olderThan time.Duration) int {
	cutoff := time.Now().UTC()
	if olderThan > 0 {
		cutoff = cutoff.Add(-olderThan)
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	removed := 0
	for id, st := range m.tasks {
		if terminal(st.task.Status) && !st.task.UpdatedAt.After(cutoff) {
			delete(m.tasks, id)
			removed++
		}
	}
	return removed
}

// List returns tasks for a parent session, oldest first. An empty parent
// session returns all tasks.
func (m *SubagentManager) List(parentSessionID string) []SubagentTask {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]SubagentTask, 0, len(m.tasks))
	for _, st := range m.tasks {
		if parentSessionID != "" && st.task.ParentSessionID != parentSessionID {
			continue
		}
		out = append(out, st.task)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt.Before(out[j].CreatedAt) })
	return out
}

func closeDone(st *subagentState) {
	if st.done != nil {
		close(st.done)
		st.done = nil
	}
}

func terminal(status SubagentStatus) bool {
	return status == SubagentCompleted || status == SubagentFailed || status == SubagentCanceled
}
