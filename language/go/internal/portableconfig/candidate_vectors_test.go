package portableconfig

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type configVectorModel struct{ calls *atomic.Int32 }

func (m configVectorModel) Generate(context.Context, model.Request) (model.Response, error) {
	m.calls.Add(1)
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "configured"}}, nil
}

type configCaseVector struct {
	ID, Bindings, InstalledContract, InlineCommand string
	Required                                       *bool
	HostCapabilities                               *[]string
	Expect                                         struct {
		Decision string
		Skipped  []string
	}
}

type nativeConfigEntry struct {
	ID     string `json:"id"`
	Result struct {
		Decision string   `json:"decision"`
		Skipped  []string `json:"skipped"`
	} `json:"result"`
}

func loadConfigManifest() (json.RawMessage, MCPServerBinding, []configCaseVector, error) {
	data, err := os.ReadFile(filepath.Join(proposalDir, "../0.4.0/configuration.json"))
	if err != nil {
		return nil, MCPServerBinding{}, nil, err
	}
	var manifest struct {
		Document json.RawMessage
		Binding  MCPServerBinding
		Cases    []configCaseVector
	}
	err = json.Unmarshal(data, &manifest)
	return manifest.Document, manifest.Binding, manifest.Cases, err
}

func replayNativeConfigCase(documentRaw json.RawMessage, binding MCPServerBinding, vector configCaseVector) (nativeConfigEntry, *agent.Agent, int32, int32, error) {
	var entry nativeConfigEntry
	entry.ID = vector.ID
	entry.Result.Skipped = []string{}
	var document map[string]any
	if err := json.Unmarshal(documentRaw, &document); err != nil {
		return entry, nil, 0, 0, err
	}
	server := document["mcpServers"].([]any)[0].(map[string]any)
	if vector.Required != nil {
		server["required"] = *vector.Required
	}
	if vector.InlineCommand != "" {
		server["command"] = vector.InlineCommand
	}
	var factories, calls atomic.Int32
	registry := NewBindingRegistry()
	if err := registry.SetModelFactory(func(string, string) (model.Model, error) {
		factories.Add(1)
		return configVectorModel{calls: &calls}, nil
	}); err != nil {
		return entry, nil, 0, 0, err
	}
	if err := registry.RegisterPolicy(RegisteredPolicy{ID: "policy.read.v1", Hook: allowPolicy{}}); err != nil {
		return entry, nil, 0, 0, err
	}
	capabilities := []string{"final-tool-reauthorization"}
	if vector.HostCapabilities != nil {
		capabilities = *vector.HostCapabilities
	}
	for _, capability := range capabilities {
		if err := registry.AddCapability(capability); err != nil {
			return entry, nil, 0, 0, err
		}
	}
	binder := candidateMCPBinder{Binder: registry.Binder(), instance: binding}
	switch vector.Bindings {
	case "matching":
	case "absent":
		binder.instance, binder.err = MCPServerBinding{}, ErrMCPBindingAbsent
	case "mismatched":
		binder.instance.ID = "mismatched.v1"
	case "missing-capability":
		binder.instance.Capabilities = []string{"tools.list"}
	default:
		return entry, nil, 0, 0, &diagnosticError{"unhandled binding case " + vector.Bindings}
	}
	raw, err := json.Marshal(document)
	if err != nil {
		return entry, nil, 0, 0, err
	}
	var created *agent.Agent
	var report AssemblyReport
	var diagnostics []Diagnostic
	if vector.InstalledContract == "0.3.0" {
		created, report, diagnostics = AssembleWithReport(raw, binder, false, 0)
	} else if vector.InstalledContract == "" {
		created, report, diagnostics = AssembleCandidateWithReport(raw, binder, false, 0)
	} else {
		return entry, nil, 0, 0, &diagnosticError{"unhandled contract " + vector.InstalledContract}
	}
	entry.Result.Decision = "accepted"
	if len(diagnostics) > 0 {
		switch diagnostics[0].Code {
		case "CONFIG_CONTRACT_UNSUPPORTED":
			entry.Result.Decision = "contract-denied"
		case "CONFIG_CAPABILITY_UNSUPPORTED":
			entry.Result.Decision = "capability-denied"
		case "CONFIG_BINDING_UNRESOLVED":
			entry.Result.Decision = "binding-denied"
		case "CONFIG_SCHEMA_INVALID":
			entry.Result.Decision = "schema-denied"
		default:
			return entry, nil, 0, 0, &diagnosticError{"unhandled diagnostic " + diagnostics[0].Code}
		}
	}
	entry.Result.Skipped = append([]string{}, report.SkippedMCPServers...)
	return entry, created, factories.Load(), calls.Load(), nil
}

type diagnosticError struct{ message string }

func (e *diagnosticError) Error() string { return e.message }

