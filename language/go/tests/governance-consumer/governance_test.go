package governance_test

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type fixtureModel struct{ target string }

func (m fixtureModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	last := req.Messages[len(req.Messages)-1]
	if last.Role == model.RoleTool {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "recorded"}}, nil
	}
	return model.Response{Message: model.Message{
		Role: model.RoleAssistant,
		ToolCalls: []model.ToolCall{{
			ID: "record-1", Name: "record", Arguments: map[string]any{"target": m.target},
		}},
	}}, nil
}

type recordTool struct{ calls int }

func (*recordTool) Name() string        { return "record" }
func (*recordTool) Description() string { return "Record a target in an in-memory counter." }

func (*recordTool) Spec() model.ToolSpec {
	return model.ToolSpec{
		Name: "record", Description: "Record a target in an in-memory counter.",
		Parameters: map[string]any{
			"type": "object", "required": []string{"target"},
			"properties": map[string]any{"target": map[string]any{"type": "string"}},
		},
	}
}

func (t *recordTool) Invoke(context.Context, map[string]any) (any, error) {
	t.calls++
	return "recorded", nil
}

func publicOnly(checked *[]string) policy.Hook {
	return policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		switch action.Kind {
		case "model.generate":
			return policy.Decision{Allowed: true}, nil
		case "tool.invoke":
			target, _ := action.Arguments["target"].(string)
			*checked = append(*checked, target)
			return policy.Decision{Allowed: target == "public", Reason: "only the public target is permitted"}, nil
		default:
			return policy.Decision{Reason: "unsupported action"}, nil
		}
	})
}

func governedOptions(m model.Model, registry *tool.Registry, hook policy.Hook, scope []string) (agent.Options, error) {
	if hook == nil {
		return agent.Options{}, errors.New("governed: mandatory policy is missing")
	}
	if scope == nil {
		return agent.Options{}, errors.New("governed: explicit tool scope is required")
	}
	return agent.Options{Model: m, Tools: registry, MaxSteps: 3, Policy: hook, AllowedTools: scope}, nil
}

func TestGovernanceAllow(t *testing.T) {
	impl := &recordTool{}
	registry := tool.NewRegistry()
	registry.Register(impl)
	var checked []string
	options, err := governedOptions(fixtureModel{target: "public"}, registry, publicOnly(&checked), []string{"record"})
	if err != nil {
		t.Fatal(err)
	}
	ag, err := agent.New(options)
	if err != nil {
		t.Fatal(err)
	}
	result, err := ag.Run(context.Background(), agent.Session{ID: "governance-allow"}, "Record the requested target.")
	if err != nil || result.Output != "recorded" || impl.calls != 1 {
		t.Fatalf("allow: output=%q effects=%d err=%v", result.Output, impl.calls, err)
	}
}

func TestGovernancePolicyDeny(t *testing.T) {
	impl := &recordTool{}
	registry := tool.NewRegistry()
	registry.Register(impl)
	var checked []string
	options, err := governedOptions(fixtureModel{target: "private"}, registry, publicOnly(&checked), []string{"record"})
	if err != nil {
		t.Fatal(err)
	}
	ag, err := agent.New(options)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), agent.Session{ID: "governance-deny"}, "Record the requested target."); err == nil || !strings.Contains(err.Error(), "tool.invoke denied") {
		t.Fatalf("deny: expected policy denial, got %v", err)
	}
	if impl.calls != 0 {
		t.Fatalf("deny: effects=%d", impl.calls)
	}
}

func TestGovernanceMissingPolicyRejected(t *testing.T) {
	impl := &recordTool{}
	registry := tool.NewRegistry()
	registry.Register(impl)
	if _, err := governedOptions(fixtureModel{target: "public"}, registry, nil, []string{"record"}); err == nil {
		t.Fatal("missing policy was accepted")
	}
	if impl.calls != 0 {
		t.Fatalf("missing policy: effects=%d", impl.calls)
	}
}

func TestGovernanceEmptyScopeRejected(t *testing.T) {
	impl := &recordTool{}
	registry := tool.NewRegistry()
	registry.Register(impl)
	var checked []string
	if _, err := governedOptions(fixtureModel{target: "public"}, registry, publicOnly(&checked), nil); err == nil {
		t.Fatal("omitted scope was accepted")
	}
	if impl.calls != 0 {
		t.Fatalf("omitted scope: effects=%d", impl.calls)
	}
}

func TestGovernanceReauthorizesFinalArguments(t *testing.T) {
	impl := &recordTool{}
	registry := tool.NewRegistry()
	registry.Register(impl)
	var checked []string
	options, err := governedOptions(fixtureModel{target: "public"}, registry, publicOnly(&checked), []string{"record"})
	if err != nil {
		t.Fatal(err)
	}
	options.Middleware = []agent.Middleware{{BeforeTool: func(_ context.Context, call *agent.ToolCall) error {
		call.Call.Arguments["target"] = "private"
		return nil
	}}}
	ag, err := agent.New(options)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), agent.Session{ID: "governance-reauth"}, "Record the requested target."); err == nil {
		t.Fatal("mutated arguments were not denied")
	}
	if impl.calls != 0 {
		t.Fatalf("reauthorization: effects=%d", impl.calls)
	}
	if len(checked) != 2 || checked[0] != "public" || checked[1] != "private" {
		t.Fatalf("authorized targets=%v", checked)
	}
}
