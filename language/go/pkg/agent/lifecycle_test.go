package agent

import (
	"context"
	"errors"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type lifecycleRecordingObserver struct {
	events []LifecycleEvent
}

func (o *lifecycleRecordingObserver) ObserveLifecycle(_ context.Context, event LifecycleEvent) {
	o.events = append(o.events, event)
}

type lifecycleModel struct {
	calls int
}

func (m *lifecycleModel) Generate(context.Context, model.Request) (model.Response, error) {
	m.calls++
	if m.calls == 1 {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{{
			ID: "call-1", Name: "echo", Arguments: map[string]any{"value": "x"},
		}}}}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

type lifecycleEchoTool struct{}

func (lifecycleEchoTool) Name() string        { return "echo" }
func (lifecycleEchoTool) Description() string { return "echo" }
func (lifecycleEchoTool) Invoke(context.Context, map[string]any) (any, error) {
	return "ok", nil
}

type lifecycleAllowPolicy struct{}

func (lifecycleAllowPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: true}, nil
}

type lifecycleDenyPolicy struct{}

func (lifecycleDenyPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: false, Reason: "blocked"}, nil
}

type lifecycleFlakyTool struct {
	calls int
}

func (t *lifecycleFlakyTool) Name() string        { return "flaky" }
func (t *lifecycleFlakyTool) Description() string { return "flaky" }
func (t *lifecycleFlakyTool) Invoke(context.Context, map[string]any) (any, error) {
	t.calls++
	if t.calls == 1 {
		return nil, errors.New("transient")
	}
	return "ok", nil
}

func lifecycleCounts(events []LifecycleEvent) map[string]int {
	counts := map[string]int{}
	for _, event := range events {
		counts[string(event.Kind)+":"+string(event.Phase)+":"+string(event.Outcome)]++
	}
	return counts
}

func TestLifecycleObserverRecordsGovernedExecution(t *testing.T) {
	observer := &lifecycleRecordingObserver{}
	registry := tool.NewRegistry()
	registry.Register(lifecycleEchoTool{})
	ag, err := NewLegacy(Options{
		Model: &lifecycleModel{}, Policy: lifecycleAllowPolicy{}, Tools: registry, Lifecycle: observer,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), Session{ID: "session-1"}, "run"); err != nil {
		t.Fatal(err)
	}
	counts := lifecycleCounts(observer.events)
	for _, key := range []string{
		"run:start:", "run:end:completed",
		"modelAction:start:", "modelAction:end:completed",
		"modelAttempt:start:", "modelAttempt:end:completed",
		"toolAction:start:", "toolAction:end:completed",
		"toolAttempt:start:", "toolAttempt:end:completed",
		"policy:start:", "policy:end:completed",
	} {
		if counts[key] == 0 {
			t.Fatalf("missing lifecycle event %q in %#v", key, counts)
		}
	}
	var runStart, runEnd LifecycleEvent
	for _, event := range observer.events {
		if event.Kind == LifecycleRun && event.Phase == LifecycleStart {
			runStart = event
		}
		if event.Kind == LifecycleRun && event.Phase == LifecycleEnd {
			runEnd = event
		}
		if event.RunID == "" || event.RootRunID == "" || event.SessionID != "session-1" {
			t.Fatalf("missing correlation fields: %+v", event)
		}
	}
	if runStart.RunID != runEnd.RunID || runEnd.AttemptID != "" {
		t.Fatalf("run events = %+v / %+v", runStart, runEnd)
	}
	var policyAction, modelAction, toolAction string
	for _, event := range observer.events {
		if event.Kind == LifecyclePolicy && event.ActionID != "" {
			policyAction = event.ActionID
		}
		if event.Kind == LifecycleModelAction && event.ActionID != "" {
			modelAction = event.ActionID
		}
		if event.Kind == LifecycleToolAction && event.ActionID != "" {
			toolAction = event.ActionID
		}
	}
	if policyAction == "" || modelAction == "" || toolAction == "" {
		t.Fatalf("missing action ids: %+v", observer.events)
	}
	if policyAction != modelAction && policyAction != toolAction {
		t.Fatalf("policy action %q did not match model %q or tool %q", policyAction, modelAction, toolAction)
	}
}

func TestLifecyclePolicyDenialAndFailureOutcome(t *testing.T) {
	observer := &lifecycleRecordingObserver{}
	ag, err := NewLegacy(Options{Model: &lifecycleModel{}, Policy: lifecycleDenyPolicy{}, Lifecycle: observer})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), Session{ID: "session-1"}, "run"); !errors.Is(err, ErrPolicyDenied) {
		t.Fatalf("err = %v", err)
	}
	counts := lifecycleCounts(observer.events)
	if counts["run:end:policy-denied"] != 1 || counts["policy:end:policy-denied"] == 0 {
		t.Fatalf("counts = %#v", counts)
	}
	var errorClass *LifecycleError
	for _, event := range observer.events {
		if event.Outcome == LifecycleOutcomePolicyDenied && event.Error != nil {
			errorClass = event.Error
		}
	}
	if errorClass == nil || errorClass.Code != "AGENT_POLICY_DENIED" || errorClass.Category != "governance" {
		t.Fatalf("error class = %+v", errorClass)
	}
}

func TestLifecycleToolRetryEmitsSeparateAttempts(t *testing.T) {
	observer := &lifecycleRecordingObserver{}
	registry := tool.NewRegistry()
	registry.Register(&lifecycleFlakyTool{})
	ag, err := NewLegacy(Options{
		Model: &lifecycleToolRetryModel{}, Tools: registry, Lifecycle: observer,
		ToolRetry: &tool.RetryPolicy{Attempts: 2},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), Session{ID: "session-1"}, "run"); err != nil {
		t.Fatal(err)
	}
	var starts, ends, failed int
	for _, event := range observer.events {
		if event.Kind != LifecycleToolAttempt {
			continue
		}
		if event.Phase == LifecycleStart {
			starts++
		}
		if event.Phase == LifecycleEnd {
			ends++
			if event.Outcome == LifecycleOutcomeFailed {
				failed++
			}
		}
	}
	if starts != 2 || ends != 2 || failed != 1 {
		t.Fatalf("tool attempts starts=%d ends=%d failed=%d events=%+v", starts, ends, failed, observer.events)
	}
}

type lifecycleToolRetryModel struct {
	done bool
}

func (m *lifecycleToolRetryModel) Generate(context.Context, model.Request) (model.Response, error) {
	if m.done {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
	}
	m.done = true
	return model.Response{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{{
		ID: "call-1", Name: "flaky", Arguments: map[string]any{},
	}}}}, nil
}
