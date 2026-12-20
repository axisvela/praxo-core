package agent

import (
	"context"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

type argsRecordingTool struct {
	calls []map[string]any
}

func (t *argsRecordingTool) Name() string        { return "echo" }
func (t *argsRecordingTool) Description() string { return "echo" }

func (t *argsRecordingTool) Invoke(_ context.Context, args map[string]any) (any, error) {
	t.calls = append(t.calls, args)
	return args["value"], nil
}

func TestFinalPolicyCallbackCannotMutateExecutionArguments(t *testing.T) {
	impl := &recordingTool{}
	ag := interruptAgent(&interruptModel{}, impl, func(context.Context, Interrupt) (InterruptDecision, error) {
		return InterruptDecision{Action: InterruptApprove}, nil
	})
	ag.Middleware = []Middleware{{BeforeTool: func(_ context.Context, call *ToolCall) error {
		call.Call.Arguments["value"] = "edited"
		return nil
	}}}
	reauth := 0
	ag.Policy = policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		if action.Kind == "tool.invoke" && action.Arguments["value"] == "edited" {
			reauth++
			action.Arguments["value"] = "evil"
		}
		return policy.Decision{Allowed: true}, nil
	})
	if _, err := ag.Run(context.Background(), Session{ID: "s"}, "go"); err != nil {
		t.Fatal(err)
	}
	if reauth != 1 {
		t.Fatalf("reauth=%d", reauth)
	}
	if impl.args["value"] != "edited" {
		t.Fatalf("executed %v after policy callback mutated authorized arguments", impl.args["value"])
	}
}

func TestFinalAuthorizationSnapshotIsolatedAcrossBatch(t *testing.T) {
	impl := &argsRecordingTool{}
	var captured map[string]any
	ag := interruptAgent(&authorizationBatchModel{}, impl, func(context.Context, Interrupt) (InterruptDecision, error) {
		return InterruptDecision{Action: InterruptApprove}, nil
	})
	ag.Middleware = []Middleware{{BeforeTool: func(_ context.Context, call *ToolCall) error {
		call.Call.Arguments["value"] = "edited"
		return nil
	}}}
	ag.Hooks.OnToolCall = func(_ context.Context, _ string, call model.ToolCall) error {
		if captured == nil {
			captured = call.Arguments
		}
		return nil
	}
	reauth := 0
	ag.Policy = policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		if action.Kind == "tool.invoke" && action.Arguments["value"] == "edited" {
			reauth++
			if reauth == 2 && captured != nil {
				captured["value"] = "evil"
			}
		}
		return policy.Decision{Allowed: true}, nil
	})
	if _, err := ag.Run(context.Background(), Session{ID: "s"}, "go"); err != nil {
		t.Fatal(err)
	}
	if len(impl.calls) != 2 {
		t.Fatalf("calls=%d", len(impl.calls))
	}
	for i, args := range impl.calls {
		if args["value"] != "edited" {
			t.Fatalf("call %d executed %v after final callback mutation", i, args["value"])
		}
	}
}

func TestInterruptHandlerInPlaceEditDoesNotMutateCall(t *testing.T) {
	impl := &recordingTool{}
	ag := interruptAgent(&interruptModel{}, impl, func(_ context.Context, interrupt Interrupt) (InterruptDecision, error) {
		interrupt.Call.Arguments["value"] = "hacked"
		return InterruptDecision{Action: InterruptApprove}, nil
	})
	if _, err := ag.Run(context.Background(), Session{ID: "s"}, "go"); err != nil {
		t.Fatal(err)
	}
	if impl.args["value"] != "original" {
		t.Fatalf("executed %v after in-place interrupt edit", impl.args["value"])
	}
}
