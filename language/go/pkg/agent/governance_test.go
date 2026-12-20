package agent

import (
	"context"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type namedCallModel struct {
	name  string
	calls int
}

func (m *namedCallModel) Generate(context.Context, model.Request) (model.Response, error) {
	m.calls++
	if m.calls == 1 {
		return model.Response{Message: model.Message{
			Role:      model.RoleAssistant,
			ToolCalls: []model.ToolCall{{ID: "c1", Name: m.name, Arguments: map[string]any{"value": "x"}}},
		}}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "final"}}, nil
}

type namedTool struct {
	name  string
	calls int
}

func (t *namedTool) Name() string        { return t.name }
func (t *namedTool) Description() string { return t.name }
func (t *namedTool) Invoke(context.Context, map[string]any) (any, error) {
	t.calls++
	return "ok", nil
}

func governedRegistry(names ...string) (*tool.Registry, map[string]*namedTool) {
	registry := tool.NewRegistry()
	tracked := make(map[string]*namedTool, len(names))
	for _, name := range names {
		entry := &namedTool{name: name}
		tracked[name] = entry
		registry.Register(entry)
	}
	return registry, tracked
}

func TestDirectAgentConstructionRejectedAtRun(t *testing.T) {
	ag := &Agent{Model: simpleModel{}}
	_, err := ag.Run(context.Background(), Session{ID: "s1"}, "go")
	if err == nil || !strings.Contains(err.Error(), "build with") {
		t.Fatalf("direct construction should be rejected: %v", err)
	}
}

func TestNewDefaultsToGoverned(t *testing.T) {
	_, err := New(Options{Model: simpleModel{}})
	if err == nil || !strings.Contains(err.Error(), "policy required") {
		t.Fatalf("New should require policy by default: %v", err)
	}
}

func TestNewGovernedRequiresPolicy(t *testing.T) {
	_, err := NewGoverned(Options{Model: simpleModel{}, Scope: &ToolScope{Mode: ToolScopeNone}})
	if err == nil || !strings.Contains(err.Error(), "policy required") {
		t.Fatalf("error = %v", err)
	}
}

func TestNewGovernedRequiresExplicitScope(t *testing.T) {
	_, err := NewGoverned(Options{Model: simpleModel{}, Policy: allowPolicy{}})
	if err == nil || !strings.Contains(err.Error(), "explicit tool scope required") {
		t.Fatalf("error = %v", err)
	}
}

