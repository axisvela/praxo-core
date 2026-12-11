package portableconfig

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/axisvela/praxo-core/v2/pkg/agent"
	"github.com/axisvela/praxo-core/v2/pkg/model"
	"github.com/axisvela/praxo-core/v2/pkg/policy"
	"github.com/axisvela/praxo-core/v2/pkg/tool"
)

const proposalDir = "../../spec/proposals/portable-config"

type manifestCase struct {
	File              string `json:"file"`
	Valid             bool   `json:"valid"`
	HostAllowNoPolicy bool   `json:"hostAllowNoPolicy"`
	Expect            []struct {
		Stage string `json:"stage"`
		Code  string `json:"code"`
	} `json:"expect"`
}

func readProposal(t *testing.T, name string) []byte {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(proposalDir, filepath.FromSlash(name)))
	if err != nil {
		t.Fatalf("read %s: %v", name, err)
	}
	return data
}

func codes(diagnostics []Diagnostic) map[string]bool {
	out := map[string]bool{}
	for _, item := range diagnostics {
		out[item.Stage+"/"+item.Code] = true
	}
	return out
}

func TestValidateMatchesSharedManifest(t *testing.T) {
	var fixture struct {
		Cases []manifestCase `json:"cases"`
	}
	if err := json.Unmarshal(readProposal(t, "fixtures/manifest.json"), &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Cases) == 0 {
		t.Fatal("manifest has no cases")
	}
	for _, test := range fixture.Cases {
		t.Run(test.File, func(t *testing.T) {
			_, diagnostics := Validate(readProposal(t, test.File), test.HostAllowNoPolicy)
			if got := len(diagnostics) == 0; got != test.Valid {
				t.Fatalf("valid = %v, want %v; diagnostics = %+v", got, test.Valid, diagnostics)
			}
			got := codes(diagnostics)
			for _, expected := range test.Expect {
				if !got[expected.Stage+"/"+expected.Code] {
					t.Fatalf("missing %s/%s in %+v", expected.Stage, expected.Code, diagnostics)
				}
			}
		})
	}
}

type scriptModel struct {
	responses []model.Response
	requests  []model.Request
}

func (m *scriptModel) Generate(_ context.Context, request model.Request) (model.Response, error) {
	m.requests = append(m.requests, request)
	if len(m.responses) == 0 {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
	}
	response := m.responses[0]
	m.responses = m.responses[1:]
	return response, nil
}

type countTool struct {
	name  string
	calls int
}

func (t *countTool) Name() string        { return t.name }
func (t *countTool) Description() string { return t.name }
func (t *countTool) Invoke(context.Context, map[string]any) (any, error) {
	t.calls++
	return map[string]any{"ok": true}, nil
}

type allowPolicy struct{}

func (allowPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: true}, nil
}

type denyToolPolicy struct{}

func (denyToolPolicy) Authorize(_ context.Context, action policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: action.Kind != "tool.invoke", Reason: "tool denied"}, nil
}

func toolCallModel(name string) *scriptModel {
	return &scriptModel{responses: []model.Response{
		{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{{ID: "c1", Name: name, Arguments: map[string]any{}}}}},
		{Message: model.Message{Role: model.RoleAssistant, Content: "done"}},
	}}
}

func registry(entry *countTool) *tool.Registry {
	items := tool.NewRegistry()
	items.Register(entry)
	return items
}

func TestAssembleRunsDeclaredTool(t *testing.T) {
	entry := &countTool{name: "catalog.lookup"}
	created, diagnostics := Assemble(readProposal(t, "example.catalog-read.json"), Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        registry(entry),
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	})
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	result, err := created.Run(context.Background(), agent.Session{ID: "s"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	if result.Output != "done" || entry.calls != 1 {
		t.Fatalf("output = %q calls = %d", result.Output, entry.calls)
	}
}

func TestAssemblePolicyDenialHasZeroToolEffects(t *testing.T) {
	entry := &countTool{name: "catalog.lookup"}
	created, diagnostics := Assemble(readProposal(t, "example.catalog-read.json"), Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        registry(entry),
		Policy:       denyToolPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	})
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if _, err := created.Run(context.Background(), agent.Session{ID: "s"}, "go"); err == nil {
		t.Fatal("expected policy denial")
	}
	if entry.calls != 0 {
		t.Fatalf("denied tool executed %d times", entry.calls)
	}
}

func TestAssembleAllRegisteredExcludesLateTool(t *testing.T) {
	entry := &countTool{name: "catalog.lookup"}
	items := registry(entry)
	created, diagnostics := Assemble(readProposal(t, "valid/all-registered.json"), Dependencies{
		Model:        toolCallModel("late"),
		Tools:        items,
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	})
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	late := &countTool{name: "late"}
	items.Register(late)
	if _, err := created.Run(context.Background(), agent.Session{ID: "s"}, "go"); err == nil {
		t.Fatal("expected late tool rejection")
	}
	if late.calls != 0 {
		t.Fatalf("late tool executed %d times", late.calls)
	}
}

func TestAssembleRejectsUnregisteredToolBinding(t *testing.T) {
	_, diagnostics := Assemble(readProposal(t, "example.catalog-read.json"), Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        tool.NewRegistry(),
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	})
	if !codes(diagnostics)["semantics/CONFIG_BINDING_UNRESOLVED"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}

func TestAssembleRejectsUnsupportedCapability(t *testing.T) {
	data := bytes.ReplaceAll(readProposal(t, "example.catalog-read.json"),
		[]byte("final-tool-reauthorization"), []byte("unknown-capability"))
	_, diagnostics := Assemble(data, Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        registry(&countTool{name: "catalog.lookup"}),
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	})
	if !codes(diagnostics)["semantics/CONFIG_CAPABILITY_UNSUPPORTED"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}

func TestAssembleRejectsMaxStepsAboveCeiling(t *testing.T) {
	_, diagnostics := Assemble(readProposal(t, "example.catalog-read.json"), Dependencies{
		Model:           toolCallModel("catalog.lookup"),
		Tools:           registry(&countTool{name: "catalog.lookup"}),
		Policy:          allowPolicy{},
		MaxStepsCeiling: 4,
		Capabilities:    []string{"final-tool-reauthorization"},
	})
	if !codes(diagnostics)["semantics/CONFIG_LIMIT_EXCEEDS_CEILING"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}