func TestSharedConfigurationCasesThroughNativeCandidate(t *testing.T) {
	document, binding, cases, err := loadConfigManifest()
	if err != nil {
		t.Fatal(err)
	}
	if len(cases) != 8 {
		t.Fatalf("review new native config cases: %d", len(cases))
	}
	for _, vector := range cases {
		t.Run(vector.ID, func(t *testing.T) {
			entry, created, factories, calls, err := replayNativeConfigCase(document, binding, vector)
			if err != nil {
				t.Fatal(err)
			}
			if entry.Result.Decision != vector.Expect.Decision || !reflect.DeepEqual(entry.Result.Skipped, vector.Expect.Skipped) || calls != 0 {
				t.Fatalf("entry=%+v modelCalls=%d", entry, calls)
			}
			if entry.Result.Decision == "accepted" {
				if created == nil {
					t.Fatal("accepted without an Agent")
				}
				result, err := created.Run(context.Background(), agent.Session{ID: vector.ID}, "run")
				if err != nil || result.Output != "configured" {
					t.Fatalf("native run: %+v %v", result, err)
				}
			} else if created != nil || factories != 0 {
				t.Fatalf("rejected candidate resolved a model: %d", factories)
			}
		})
	}
}

func TestExportNativeConfigurationTranscript(t *testing.T) {
	target := os.Getenv("PRAXO_SPEC04_CONFIG_TRANSCRIPT")
	if target == "" {
		return
	}
	document, binding, cases, err := loadConfigManifest()
	if err != nil {
		t.Fatal(err)
	}
	out := make([]nativeConfigEntry, 0, len(cases))
	for _, vector := range cases {
		entry, _, _, _, err := replayNativeConfigCase(document, binding, vector)
		if err != nil {
			t.Fatal(err)
		}
		out = append(out, entry)
	}
	data, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(target, data, 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestCandidateConsumesStrictNumericManifest(t *testing.T) {
	data, err := os.ReadFile(filepath.Join(proposalDir, "strict-numeric/manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	var manifest struct {
		Cases []struct {
			File          string
			AllowNoPolicy bool
			Expect        []Diagnostic
		}
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		t.Fatal(err)
	}
	if len(manifest.Cases) == 0 {
		t.Fatal("strict numeric manifest is empty")
	}
	for _, vector := range manifest.Cases {
		t.Run(vector.File, func(t *testing.T) {
			created, _, diagnostics := AssembleCandidateWithReport(candidateData(t, vector.File), nil, vector.AllowNoPolicy, 0)
			if created != nil {
				t.Fatal("non-finite extension value produced an Agent")
			}
			for _, expected := range vector.Expect {
				if !codes(diagnostics)[expected.Stage+"/"+expected.Code] {
					t.Fatalf("missing strict numeric refusal: %+v", diagnostics)
				}
			}
		})
	}
}

func TestCandidateConsumesVersionIsolatedConfigManifest(t *testing.T) {
	data, err := os.ReadFile(filepath.Join(proposalDir, "../0.4.0/config-manifest.json"))
	if err != nil {
		t.Fatal(err)
	}
	var manifest struct {
		TargetSpecVersion string `json:"targetSpecVersion"`
		Cases             []struct {
			Source            string       `json:"source"`
			File              string       `json:"file"`
			Valid             bool         `json:"valid"`
			HostAllowNoPolicy bool         `json:"hostAllowNoPolicy"`
			Expect            []Diagnostic `json:"expect"`
		}
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		t.Fatal(err)
	}
	if manifest.TargetSpecVersion != "0.4.0" || len(manifest.Cases) != 40 {
		t.Fatalf("unexpected version-isolated manifest: version=%s cases=%d", manifest.TargetSpecVersion, len(manifest.Cases))
	}
	coveredSources := map[string]int{}
	for _, vector := range manifest.Cases {
		t.Run(vector.Source+"/"+vector.File, func(t *testing.T) {
			coveredSources[vector.Source]++
			raw, err := os.ReadFile(filepath.Join(proposalDir, vector.File))
			if err != nil {
				t.Fatal(err)
			}
			raw = []byte(strings.ReplaceAll(string(raw), `"contractVersion": "0.3.0"`, `"contractVersion": "0.4.0"`))
			binder := fullCandidateBinder(t, raw)
			created, report, diagnostics := AssembleCandidateWithReport(raw, binder, vector.HostAllowNoPolicy, 0)
			if report.Release != nil {
				defer report.Release()
			}
			if vector.Valid {
				if created == nil || len(diagnostics) != 0 {
					t.Fatalf("valid 0.4.0 document rejected: %+v", diagnostics)
				}
			} else {
				if created != nil || len(diagnostics) == 0 {
					t.Fatalf("invalid document accepted: created=%v diagnostics=%+v", created, diagnostics)
				}
				got := map[string]bool{}
				for _, d := range diagnostics {
					got[d.Stage+"/"+d.Code] = true
				}
				for _, expected := range vector.Expect {
					if !got[expected.Stage+"/"+expected.Code] {
						t.Fatalf("missing %s/%s in %+v", expected.Stage, expected.Code, diagnostics)
					}
				}
			}
		})
	}
	for source, want := range map[string]int{"fixtures/manifest.json": 32, "fixtures/mcp-manifest.json": 6, "strict-numeric/manifest.json": 2} {
		if coveredSources[source] != want {
			t.Fatalf("source %s count = %d, want %d", source, coveredSources[source], want)
		}
	}
}

func fullCandidateBinder(t *testing.T, raw []byte) Binder {
	t.Helper()
	registry := NewBindingRegistry()
	if err := registry.SetModelFactory(func(string, string) (model.Model, error) {
		return &scriptModel{responses: []model.Response{
			{Message: model.Message{Role: model.RoleAssistant, Content: "done"}},
		}}, nil
	}); err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Agent struct {
			Tools        []ToolBinding `json:"tools"`
			Requirements []string      `json:"requirements"`
			Governance   Governance    `json:"governance"`
		} `json:"agent"`
		MCPServers []MCPServer `json:"mcpServers"`
		Extensions []Extension `json:"extensions"`
	}
	_ = json.Unmarshal(raw, &doc)
	for _, item := range doc.Agent.Tools {
		_ = registry.RegisterTool(RegisteredTool{ID: item.Binding, Name: item.Name, Tool: &countTool{name: item.Name}})
	}
	if doc.Agent.Governance.Policy != nil && doc.Agent.Governance.Policy.Binding != "" {
		_ = registry.RegisterPolicy(RegisteredPolicy{ID: doc.Agent.Governance.Policy.Binding, Hook: allowPolicy{}})
	}
	_ = registry.RegisterPolicy(RegisteredPolicy{ID: "policy.catalog-read.v1", Hook: allowPolicy{}})
	for _, extension := range doc.Extensions {
		_ = registry.RegisterExtension(extension.ID, func(json.RawMessage) (any, error) { return struct{}{}, nil })
	}
	for _, requirement := range doc.Agent.Requirements {
		_ = registry.AddCapability(requirement)
	}
	base := registry.Binder()
	servers := map[string]MCPServerBinding{}
	for _, server := range doc.MCPServers {
		servers[server.Binding] = MCPServerBinding{ID: server.ID, Binding: server.Binding, Capabilities: server.Capabilities}
	}
	return lifecycleTestBinder{Binder: base, servers: servers}
}

type lifecycleTestBinder struct {
	Binder
	servers map[string]MCPServerBinding
}

func (b lifecycleTestBinder) MCPServer(id, binding string) (MCPServerBinding, error) {
	instance, ok := b.servers[binding]
	if !ok || instance.ID != id {
		return MCPServerBinding{}, ErrMCPBindingAbsent
	}
	return instance, nil
}

func (lifecycleTestBinder) Plan(id string, _ json.RawMessage) (ExtensionPlan, error) {
	return ExtensionPlan{ID: id, Version: "1.0.0", Digest: "sha256:fixture"}, nil
}

func (lifecycleTestBinder) Verify(plan ExtensionPlan) error {
	if plan.ID == "" {
		return errors.New("invalid extension plan")
	}
	return nil
}

func (lifecycleTestBinder) Install(plan ExtensionPlan) (any, error) {
	return plan.ID, nil
}

func (lifecycleTestBinder) Activate(_ any) error { return nil }
func (lifecycleTestBinder) Cleanup(_ any) error  { return nil }

type serverMapBinder struct {
	Binder
	servers map[string]MCPServerBinding
}

func (b serverMapBinder) MCPServer(id, binding string) (MCPServerBinding, error) {
	instance, ok := b.servers[binding]
	if !ok || instance.ID != id {
		return MCPServerBinding{}, ErrMCPBindingAbsent
	}
	return instance, nil
}

func TestMCPIdentifiersFollowSchemaWithoutWeakeningExtensionIDs(t *testing.T) {
	data := readProposal(t, "valid/with-mcp-servers.json")
	var document map[string]any
	if err := json.Unmarshal(data, &document); err != nil {
		t.Fatal(err)
	}
	document["mcpServers"].([]any)[0].(map[string]any)["id"] = "catalog.v1"
	raw, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	if _, diagnostics := Validate(raw, false); len(diagnostics) != 0 {
		t.Fatalf("schema-valid MCP id rejected: %+v", diagnostics)
	}
	document["extensions"] = []any{map[string]any{"id": "catalog.v1"}}
	raw, err = json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	if _, diagnostics := Validate(raw, false); !codes(diagnostics)["schema/CONFIG_SCHEMA_INVALID"] {
		t.Fatalf("extension id grammar was widened: %+v", diagnostics)
	}
}