func TestNewGovernedPolicyOptOutIsIndependent(t *testing.T) {
	if _, err := NewGoverned(Options{Model: simpleModel{}, AllowNoPolicy: true}); err == nil {
		t.Fatal("policy opt-out must not disable the scope requirement")
	}
	ag, err := NewGoverned(Options{
		Model:         simpleModel{},
		AllowNoPolicy: true,
		Scope:         &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	result, err := ag.Run(context.Background(), Session{ID: "s1"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	if result.Output != "ok" {
		t.Fatalf("output = %q", result.Output)
	}
}

func TestNewGovernedNoneExposesNoTools(t *testing.T) {
	tools, tracked := governedRegistry("echo")
	ag, err := NewGoverned(Options{
		Model:  &namedCallModel{name: "echo"},
		Policy: allowPolicy{},
		Tools:  tools,
		Scope:  &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), Session{ID: "s1"}, "go"); err == nil {
		t.Fatal("expected the tool call to be rejected")
	}
	if tracked["echo"].calls != 0 {
		t.Fatal("none scope executed a tool")
	}
}

func TestNewGovernedNamedFiltersTools(t *testing.T) {
	tools, tracked := governedRegistry("echo", "other")
	ag, err := NewGoverned(Options{
		Model:  &namedCallModel{name: "echo"},
		Policy: allowPolicy{},
		Tools:  tools,
		Scope:  &ToolScope{Mode: ToolScopeNamed, Names: []string{"echo"}},
	})
	if err != nil {
		t.Fatal(err)
	}
	result, err := ag.Run(context.Background(), Session{ID: "s1"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	if result.Output != "final" || tracked["echo"].calls != 1 || tracked["other"].calls != 0 {
		t.Fatalf("named scope result=%q echo=%d other=%d",
			result.Output, tracked["echo"].calls, tracked["other"].calls)
	}
}

func TestNewGovernedNamedRejectsUnregistered(t *testing.T) {
	tools, _ := governedRegistry("echo")
	_, err := NewGoverned(Options{
		Model:  simpleModel{},
		Policy: allowPolicy{},
		Tools:  tools,
		Scope:  &ToolScope{Mode: ToolScopeNamed, Names: []string{"missing"}},
	})
	if err == nil || !strings.Contains(err.Error(), "not registered") {
		t.Fatalf("error = %v", err)
	}
}

func TestNewGovernedNamedRequiresRegistry(t *testing.T) {
	_, err := NewGoverned(Options{
		Model:  simpleModel{},
		Policy: allowPolicy{},
		Scope:  &ToolScope{Mode: ToolScopeNamed, Names: []string{"echo"}},
	})
	if err == nil || !strings.Contains(err.Error(), "tool registry") {
		t.Fatalf("error = %v", err)
	}
}

func TestNewGovernedAllRegisteredSnapshot(t *testing.T) {
	tools, tracked := governedRegistry("echo")
	ag, err := NewGoverned(Options{
		Model:  &namedCallModel{name: "late"},
		Policy: allowPolicy{},
		Tools:  tools,
		Scope:  &ToolScope{Mode: ToolScopeAllRegistered},
	})
	if err != nil {
		t.Fatal(err)
	}
	late := &namedTool{name: "late"}
	tools.Register(late)
	ag.AllowedTools = []string{"late"}
	for _, spec := range ag.toolSpecs() {
		if spec.Name == "late" {
			t.Fatal("scope advertised a tool registered after assembly")
		}
	}
	if _, ok := ag.governedTools["late"]; ok {
		t.Fatal("scope absorbed a tool registered after assembly")
	}
	if _, err := ag.Run(context.Background(), Session{ID: "s1"}, "go"); err == nil {
		t.Fatal("expected the late tool to be rejected")
	}
	if late.calls != 0 || tracked["echo"].calls != 0 {
		t.Fatal("snapshot executed a tool")
	}
}

type versionedTool struct {
	name    string
	version string
	calls   int
}

func (t *versionedTool) Name() string        { return t.name }
func (t *versionedTool) Description() string { return t.version }
func (t *versionedTool) Spec() model.ToolSpec {
	return model.ToolSpec{Name: t.name, Description: t.version, Parameters: map[string]any{"type": "object"}}
}
func (t *versionedTool) Invoke(context.Context, map[string]any) (any, error) {
	t.calls++
	return t.version, nil
}

func TestNewGovernedBindsToolInstancesAtAssembly(t *testing.T) {
	for _, mode := range []ToolScopeMode{ToolScopeNamed, ToolScopeAllRegistered} {
		t.Run(string(rune('0'+int(mode))), func(t *testing.T) {
			original := &versionedTool{name: "echo", version: "original"}
			replacement := &versionedTool{name: "echo", version: "replacement"}
			tools := tool.NewRegistry()
			tools.Register(original)
			scope := &ToolScope{Mode: mode, Names: []string{"echo"}}
			ag, err := NewGoverned(Options{
				Model:  &namedCallModel{name: "echo"},
				Policy: allowPolicy{},
				Tools:  tools,
				Scope:  scope,
			})
			if err != nil {
				t.Fatal(err)
			}
			tools.Register(replacement)
			if specs := ag.toolSpecs(); len(specs) != 1 || specs[0].Description != "original" {
				t.Fatalf("specs after replacement = %+v", specs)
			}
			if _, err := ag.Run(context.Background(), Session{ID: "s1"}, "go"); err != nil {
				t.Fatal(err)
			}
			if original.calls != 1 || replacement.calls != 0 {
				t.Fatalf("original=%d replacement=%d, want 1/0", original.calls, replacement.calls)
			}
		})
	}
}

func TestNewGovernedLegacyAllowedToolsBecomesNamed(t *testing.T) {
	tools, tracked := governedRegistry("echo")
	ag, err := NewGoverned(Options{
		Model:        &namedCallModel{name: "echo"},
		Policy:       allowPolicy{},
		Tools:        tools,
		AllowedTools: []string{"echo"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), Session{ID: "s1"}, "go"); err != nil {
		t.Fatal(err)
	}
	if tracked["echo"].calls != 1 {
		t.Fatalf("echo calls = %d", tracked["echo"].calls)
	}
}

func TestNewGovernedRejectsLegacyAndScope(t *testing.T) {
	tools, _ := governedRegistry("echo")
	_, err := NewGoverned(Options{
		Model:        simpleModel{},
		Policy:       allowPolicy{},
		Tools:        tools,
		AllowedTools: []string{"echo"},
		Scope:        &ToolScope{Mode: ToolScopeNamed, Names: []string{"echo"}},
	})
	if err == nil || !strings.Contains(err.Error(), "must not be combined") {
		t.Fatalf("error = %v", err)
	}
}

func TestNewGovernedRejectsPolicyConflict(t *testing.T) {
	_, err := NewGoverned(Options{
		Model:         simpleModel{},
		RequirePolicy: true,
		AllowNoPolicy: true,
		Scope:         &ToolScope{Mode: ToolScopeNone},
	})
	if err == nil || !strings.Contains(err.Error(), "conflicts") {
		t.Fatalf("error = %v", err)
	}
}

func TestNewGovernedUnknownModeRejected(t *testing.T) {
	_, err := NewGoverned(Options{
		Model:  simpleModel{},
		Policy: allowPolicy{},
		Scope:  &ToolScope{Mode: ToolScopeMode(42)},
	})
	if err == nil {
		t.Fatal("expected an unknown scope mode error")
	}
}
