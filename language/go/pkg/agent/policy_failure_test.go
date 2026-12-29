package agent

import (
	"context"
	"errors"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

func TestPolicyBackendErrorClassifiedAndFailsClosed(t *testing.T) {
	policyErr := errors.New("policy backend unavailable")
	m := &fakeModel{}
	ledger := NewMemoryOutcomeLedger()
	ag := &Agent{
		validated:     true,
		Model:         m,
		OutcomeLedger: ledger,
		Policy: policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
			return policy.Decision{}, policyErr
		}),
	}
	_, err := ag.Run(context.Background(), Session{ID: "policy-error"}, "go")
	if err == nil || !errors.Is(err, policyErr) {
		t.Fatalf("err = %v, want policy error", err)
	}
	class := ClassifyError(err, "run.execute")
	if class.Code != "AGENT_POLICY_FAILED" || class.Category != "governance" ||
		class.Operation != "policy.authorize" {
		t.Fatalf("class = %+v", class)
	}
	if m.calls != 0 {
		t.Fatalf("model calls = %d, want 0", m.calls)
	}
	records := ledger.Records()
	if len(records) != 1 || records[0].Reason != "AGENT_POLICY_FAILED" {
		t.Fatalf("records = %+v", records)
	}
}

func TestPolicyZeroDecisionDeniedNotFailed(t *testing.T) {
	m := &fakeModel{}
	ag := &Agent{
		validated: true,
		Model:     m,
		Policy: policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
			return policy.Decision{}, nil
		}),
	}
	_, err := ag.Run(context.Background(), Session{ID: "policy-zero"}, "go")
	if !errors.Is(err, ErrPolicyDenied) {
		t.Fatalf("err = %v, want ErrPolicyDenied", err)
	}
	class := ClassifyError(err, "run.execute")
	if class.Code != "AGENT_POLICY_DENIED" || class.Category != "governance" ||
		class.Operation != "policy.authorize" {
		t.Fatalf("class = %+v", class)
	}
	if m.calls != 0 {
		t.Fatalf("model calls = %d, want 0", m.calls)
	}
}

func TestPolicyBackendErrorOnToolZeroEffects(t *testing.T) {
	policyErr := errors.New("policy backend unavailable")
	tools := tool.NewRegistry()
	echo := &echoTool{}
	tools.Register(echo)
	ag := &Agent{
		validated: true,
		Model:     &fakeModel{},
		Tools:     tools,
		MaxSteps:  4,
		Policy: policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
			if action.Kind == "tool.invoke" {
				return policy.Decision{}, policyErr
			}
			return policy.Decision{Allowed: true}, nil
		}),
	}
	_, err := ag.Run(context.Background(), Session{ID: "tool-policy-error"}, "go")
	if err == nil || !errors.Is(err, policyErr) || echo.calls != 0 {
		t.Fatalf("err=%v tool calls=%d", err, echo.calls)
	}
	class := ClassifyError(err, "run.execute")
	if class.Code != "AGENT_POLICY_FAILED" || class.Operation != "policy.authorize" {
		t.Fatalf("class = %+v", class)
	}
}

func TestFinalPolicyBackendErrorClassifiedAndZeroEffects(t *testing.T) {
	policyErr := errors.New("policy backend unavailable")
	tools := tool.NewRegistry()
	echo := &echoTool{}
	tools.Register(echo)
	ag := &Agent{
		validated: true,
		Model:     &fakeModel{},
		Tools:     tools,
		MaxSteps:  4,
		Middleware: []Middleware{{BeforeTool: func(_ context.Context, call *ToolCall) error {
			call.Call.Arguments["value"] = "edited"
			return nil
		}}},
		Policy: policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
			if action.Kind == "tool.invoke" && action.Arguments["value"] == "edited" {
				return policy.Decision{}, policyErr
			}
			return policy.Decision{Allowed: true}, nil
		}),
	}
	_, err := ag.Run(context.Background(), Session{ID: "final-policy-error"}, "go")
	if err == nil || !errors.Is(err, policyErr) || echo.calls != 0 {
		t.Fatalf("err=%v tool calls=%d", err, echo.calls)
	}
	class := ClassifyError(err, "run.execute")
	if class.Code != "AGENT_POLICY_FAILED" || class.Category != "governance" ||
		class.Operation != "policy.authorize" {
		t.Fatalf("class = %+v", class)
	}
}
