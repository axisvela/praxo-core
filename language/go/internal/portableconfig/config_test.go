package portableconfig

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

var proposalDir = func() string {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		panic("runtime.Caller failed")
	}
	dir := filepath.Dir(file)
	for {
		candidate := filepath.Join(dir, "spec", "proposals", "portable-config")
		if info, err := os.Stat(candidate); err == nil && info.IsDir() {
			return candidate
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			panic("portable-config fixtures not found")
		}
		dir = parent
	}
}()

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
	runSharedManifest(t, "fixtures/manifest.json")
}

func TestValidateMatchesSharedMCPManifest(t *testing.T) {
	runSharedManifest(t, "fixtures/mcp-manifest.json")
}

func runSharedManifest(t *testing.T, path string) {
	t.Helper()
	var fixture struct {
		Cases []manifestCase `json:"cases"`
	}
	if err := json.Unmarshal(readProposal(t, path), &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Cases) == 0 {
		t.Fatalf("%s has no cases", path)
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
	if !codes(diagnostics)["binding/CONFIG_BINDING_UNRESOLVED"] {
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

func extensionRegistry(t *testing.T, ids ...string) *BindingRegistry {
	t.Helper()
	items := NewBindingRegistry()
	if err := items.SetModelFactory(func(_, _ string) (model.Model, error) {
		return toolCallModel("catalog.lookup"), nil
	}); err != nil {
		t.Fatal(err)
	}
	if err := items.RegisterTool(RegisteredTool{
		ID: "tool.catalog-lookup.v1", Name: "catalog.lookup",
		Tool: &countTool{name: "catalog.lookup"},
	}); err != nil {
		t.Fatal(err)
	}
	if err := items.RegisterPolicy(RegisteredPolicy{
		ID: "policy.catalog-read.v1", Hook: allowPolicy{},
	}); err != nil {
		t.Fatal(err)
	}
	for _, id := range ids {
		if err := items.RegisterExtension(id, func(json.RawMessage) (any, error) {
			return struct{}{}, nil
		}); err != nil {
			t.Fatal(err)
		}
	}
	return items
}

func has(items []string, want string) bool {
	for _, item := range items {
		if item == want {
			return true
		}
	}
	return false
}

func TestAssembleRejectsUnknownRequiredExtension(t *testing.T) {
	_, _, diagnostics := AssembleWithReport(
		readProposal(t, "valid/with-extensions.json"),
		extensionRegistry(t).Binder(), false, 0)
	if !codes(diagnostics)["semantics/CONFIG_EXTENSION_UNSUPPORTED"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}

func TestAssembleSkipsUnknownOptionalExtension(t *testing.T) {
	_, report, diagnostics := AssembleWithReport(
		readProposal(t, "valid/with-extensions.json"),
		extensionRegistry(t, "middleware.pii-redaction.v1").Binder(), false, 0)
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if !has(report.Extensions, "middleware.pii-redaction.v1") ||
		!has(report.SkippedExtensions, "memory.vector.v1") {
		t.Fatalf("report = %+v", report)
	}
}

func TestAssembleResolvesRegisteredExtensions(t *testing.T) {
	_, report, diagnostics := AssembleWithReport(
		readProposal(t, "valid/with-extensions.json"),
		extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder(), false, 0)
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if len(report.SkippedExtensions) != 0 || !has(report.Extensions, "memory.vector.v1") {
		t.Fatalf("report = %+v", report)
	}
}

func TestAssembleRejectsExtensionResolverError(t *testing.T) {
	items := extensionRegistry(t, "memory.vector.v1")
	if err := items.RegisterExtension("middleware.pii-redaction.v1", func(json.RawMessage) (any, error) {
		return nil, fmt.Errorf("boom")
	}); err != nil {
		t.Fatal(err)
	}
	_, _, diagnostics := AssembleWithReport(
		readProposal(t, "valid/with-extensions.json"), items.Binder(), false, 0)
	if !codes(diagnostics)["binding/CONFIG_EXTENSION_UNRESOLVED"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}

func withoutLimits(t *testing.T, data []byte) []byte {
	t.Helper()
	var document map[string]any
	if err := json.Unmarshal(data, &document); err != nil {
		t.Fatal(err)
	}
	agentSection, ok := document["agent"].(map[string]any)
	if !ok {
		t.Fatal("agent section missing")
	}
	delete(agentSection, "limits")
	out, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	return out
}

type countingBinder struct {
	Binder
	modelCalls int
}

func (b *countingBinder) Model(adapter, name string) (model.Model, error) {
	b.modelCalls++
	return b.Binder.Model(adapter, name)
}

func TestAssembleRejectsDefaultMaxStepsAboveCeiling(t *testing.T) {
	data := withoutLimits(t, readProposal(t, "example.catalog-read.json"))
	_, diagnostics := Assemble(data, Dependencies{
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

func TestAssembleRejectsUnsupportedContractVersion(t *testing.T) {
	data := bytes.ReplaceAll(readProposal(t, "example.catalog-read.json"),
		[]byte(`"0.3.0"`), []byte(`"9.9.9"`))
	_, diagnostics := Assemble(data, Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        registry(&countTool{name: "catalog.lookup"}),
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	})
	if !codes(diagnostics)["semantics/CONFIG_CONTRACT_UNSUPPORTED"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}

func TestValidateRejectsOversizedOrDeepInput(t *testing.T) {
	_, diagnostics := Validate([]byte(strings.Repeat(" ", maxInputBytes+1)), false)
	if !codes(diagnostics)["parse/CONFIG_JSON_TOO_LARGE"] {
		t.Fatalf("oversized diagnostics = %+v", diagnostics)
	}
	deep := []byte(`{"agent":` + strings.Repeat("[", maxDepth) + strings.Repeat("]", maxDepth) + `}`)
	_, diagnostics = Validate(deep, false)
	if !codes(diagnostics)["parse/CONFIG_JSON_TOO_DEEP"] {
		t.Fatalf("deep diagnostics = %+v", diagnostics)
	}
}

func TestAssembleRejectsBeforeResolvingBindings(t *testing.T) {
	binder := &countingBinder{Binder: extensionRegistry(t).Binder()}
	_, _, diagnostics := AssembleWithReport(
		readProposal(t, "example.catalog-read.json"), binder, false, 4)
	if !codes(diagnostics)["semantics/CONFIG_LIMIT_EXCEEDS_CEILING"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if binder.modelCalls != 0 {
		t.Fatalf("model factory called %d times before static rejection", binder.modelCalls)
	}
}

func TestAssembleConfigRevalidatesAndHonorsHostNoPolicy(t *testing.T) {
	config, diagnostics := Validate(readProposal(t, "example.catalog-read.json"), false)
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	config.Agent.Governance.Policy = nil
	if _, diagnostics = AssembleConfig(config, extensionRegistry(t).Binder(), false, 0); !codes(diagnostics)["semantics/CONFIG_POLICY_REQUIRED"] {
		t.Fatalf("policy revalidation diagnostics = %+v", diagnostics)
	}

	noPolicy := bytes.ReplaceAll(readProposal(t, "example.catalog-read.json"),
		[]byte(`"policy": { "mode": "required", "binding": "policy.catalog-read.v1" }`),
		[]byte(`"policy": { "mode": "none" }`))
	config, diagnostics = Validate(noPolicy, true)
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if _, diagnostics = AssembleConfig(config, extensionRegistry(t).Binder(), false, 0); !codes(diagnostics)["semantics/CONFIG_POLICY_NOT_PERMITTED"] {
		t.Fatalf("host opt-in diagnostics = %+v", diagnostics)
	}
}

type hintBinder struct {
	Binder
	hints ModelHints
	calls int
}

func (b *hintBinder) ModelWithHints(adapter, name string, hints ModelHints) (model.Model, error) {
	b.hints = hints
	b.calls++
	return b.Binder.Model(adapter, name)
}

type mcpTestBinder struct {
	staticBinder
	servers map[string]MCPServerBinding
}

func (b mcpTestBinder) MCPServer(id, binding string) (MCPServerBinding, error) {
	instance, ok := b.servers[binding]
	if !ok || instance.ID != id || instance.Binding != binding {
		return MCPServerBinding{}, fmt.Errorf("unknown MCP server binding")
	}
	return instance, nil
}

func TestValidateAndBindMCPServers(t *testing.T) {
	valid := readProposal(t, "valid/with-mcp-servers.json")
	config, diagnostics := Validate(valid, false)
	if len(diagnostics) != 0 {
		t.Fatalf("valid MCP config diagnostics = %+v", diagnostics)
	}
	if len(config.MCPServers) != 1 || config.MCPServers[0].Binding != "calendar.remote.v1" {
		t.Fatalf("servers = %+v", config.MCPServers)
	}
	_, _, bindDiagnostics := AssembleConfigWithReport(config, nil, false, 0)
	if !codes(bindDiagnostics)["binding/CONFIG_BINDING_UNRESOLVED"] {
		t.Fatalf("missing MCP binding diagnostics = %+v", bindDiagnostics)
	}
	base := staticBinder{deps: Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        registry(&countTool{name: "catalog.lookup"}),
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	}}
	binder := mcpTestBinder{staticBinder: base, servers: map[string]MCPServerBinding{
		"calendar.remote.v1": {
			ID:           "calendar.calendar-read.v1",
			Binding:      "calendar.remote.v1",
			Capabilities: []string{"tools.list", "tools.call"},
		},
	}}
	_, report, bindDiagnostics := AssembleConfigWithReport(config, binder, false, 0)
	if len(bindDiagnostics) != 0 || len(report.MCPServers) != 1 || report.MCPServers[0] != "calendar.calendar-read.v1" {
		t.Fatalf("bound MCP report = %+v, diagnostics = %+v", report, bindDiagnostics)
	}
	binder.servers["calendar.remote.v1"] = MCPServerBinding{
		ID: "calendar.calendar-read.v1", Binding: "calendar.remote.v1",
		Capabilities: []string{"tools.list"},
	}
	_, _, bindDiagnostics = AssembleConfigWithReport(config, binder, false, 0)
	if !codes(bindDiagnostics)["binding/CONFIG_BINDING_UNRESOLVED"] {
		t.Fatalf("missing MCP capability diagnostics = %+v", bindDiagnostics)
	}
	var optional map[string]any
	if err := json.Unmarshal(valid, &optional); err != nil {
		t.Fatal(err)
	}
	optionalServers := optional["mcpServers"].([]any)
	optionalServers[0].(map[string]any)["required"] = false
	optionalJSON, _ := json.Marshal(optional)
	optionalConfig, diagnostics := Validate(optionalJSON, false)
	if len(diagnostics) != 0 {
		t.Fatalf("optional MCP diagnostics = %+v", diagnostics)
	}
	_, report, bindDiagnostics = AssembleConfigWithReport(optionalConfig, base, false, 0)
	if len(bindDiagnostics) != 0 || len(report.SkippedMCPServers) != 1 || report.SkippedMCPServers[0] != "calendar.calendar-read.v1" {
		t.Fatalf("optional MCP report = %+v, diagnostics = %+v", report, bindDiagnostics)
	}
	for name, replacement := range map[string]string{
		"transport": `"transport": "host-bound"`,
		"binding":   `"binding": "calendar.remote.v1"`,
	} {
		mutated := string(valid)
		switch name {
		case "transport":
			mutated = strings.Replace(mutated, replacement, `"transport": "stdio"`, 1)
		case "binding":
			mutated = strings.Replace(mutated, replacement, `"binding": "https://example.test/mcp"`, 1)
		}
		_, diagnostics := Validate([]byte(mutated), false)
		if len(diagnostics) == 0 {
			t.Fatalf("%s mutation accepted", name)
		}
	}
	var document map[string]any
	if err := json.Unmarshal(valid, &document); err != nil {
		t.Fatal(err)
	}
	servers := document["mcpServers"].([]any)
	document["mcpServers"] = append(servers, servers[0])
	duplicate, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	_, diagnostics = Validate(duplicate, false)
	if !codes(diagnostics)["semantics/CONFIG_DUPLICATE_MCP_SERVER"] {
		t.Fatalf("duplicate MCP diagnostics = %+v", diagnostics)
	}
}

func TestAssemblePassesModelHints(t *testing.T) {
	base := staticBinder{deps: Dependencies{
		Model:        toolCallModel("catalog.lookup"),
		Tools:        registry(&countTool{name: "catalog.lookup"}),
		Policy:       allowPolicy{},
		Capabilities: []string{"final-tool-reauthorization"},
	}}
	binder := &hintBinder{Binder: base}
	_, diagnostics := AssembleWithBinder(readProposal(t, "example.catalog-read.json"), binder, false, 0)
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if binder.calls != 1 {
		t.Fatalf("hinted model calls = %d", binder.calls)
	}
	if binder.hints.BaseURL != "https://models.example.com/v1" {
		t.Fatalf("base url = %q", binder.hints.BaseURL)
	}
	if binder.hints.CredentialEnv != "PRAXO_API_KEY" {
		t.Fatalf("credential env = %q", binder.hints.CredentialEnv)
	}
	if binder.hints.TimeoutMS != 30000 {
		t.Fatalf("timeout = %d", binder.hints.TimeoutMS)
	}
}
