package governeddelegation

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent/delegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

type Handle struct {
	manager *Manager
	node    *Node
	id      string
}

type queuedTask struct {
	handle  *Handle
	request delegation.SubagentRequest
	task    delegation.SubagentTask
	done    chan struct{}
}

type Manager struct {
	mu          sync.Mutex
	cond        *sync.Cond
	root        *Handle
	tasks       map[string]*queuedTask
	queue       []*queuedTask
	capacity    int
	runner      delegation.SubagentRunner
	sequence    uint64
	closed      bool
	done        chan struct{}
	beforeClaim func()
}

type nodeKey struct{}

type nativeRunner struct{}

func (nativeRunner) Run(ctx context.Context, req delegation.SubagentRequest) (delegation.SubagentResult, error) {
	node, ok := ctx.Value(nodeKey{}).(*Node)
	if !ok || node == nil {
		return delegation.SubagentResult{}, errParent
	}
	result, err := node.Run(ctx, agent.Session{ID: req.TaskID}, req.Prompt)
	if err != nil {
		return delegation.SubagentResult{}, err
	}
	return delegation.SubagentResult{
		TaskID: req.TaskID, AgentID: req.AgentID, Output: result.Output, Usage: result.Usage,
	}, nil
}

func NewManager(root *Node, workers, capacity int) (*Manager, error) {
	return newManager(root, workers, capacity, nativeRunner{}, nil)
}

func newManager(root *Node, workers, capacity int, runner delegation.SubagentRunner, beforeClaim func()) (*Manager, error) {
	if root == nil || root.ctx == nil || root.ledger == nil || root.cancel == nil || root.depth != 0 ||
		absent(runner) || workers < 1 || workers > 1024 || capacity < 1 || capacity > 65536 {
		return nil, errInput
	}
	if err := root.ctx.Err(); err != nil {
		return nil, err
	}
	m := &Manager{
		tasks: map[string]*queuedTask{}, capacity: capacity,
		runner: runner, beforeClaim: beforeClaim, done: make(chan struct{}),
	}
	m.cond = sync.NewCond(&m.mu)
	m.root = &Handle{manager: m, node: root, id: "root"}
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		<-root.ctx.Done()
		m.shutdown()
	}()
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			m.work()
		}()
	}
	go func() {
		wg.Wait()
		close(m.done)
	}()
	return m, nil
}

func (m *Manager) Root() *Handle {
	return m.root
}

func (m *Manager) owns(h *Handle) bool {
	if h == nil || h.manager != m {
		return false
	}
	if h == m.root {
		return true
	}
	task := m.tasks[h.id]
	return task != nil && task.handle == h
}

func (m *Manager) LaunchJSON(parent *Handle, data []byte) (*Handle, error) {
	prompt, scope, err := parseLaunch(data)
	if err != nil {
		return nil, err
	}
	return m.Launch(parent, prompt, scope, nil)
}

func (m *Manager) Launch(parent *Handle, prompt string, scope []string, additional policy.Hook) (*Handle, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.owns(parent) {
		return nil, errParent
	}
	if m.closed {
		return nil, context.Canceled
	}
	if len(m.queue) >= m.capacity {
		return nil, errors.New("delegation queue full")
	}
	node, err := parent.node.Child(scope, additional)
	if err != nil {
		return nil, err
	}
	m.sequence++
	h := &Handle{manager: m, node: node, id: fmt.Sprintf("child-%d", m.sequence)}
	now := time.Now().UTC()
	task := &queuedTask{
		handle: h, done: make(chan struct{}),
		request: delegation.SubagentRequest{
			TaskID: h.id, ParentSessionID: parent.id, AgentID: "candidate",
			Prompt: prompt, Mode: delegation.SubagentIsolated,
		},
		task: delegation.SubagentTask{
			ID: h.id, ParentSessionID: parent.id, AgentID: "candidate",
			Mode: delegation.SubagentIsolated, Status: delegation.SubagentQueued,
			CreatedAt: now, UpdatedAt: now,
		},
	}
	m.tasks[h.id] = task
	m.queue = append(m.queue, task)
	m.cond.Signal()
	return h, nil
}

func (m *Manager) finish(task *queuedTask, status delegation.SubagentStatus) {
	task.task.Status = status
	task.task.UpdatedAt = time.Now().UTC()
	close(task.done)
}

func (m *Manager) work() {
	for {
		m.mu.Lock()
		for len(m.queue) == 0 && !m.closed {
			m.cond.Wait()
		}
		if m.closed {
			m.mu.Unlock()
			return
		}
		task := m.queue[0]
		m.queue = m.queue[1:]
		m.mu.Unlock()
		if m.beforeClaim != nil {
			m.beforeClaim()
		}
		m.mu.Lock()
		if task.task.Status != delegation.SubagentQueued {
			m.mu.Unlock()
			continue
		}
		if task.handle.node.ctx.Err() != nil {
			m.finish(task, delegation.SubagentCanceled)
			m.mu.Unlock()
			continue
		}
		task.task.Status = delegation.SubagentRunning
		task.task.UpdatedAt = time.Now().UTC()
		m.mu.Unlock()
		node := task.handle.node
		ctx := context.WithValue(node.ctx, nodeKey{}, node)
		result, err := m.runner.Run(ctx, task.request)
		m.mu.Lock()
		if node.ctx.Err() != nil {
			m.finish(task, delegation.SubagentCanceled)
		} else if err != nil {
			task.task.Error = err.Error()
			m.finish(task, delegation.SubagentFailed)
		} else {
			task.task.Output = result.Output
			m.finish(task, delegation.SubagentCompleted)
		}
		m.mu.Unlock()
	}
}

func (m *Manager) Cancel(h *Handle) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.owns(h) {
		return errParent
	}
	h.node.Cancel()
	m.cancelQueued()
	return nil
}

func (m *Manager) cancelQueued() {
	kept := m.queue[:0]
	for _, task := range m.queue {
		if task.task.Status == delegation.SubagentQueued && task.handle.node.ctx.Err() != nil {
			m.finish(task, delegation.SubagentCanceled)
			continue
		}
		kept = append(kept, task)
	}
	m.queue = kept
	for _, task := range m.tasks {
		if task.task.Status == delegation.SubagentQueued && task.handle.node.ctx.Err() != nil {
			m.finish(task, delegation.SubagentCanceled)
		}
	}
}

func (m *Manager) shutdown() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.closed = true
	m.root.node.Cancel()
	m.cancelQueued()
	m.cond.Broadcast()
}

func (m *Manager) Close(ctx context.Context) error {
	m.shutdown()
	select {
	case <-m.done:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (m *Manager) Wait(ctx context.Context, h *Handle) (delegation.SubagentTask, error) {
	m.mu.Lock()
	if !m.owns(h) || h == m.root {
		m.mu.Unlock()
		return delegation.SubagentTask{}, errParent
	}
	task := m.tasks[h.id]
	m.mu.Unlock()
	select {
	case <-task.done:
		m.mu.Lock()
		defer m.mu.Unlock()
		return task.task, nil
	case <-ctx.Done():
		return delegation.SubagentTask{}, ctx.Err()
	}
}
