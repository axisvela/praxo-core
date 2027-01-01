package agent

import (
	"context"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

type snapshotModel struct {
	snapshot correlation.Snapshot
	child    *Agent
}

func (m *snapshotModel) Generate(ctx context.Context, _ model.Request) (model.Response, error) {
	m.snapshot = CorrelationSnapshotFrom(ctx)
	if m.child != nil {
		if _, err := m.child.Run(ctx, Session{ID: "child-session"}, "go"); err != nil {
			return model.Response{}, err
		}
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

func TestAgentCarriesValidatedCorrelationSnapshotAcrossNestedRuns(t *testing.T) {
	policyHook := policy.FuncHook(func(ctx context.Context, _ policy.Action) (policy.Decision, error) {
		if CorrelationSnapshotFrom(ctx).RunID == "" {
			t.Fatal("policy boundary missing correlation snapshot")
		}
		return policy.Decision{Allowed: true}, nil
	})
	child, err := New(Options{
		Model: &snapshotModel{}, Policy: policyHook,
		Scope: &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	parent, err := New(Options{
		Model:  &snapshotModel{child: child},
		Policy: policyHook, Scope: &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	result, err := parent.Run(context.Background(), Session{ID: "parent-session"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	parentSnapshot := parent.Model.(*snapshotModel).snapshot
	if parentSnapshot.RunID != result.RunID || parentSnapshot.RootRunID != result.RunID ||
		parentSnapshot.SessionID != "parent-session" {
		t.Fatalf("parent snapshot = %+v", parentSnapshot)
	}
	childSnapshot := child.Model.(*snapshotModel).snapshot
	if childSnapshot.RunID == "" || childSnapshot.RunID == result.RunID ||
		childSnapshot.ParentRunID != result.RunID || childSnapshot.RootRunID != result.RunID ||
		childSnapshot.SessionID != "child-session" {
		t.Fatalf("child snapshot = %+v", childSnapshot)
	}
	if _, ok := correlation.FromContext(context.Background()); ok {
		t.Fatal("background context unexpectedly has snapshot")
	}
}
