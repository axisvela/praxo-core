package contract04_test

import (
	"context"
	"encoding/json"
	"errors"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/contract04"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type fixtureModel struct{ calls atomic.Int32 }

func (m *fixtureModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	m.calls.Add(1)
	for _, msg := range req.Messages {
		if msg.Role == model.RoleTool {
			return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
		}
	}
	return model.Response{Message: model.Message{
		Role:      model.RoleAssistant,
		ToolCalls: []model.ToolCall{{ID: "read-1", Name: "read", Arguments: map[string]any{}}},
	}}, nil
}

type fixtureTool struct{ effects atomic.Int32 }

func (*fixtureTool) Name() string        { return "read" }
func (*fixtureTool) Description() string { return "read" }
func (t *fixtureTool) Invoke(context.Context, map[string]any) (any, error) {
	t.effects.Add(1)
	return "ok", nil
}

type fixturePolicy struct{ allowed bool }

func (p fixturePolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: p.allowed}, nil
}

type fixtureBinder struct {
	source *fixtureModel
	read   *fixtureTool
	allow  bool
}

func (b fixtureBinder) Model(string, string) (model.Model, error) { return b.source, nil }
func (b fixtureBinder) Tool(name, binding string) (tool.Tool, error) {
	if name != "read" || binding != "tool.read.v1" {
		return nil, errors.New("unbound tool")
	}
	return b.read, nil
}
func (b fixtureBinder) Policy(string) (policy.Hook, error) {
	return fixturePolicy{allowed: b.allow}, nil
}
func (fixtureBinder) SupportsCapability(id string) bool { return id == "final-tool-reauthorization" }
func (fixtureBinder) SupportsExtension(string) bool     { return false }
func (fixtureBinder) Extension(string, json.RawMessage) (any, error) {
	return nil, errors.New("unbound extension")
}

func definition() []byte {
	return []byte(`{"apiVersion":"praxo.config/v1","contractVersion":"0.4.0","agent":{
		"model":{"adapter":"fixture","model":"fixture"},
		"governance":{"policy":{"mode":"required","binding":"policy.read.v1"},
		"toolScope":{"mode":"named","names":["read"]}},
		"tools":[{"name":"read","binding":"tool.read.v1"}],
		"requirements":["final-tool-reauthorization"]}}`)
}

func TestPublicHostRunsAndDeniesRealAgentCalls(t *testing.T) {
	for _, allowed := range []bool{true, false} {
		t.Run(map[bool]string{true: "allow", false: "deny"}[allowed], func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			source, read := &fixtureModel{}, &fixtureTool{}
			limits := contract04.Limits{ChildRuns: 1, ModelCalls: 4, ToolCalls: 1, MaxDepth: 1}
			host, err := contract04.Build(ctx, definition(), fixtureBinder{source, read, allowed},
				false, 8, contract04.DelegationConfig{
					Limits: limits, Delegable: []string{"read"}, Ceiling: []string{"read"},
				}, 1, 4)
			if err != nil {
				t.Fatal(err)
			}
			defer host.Close(ctx)
			if len(host.Revision) != 64 {
				t.Fatalf("revision not retained: %q", host.Revision)
			}
			_, runErr := host.Agent.Run(ctx, agent.Session{ID: "public"}, "read")
			if allowed && runErr != nil {
				t.Fatal(runErr)
			}
			if !allowed && !errors.Is(runErr, agent.ErrPolicyDenied) {
				t.Fatalf("expected policy denial, got %v", runErr)
			}
			child, err := host.LaunchChild(host.RootHandle(), []byte(`{"prompt":"read","tools":["read"]}`))
			if err != nil {
				t.Fatal(err)
			}
			output, childErr := host.WaitChild(ctx, child)
			if allowed && (childErr != nil || output != "done") {
				t.Fatalf("child result: %q %v", output, childErr)
			}
			if !allowed && read.effects.Load() != 0 {
				t.Fatal("denied tool produced effects")
			}
			if !allowed && (childErr == nil || source.calls.Load() != 0) {
				t.Fatalf("denied child reached the model: calls=%d error=%v", source.calls.Load(), childErr)
			}
			if allowed && read.effects.Load() != 2 {
				t.Fatalf("expected main and child effects, got %d", read.effects.Load())
			}
			for _, input := range []string{
				`{"prompt":"widen","tools":["write"]}`,
				`{"prompt":"reset","tools":[],"limits":{}}`,
				`{"prompt":"over-budget","tools":["read"]}`,
			} {
				if _, err := host.LaunchChild(host.RootHandle(), []byte(input)); err == nil {
					t.Fatalf("invalid child accepted: %s", input)
				}
			}
		})
	}
}

func TestPublicAssemblyAndRootConstructors(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	source, read := &fixtureModel{}, &fixtureTool{}
	binder := fixtureBinder{source, read, true}
	built, report, diagnostics := contract04.Assemble(ctx, definition(), binder, false, 8)
	if len(diagnostics) != 0 || built == nil || report.Revision == "" {
		t.Fatalf("assembly failed: %v", diagnostics)
	}
	if report.Release != nil {
		defer report.Release()
	}
	if contract04.SpecVersion != "0.4.0" {
		t.Fatal("incorrect contract version")
	}
	limits, err := contract04.ParseLimits([]byte(`{"childRuns":1,"modelCalls":4,"toolCalls":1,"maxDepth":1}`))
	if err != nil {
		t.Fatal(err)
	}
	root, err := contract04.NewRoot(ctx, source, []tool.Tool{read}, []string{"read"}, []string{"read"},
		fixturePolicy{true}, limits)
	if err != nil {
		t.Fatal(err)
	}
	manager, err := contract04.NewManager(root, 1, 4)
	if err != nil {
		t.Fatal(err)
	}
	if err := manager.Close(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := contract04.ParseLimits([]byte(`{"childRuns":1,"childRuns":2}`)); err == nil {
		t.Fatal("duplicate limits accepted")
	}
	if _, _, diagnostics := contract04.Assemble(ctx, []byte(`{}`), binder, false, 8); len(diagnostics) == 0 {
		t.Fatal("invalid config accepted")
	}
}
