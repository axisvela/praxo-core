package agent

import (
	"context"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type correlationModel struct {
	observed *ExecutionCorrelation
	nested   *Agent
	parent   *ExecutionCorrelation
}

func (m *correlationModel) Generate(ctx context.Context, _ model.Request) (model.Response, error) {
	*m.observed = CorrelationFrom(ctx)
	if m.nested != nil {
		if _, err := m.nested.Run(ctx, Session{ID: "child"}, "go"); err != nil {
			return model.Response{}, err
		}
		*m.parent = CorrelationFrom(ctx)
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

type correlationPolicy struct {
	seen *[]ExecutionCorrelation
}

func (p correlationPolicy) Authorize(ctx context.Context, _ policy.Action) (policy.Decision, error) {
	*p.seen = append(*p.seen, CorrelationFrom(ctx))
	return policy.Decision{Allowed: true}, nil
}

type correlationTool struct {
	seen *[]ExecutionCorrelation
}

func (t correlationTool) Name() string        { return "echo" }
func (t correlationTool) Description() string { return "echo" }
func (t correlationTool) Invoke(ctx context.Context, args map[string]any) (any, error) {
	*t.seen = append(*t.seen, CorrelationFrom(ctx))
	return args, nil
}

type correlationToolModel struct {
	seen *ExecutionCorrelation
}

func (m *correlationToolModel) Generate(ctx context.Context, req model.Request) (model.Response, error) {
	*m.seen = CorrelationFrom(ctx)
	if len(req.Messages) == 1 {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{{ID: "c1", Name: "echo", Arguments: map[string]any{"text": "hi"}}}}}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

func TestCorrelationStartsAsRootAndIsVisibleAcrossBoundaries(t *testing.T) {
	if got := CorrelationFrom(context.Background()); got != (ExecutionCorrelation{}) {
		t.Fatalf("background correlation = %+v", got)
	}
	var policySeen []ExecutionCorrelation
	var toolSeen []ExecutionCorrelation
	registry := tool.NewRegistry()
	registry.Register(correlationTool{seen: &toolSeen})
	var toolModelSeen ExecutionCorrelation
	ag, err := New(Options{
		Model:  &correlationToolModel{seen: &toolModelSeen},
		Tools:  registry,
		Policy: correlationPolicy{seen: &policySeen},
		Scope:  &ToolScope{Mode: ToolScopeNamed, Names: []string{"echo"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	result, err := ag.Run(context.Background(), Session{ID: "s1"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	if result.RunID == "" {
		t.Fatal("missing run id")
	}
	if toolModelSeen.RunID != result.RunID || toolModelSeen.RootRunID != result.RunID || toolModelSeen.ParentRunID != "" || toolModelSeen.SessionID != "s1" {
		t.Fatalf("toolModel correlation = %+v", toolModelSeen)
	}
	if len(policySeen) != 3 || len(toolSeen) != 1 {
		t.Fatalf("policy=%d tool=%d", len(policySeen), len(toolSeen))
	}
	for _, got := range append(append([]ExecutionCorrelation{}, policySeen...), toolSeen...) {
		if got.RunID != result.RunID || got.RootRunID != result.RunID || got.SessionID != "s1" {
			t.Fatalf("boundary correlation = %+v", got)
		}
	}
}

func TestNestedRunGetsChildIdentityAndParentKeepsItsOwn(t *testing.T) {
	var childModelSeen ExecutionCorrelation
	var childPolicySeen []ExecutionCorrelation
	child, err := New(Options{
		Model: &correlationModel{observed: &childModelSeen},
		Policy: correlationPolicy{seen: &childPolicySeen},
		Scope: &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	var parentModelSeen ExecutionCorrelation
	var parentAfterNested ExecutionCorrelation
	parent, err := New(Options{
		Model: &correlationModel{observed: &parentModelSeen, nested: child, parent: &parentAfterNested},
		Policy: correlationPolicy{seen: &childPolicySeen},
		Scope: &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	parentResult, err := parent.Run(context.Background(), Session{ID: "parent-session"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	if parentModelSeen.RunID != parentResult.RunID || parentModelSeen.RootRunID != parentResult.RunID {
		t.Fatalf("parent correlation = %+v", parentModelSeen)
	}
	if parentModelSeen.ParentRunID != "" || parentModelSeen.SessionID != "parent-session" {
		t.Fatalf("parent identity = %+v", parentModelSeen)
	}
	if childModelSeen.RunID == parentResult.RunID || childModelSeen.RunID == "" {
		t.Fatalf("child run id = %+v", childModelSeen)
	}
	if childModelSeen.RootRunID != parentResult.RunID || childModelSeen.ParentRunID != parentResult.RunID {
		t.Fatalf("child linkage = %+v", childModelSeen)
	}
	if childModelSeen.SessionID != "child" {
		t.Fatalf("child session = %+v", childModelSeen)
	}
	if parentAfterNested != parentModelSeen {
		t.Fatalf("parent correlation changed after nested run: %+v", parentAfterNested)
	}
}
