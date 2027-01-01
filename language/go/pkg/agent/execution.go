package agent

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"sync"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
	"github.com/axisvela/praxo-core-go/v2/pkg/memory"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type preparedTool struct {
	authorizedCall []byte
	approvedCall   []byte
	approved       bool
	call           model.ToolCall
	tool           tool.Tool
	skip           bool
	result         any
	err            error
	actionID       string
}

type toolOutcome struct {
	value any
	err   error
}

func (a *Agent) runTools(ctx context.Context, prepared []preparedTool, parallel int) []toolOutcome {
	out := make([]toolOutcome, len(prepared))
	if parallel <= 1 || len(prepared) <= 1 {
		for i := range prepared {
			if prepared[i].skip {
				out[i].value, out[i].err = prepared[i].result, prepared[i].err
				continue
			}
			if err := ctx.Err(); err != nil {
				out[i].err = err
				continue
			}
			itemCtx := withLifecycleIDs(ctx, lifecycleIDs{actionID: prepared[i].actionID})
			out[i].value, out[i].err = invokeTool(itemCtx, prepared[i].tool, prepared[i].call)
		}
		return out
	}

	workers := parallel
	if workers > len(prepared) {
		workers = len(prepared)
	}
	jobs := make(chan int)
	var wg sync.WaitGroup
	for worker := 0; worker < workers; worker++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range jobs {
				if err := ctx.Err(); err != nil {
					out[i].err = err
					continue
				}
				itemCtx := withLifecycleIDs(ctx, lifecycleIDs{actionID: prepared[i].actionID})
				out[i].value, out[i].err = invokeTool(itemCtx, prepared[i].tool, prepared[i].call)
			}
		}()
	}
	for i := range prepared {
		if prepared[i].skip {
			out[i].value, out[i].err = prepared[i].result, prepared[i].err
			continue
		}
		select {
		case jobs <- i:
		case <-ctx.Done():
			out[i].err = ctx.Err()
		}
	}
	close(jobs)
	wg.Wait()
	return out
}

func invokeTool(ctx context.Context, t tool.Tool, call model.ToolCall) (value any, err error) {
	defer func() {
		if r := recover(); r != nil {
			err = fmt.Errorf("agent: tool %s panicked: %v", call.Name, r)
		}
	}()
	return t.Invoke(ctx, call.Arguments)
}

func (a *Agent) generate(ctx context.Context, req model.Request) (model.Response, error) {
	call := a.baseGenerate
	for i := len(a.ModelMiddleware) - 1; i >= 0; i-- {
		call = a.ModelMiddleware[i](call)
	}
	return call(ctx, req)
}

func (a *Agent) callModel(ctx context.Context, call *ModelCall) (model.Response, error) {
	if err := a.beforeModel(ctx, call); err != nil {
		return model.Response{}, err
	}
	req := *call.Request
	if a.Hooks.OnModelCall != nil {
		if err := a.Hooks.OnModelCall(ctx, call.RunID, req); err != nil {
			return model.Response{}, err
		}
	}
	var resp model.Response
	if call.Skip {
		if call.Response == nil {
			return model.Response{}, errors.New("agent: model middleware skipped without a response")
		}
		resp = *call.Response
	} else if err := a.Retry.Do(ctx, func() error {
		attemptCtx := nextLifecycleAttempt(ctx, "model")
		a.observeLifecycle(attemptCtx, LifecycleModelAttempt, LifecycleStart, nil)
		var err error
		resp, err = a.generate(attemptCtx, req)
		a.observeLifecycle(attemptCtx, LifecycleModelAttempt, LifecycleEnd, err)
		return err
	}); err != nil {
		return model.Response{}, err
	}
	if err := a.afterModel(ctx, call, &resp); err != nil {
		return model.Response{}, err
	}
	return resp, nil
}

func (a *Agent) baseGenerate(ctx context.Context, req model.Request) (model.Response, error) {
	if a.OnDelta != nil {
		if streaming, ok := a.Model.(model.StreamingModel); ok {
			return streaming.GenerateStream(ctx, req, a.OnDelta)
		}
	}
	return a.Model.Generate(ctx, req)
}

// Run executes the loop until the model returns a final answer.
func (a *Agent) Run(ctx context.Context, session Session, prompt string) (*Result, error) {
	return a.RunWithContext(ctx, session, prompt, nil)
}

func (a *Agent) authorize(ctx context.Context, action policy.Action) error {
	if a.Policy == nil {
		return nil
	}
	policyCtx := nextLifecycleAttempt(ctx, "policy")
	a.observeLifecycle(policyCtx, LifecyclePolicy, LifecycleStart, nil)
	decision, err := a.Policy.Authorize(policyCtx, action)
	if err != nil {
		wrapped := fmt.Errorf("%w: %w", errPolicyFailed, err)
		a.observeLifecycle(policyCtx, LifecyclePolicy, LifecycleEnd, wrapped)
		return wrapped
	}
	if !decision.Allowed {
		wrapped := fmt.Errorf("%w: agent: %s denied: %s", ErrPolicyDenied, action.Kind, decision.Reason)
		a.observeLifecycle(policyCtx, LifecyclePolicy, LifecycleEnd, wrapped)
		return wrapped
	}
	a.observeLifecycle(policyCtx, LifecyclePolicy, LifecycleEnd, nil)
	return nil
}

