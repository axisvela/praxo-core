package praxohost

import (
	"context"
	"encoding/json"
	"errors"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent/governeddelegation"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type hostModel struct {
	calls atomic.Int32
}

func (m *hostModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	m.calls.Add(1)
	for _, message := range req.Messages {
		if message.Role == model.RoleTool {
			return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
		}
	}
	return model.Response{Message: model.Message{
		Role: model.RoleAssistant,
		ToolCalls: []model.ToolCall{{
			ID: "host-call", Name: "read", Arguments: map[string]any{},
		}},
	}}, nil
}

type hostTool struct {
	name    string
	effects atomic.Int32
}

func (t *hostTool) Name() string        { return t.name }
func (t *hostTool) Description() string { return t.name }
func (t *hostTool) Invoke(context.Context, map[string]any) (any, error) {
	t.effects.Add(1)
	return "ok", nil
}

type hostBinder struct {
	model    model.Model
	tools    map[string]tool.Tool
	policy   policy.Hook
	allowCap bool
}

func (b hostBinder) Model(string, string) (model.Model, error) {
	if b.model == nil {
		return nil, errors.New("model missing")
	}
	return b.model, nil
}

func (b hostBinder) Tool(name, _ string) (tool.Tool, error) {
	instance := b.tools[name]
	if instance == nil {
		return nil, tool.ErrNotFound
	}
	return instance, nil
}

func (b hostBinder) Policy(string) (policy.Hook, error) {
	if b.policy == nil {
		return nil, errors.New("policy missing")
	}
	return b.policy, nil
}

func (b hostBinder) SupportsCapability(id string) bool {
	return b.allowCap && id == "final-tool-reauthorization"
}
func (hostBinder) SupportsExtension(string) bool { return false }
func (hostBinder) Extension(string, json.RawMessage) (any, error) {
	return nil, errors.New("extension missing")
}

func hostConfig(t *testing.T) []byte {
	t.Helper()
	raw, err := json.Marshal(map[string]any{
		"apiVersion": "praxo.config/v1", "contractVersion": "0.4.0",
		"agent": map[string]any{
			"model": map[string]any{"adapter": "fixture", "model": "fixture"},
			"governance": map[string]any{
				"policy":    map[string]any{"mode": "required", "binding": "policy.read.v1"},
				"toolScope": map[string]any{"mode": "named", "names": []string{"read"}},
			},
			"tools":        []any{map[string]any{"name": "read", "binding": "tool.read.v1"}},
			"requirements": []string{"final-tool-reauthorization"},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func TestPraxoCoreFirstPartyHostOwnsConfigAndDelegation(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	readTool := &hostTool{name: "read"}
	writeTool := &hostTool{name: "write"}
	binder := hostBinder{
		model: &hostModel{}, policy: policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
			if action.Kind == "tool.invoke" && action.ToolName != "read" {
				return policy.Decision{Allowed: false, Reason: "read only"}, nil
			}
			return policy.Decision{Allowed: true}, nil
		}),
		tools: map[string]tool.Tool{"read": readTool, "write": writeTool}, allowCap: true,
	}
	host, err := Build(ctx, hostConfig(t), binder, false, 0, DelegationConfig{
		Limits:    governeddelegation.Limits{ChildRuns: 2, ModelCalls: 20, ToolCalls: 2, MaxDepth: 2},
		Delegable: []string{"read"}, Ceiling: []string{"read"},
	}, 2, 8)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = host.Close(context.Background()) })

	if host.ConsumerOwner != "praxo-core" || ConsumerOwner != "praxo-core" || len(host.Revision) != 64 {
		t.Fatalf("host ownership or revision: %+v", host)
	}
	if _, err := host.Agent.Run(ctx, agent.Session{ID: "main"}, "read"); err != nil {
		t.Fatal(err)
	}
	baseline := readTool.effects.Load()
	if baseline != 1 {
		t.Fatalf("main agent did not execute bound tool once: %d", baseline)
	}

	child, err := host.LaunchChild(host.RootHandle(), []byte(`{"prompt":"read","tools":["read"]}`))
	if err != nil {
		t.Fatal(err)
	}
	out, err := host.WaitChild(ctx, child)
	if err != nil || out != "done" || readTool.effects.Load() != baseline+1 {
		t.Fatalf("child result: %q %v effects=%d", out, err, readTool.effects.Load())
	}

	for _, bad := range []string{
		`{"prompt":"widen","tools":["write"]}`,
		`{"prompt":"reset","tools":[],"allowNoPolicy":true}`,
		`{"prompt":"depth","tools":[],"depth":0}`,
	} {
		if _, err := host.LaunchChild(host.RootHandle(), []byte(bad)); err == nil {
			t.Fatalf("host accepted forbidden launch: %s", bad)
		}
	}
	if readTool.effects.Load() != baseline+1 || writeTool.effects.Load() != 0 {
		t.Fatalf("forbidden launch caused effects: read=%d write=%d", readTool.effects.Load(), writeTool.effects.Load())
	}

	second, err := host.LaunchChild(host.RootHandle(), []byte(`{"prompt":"second","tools":["read"]}`))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := host.WaitChild(ctx, second); err != nil {
		t.Fatal(err)
	}
	if _, err := host.LaunchChild(host.RootHandle(), []byte(`{"prompt":"third","tools":["read"]}`)); err == nil {
		t.Fatal("shared childRuns budget was replenished for third child")
	}
	if readTool.effects.Load() != baseline+2 {
		t.Fatalf("unexpected effects after budget denials: %d", readTool.effects.Load())
	}
	closeCtx, cancelClose := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancelClose()
	if err := host.Close(closeCtx); err != nil {
		t.Fatal(err)
	}
}
