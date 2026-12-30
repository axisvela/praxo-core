package multiagent

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent/delegation"
)

var (
	ErrRunnerRequired = errors.New("multiagent: subagent runner is required")
	ErrTimeout        = errors.New("multiagent: supervisor timeout")
)

type Worker struct {
	Name    string
	AgentID string
	Prompt  string
	Mode    delegation.SubagentMode
	Context map[string]any
}

type Supervisor struct {
	Runner         delegation.SubagentRunner
	Timeout        time.Duration
	MaxConcurrency int
	PollInterval   time.Duration
}

func (s Supervisor) Run(ctx context.Context, parentSessionID string, workers []Worker) (map[string]string, error) {
	names, err := validate(workers)
	if err != nil {
		return nil, err
	}
	if s.Runner == nil {
		return nil, ErrRunnerRequired
	}
	if len(workers) == 0 {
		return map[string]string{}, nil
	}
	timeout := s.Timeout
	if timeout <= 0 {
		timeout = 2 * time.Minute
	}
	waitCtx, timeoutCancel := context.WithTimeout(ctx, timeout)
	defer timeoutCancel()
	runCtx, cancelAll := context.WithCancel(waitCtx)
	defer cancelAll()

	type outcome struct {
		name   string
		output string
		err    error
	}
	results := make(chan outcome, len(workers))
	sem := make(chan struct{}, maxConcurrency(s.MaxConcurrency, len(workers)))
	for _, worker := range workers {
		worker := worker
		name := names[worker.AgentID]
		go func() {
			select {
			case sem <- struct{}{}:
			case <-runCtx.Done():
				results <- outcome{name: name, err: runCtx.Err()}
				return
			}
			defer func() { <-sem }()
			res, err := s.Runner.Run(runCtx, request(parentSessionID, worker))
			if err != nil {
				results <- outcome{name: name, err: fmt.Errorf("multiagent: %s failed: %w", name, err)}
				return
			}
			results <- outcome{name: name, output: res.Output}
		}()
	}
	outputs := make(map[string]string, len(workers))
	pending := len(workers)
	for pending > 0 {
		select {
		case <-waitCtx.Done():
			cancelAll()
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			return nil, ErrTimeout
		case result := <-results:
			pending--
			if result.err != nil {
				cancelAll()
				if waitCtx.Err() != nil && ctx.Err() == nil {
					return nil, ErrTimeout
				}
				return nil, result.err
			}
			outputs[result.name] = result.output
		}
	}
	return outputs, nil
}

func maxConcurrency(limit, total int) int {
	if limit <= 0 || limit > total {
		return total
	}
	return limit
}

func (s Supervisor) Sequential(ctx context.Context, parentSessionID string, workers []Worker) (map[string]string, error) {
	names, err := validate(workers)
	if err != nil {
		return nil, err
	}
	if s.Runner == nil {
		return nil, ErrRunnerRequired
	}
	timeout := s.Timeout
	if timeout <= 0 {
		timeout = 2 * time.Minute
	}
	outputs := make(map[string]string, len(workers))
	previous := ""
	for _, worker := range workers {
		worker = withPrevious(worker, previous)
		runCtx, cancel := context.WithTimeout(ctx, timeout)
		res, err := s.Runner.Run(runCtx, request(parentSessionID, worker))
		timedOut := errors.Is(runCtx.Err(), context.DeadlineExceeded) && ctx.Err() == nil
		cancel()
		if err != nil {
			if timedOut {
				return nil, ErrTimeout
			}
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			name := names[worker.AgentID]
			return nil, fmt.Errorf("multiagent: %s failed: %w", name, err)
		}
		name := names[worker.AgentID]
		outputs[name] = res.Output
		previous = res.Output
	}
	return outputs, nil
}

func request(parentSessionID string, worker Worker) delegation.SubagentRequest {
	return delegation.SubagentRequest{
		ParentSessionID: parentSessionID,
		AgentID:         worker.AgentID,
		Prompt:          worker.Prompt,
		Mode:            worker.Mode,
		Context:         worker.Context,
	}
}

func validate(workers []Worker) (map[string]string, error) {
	names := make(map[string]string, len(workers))
	seenNames := make(map[string]bool, len(workers))
	for _, worker := range workers {
		if worker.AgentID == "" {
			return nil, errors.New("multiagent: worker agent ID is required")
		}
		name := worker.Name
		if name == "" {
			name = worker.AgentID
		}
		if _, exists := names[worker.AgentID]; exists {
			return nil, fmt.Errorf("multiagent: duplicate worker %s", worker.AgentID)
		}
		if seenNames[name] {
			return nil, fmt.Errorf("multiagent: duplicate worker name %s", name)
		}
		names[worker.AgentID] = name
		seenNames[name] = true
	}
	return names, nil
}

func withPrevious(worker Worker, previous string) Worker {
	context := make(map[string]any, len(worker.Context)+1)
	for key, value := range worker.Context {
		context[key] = value
	}
	context["previous"] = previous
	worker.Context = context
	return worker
}