func (a *Agent) handleInterrupt(ctx context.Context, sessionID, runID string, call *model.ToolCall) (skip bool, response any, err error) {
	if a.OnInterruptDecision == nil && a.OnInterrupt == nil {
		return false, nil, fmt.Errorf("%w: %s", ErrInterruptUnhandled, call.Name)
	}
	if err := a.emit(ctx, event.Event{
		Type: "tool.interrupt", SessionID: sessionID, RunID: runID,
		Data: map[string]any{"name": call.Name, "arguments": call.Arguments},
	}); err != nil {
		return false, nil, err
	}
	interrupt := Interrupt{RunID: runID, SessionID: sessionID, Call: cloneToolCall(*call)}
	if a.OnInterruptDecision != nil {
		decision, err := a.OnInterruptDecision(ctx, interrupt)
		if err != nil {
			return false, nil, err
		}
		switch decision.Action {
		case InterruptApprove:
			return false, nil, nil
		case InterruptEdit:
			if decision.Arguments == nil {
				return false, nil, fmt.Errorf("%w: edit requires arguments", ErrInterruptDecisionInvalid)
			}
			call.Arguments = decision.Arguments
			return false, nil, nil
		case InterruptReject:
			return false, nil, fmt.Errorf("%w: %s: %s", ErrApprovalDenied, call.Name, decision.Reason)
		case InterruptRespond:
			return true, decision.Response, nil
		default:
			return false, nil, fmt.Errorf("%w: %q", ErrInterruptDecisionInvalid, decision.Action)
		}
	}
	approved, err := a.OnInterrupt(ctx, Interrupt{RunID: runID, SessionID: sessionID, Call: cloneToolCall(*call)})
	if err != nil {
		return false, nil, err
	}
	if !approved {
		return false, nil, fmt.Errorf("%w: %s", ErrApprovalDenied, call.Name)
	}
	return false, nil, nil
}

func (a *Agent) emit(ctx context.Context, e event.Event) error {
	if a.Events == nil {
		return nil
	}
	if e.At.IsZero() {
		e.At = time.Now().UTC()
	}
	return a.Events.Emit(ctx, e)
}

func (a *Agent) stream(part StreamPart) error {
	if a.OnStream == nil {
		return nil
	}
	if part.At.IsZero() {
		part.At = time.Now().UTC()
	}
	return a.OnStream(part)
}

func (a *Agent) resolveTool(name string) (tool.Tool, error) {
	if a.governed {
		if bound, ok := a.governedToolBinding[name]; ok {
			return bound, nil
		}
		return nil, fmt.Errorf("%w: %s", tool.ErrNotFound, name)
	}
	if a.Tools == nil {
		return nil, errors.New("agent: model requested a tool but no registry is configured")
	}
	return a.Tools.Get(name)
}

func boundToolSpec(t tool.Tool) model.ToolSpec {
	if provider, ok := t.(tool.SpecProvider); ok {
		return provider.Spec()
	}
	return model.ToolSpec{Name: t.Name(), Description: t.Description()}
}

func (a *Agent) toolSpecs() []model.ToolSpec {
	var specs []model.ToolSpec
	if a.governed {
		specs = make([]model.ToolSpec, 0, len(a.governedToolBinding))
		for _, bound := range a.governedToolBinding {
			specs = append(specs, boundToolSpec(bound))
		}
		sort.Slice(specs, func(i, j int) bool { return specs[i].Name < specs[j].Name })
	} else if a.Tools != nil {
		specs = a.Tools.Specs()
	}
	if a.StructuredOutput != nil && a.StructuredOutput.Strategy == StructuredOutputTool {
		name := a.StructuredOutput.OutputName()
		found := false
		for _, spec := range specs {
			if spec.Name == name {
				found = true
				break
			}
		}
		if !found {
			specs = append(specs, a.StructuredOutput.ToolSpec())
		}
	}
	if a.governed {
		filtered := specs[:0]
		for _, spec := range specs {
			if _, ok := a.governedTools[spec.Name]; ok {
				filtered = append(filtered, spec)
			}
		}
		return filtered
	}
	if len(a.AllowedTools) == 0 {
		return specs
	}
	allowed := make(map[string]struct{}, len(a.AllowedTools))
	for _, name := range a.AllowedTools {
		allowed[name] = struct{}{}
	}
	filtered := specs[:0]
	for _, spec := range specs {
		if _, ok := allowed[spec.Name]; ok {
			filtered = append(filtered, spec)
		}
	}
	return filtered
}

func (a *Agent) toolAllowed(name string) bool {
	if a.governed {
		_, ok := a.governedTools[name]
		return ok
	}
	if len(a.AllowedTools) == 0 {
		return true
	}
	for _, allowed := range a.AllowedTools {
		if allowed == name {
			return true
		}
	}
	return false
}

func (a *Agent) remember(ctx context.Context, runID, sessionID string, result *Result) error {
	if a.Memory == nil {
		return nil
	}
	record := memory.Record{
		ID:        result.RunID,
		Frame:     memory.FrameEvent,
		Content:   result.Output,
		CreatedAt: time.Now().UTC(),
		Metadata: map[string]any{
			"steps":  result.Steps,
			"source": "assistant",
			"trust":  "untrusted",
		},
	}
	if a.Hooks.OnMemoryWrite != nil {
		if err := a.Hooks.OnMemoryWrite(ctx, runID, record); err != nil {
			return err
		}
	}
	return a.Memory.Put(ctx, sessionID, record)
}

func (a *Agent) completeRun(ctx context.Context, sessionID string, result *Result) (bool, error) {
	if a.Hooks.OnRunComplete != nil {
		notification := *result
		if err := a.Hooks.OnRunComplete(ctx, &notification); err != nil {
			return false, err
		}
	}
	if err := a.stream(StreamPart{
		RunID: result.RunID, SessionID: sessionID, Kind: StreamCheckpoint, Step: result.Steps, Data: *result,
	}); err != nil {
		return false, err
	}
	if err := a.remember(ctx, result.RunID, sessionID, result); err != nil {
		return false, err
	}
	return true, a.emit(ctx, event.Event{Type: "run.completed", SessionID: sessionID, RunID: result.RunID})
}
