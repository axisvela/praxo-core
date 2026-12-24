package portableconfig

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
)

type candidateMCPBinder struct {
	Binder
	instance MCPServerBinding
	err      error
}

func (b candidateMCPBinder) MCPServer(string, string) (MCPServerBinding, error) {
	return b.instance, b.err
}

func candidateData(t *testing.T, file string) []byte {
	t.Helper()
	return bytes.ReplaceAll(readProposal(t, file), []byte(`"0.3.0"`), []byte(`"0.4.0"`))
}

func candidateBinder(t *testing.T) Binder {
	t.Helper()
	registry := extensionRegistry(t)
	if err := registry.AddCapability("final-tool-reauthorization"); err != nil {
		t.Fatal(err)
	}
	return registry.Binder()
}

func TestCandidateContractIsolationAndNativeRun(t *testing.T) {
	base := candidateBinder(t)
	candidate := candidateData(t, "example.catalog-read.json")
	created, _, diagnostics := AssembleCandidateWithReport(candidate, base, false, 0)
	if len(diagnostics) != 0 {
		t.Fatalf("candidate: %+v", diagnostics)
	}
	if _, err := created.Run(context.Background(), agent.Session{ID: "candidate"}, "lookup"); err != nil {
		t.Fatal(err)
	}
	_, _, diagnostics = AssembleWithReport(candidate, base, false, 0)
	if !codes(diagnostics)["semantics/CONFIG_CONTRACT_UNSUPPORTED"] {
		t.Fatalf("active accepted candidate: %+v", diagnostics)
	}
	_, _, diagnostics = AssembleCandidateWithReport(readProposal(t, "example.catalog-read.json"), base, false, 0)
	if !codes(diagnostics)["semantics/CONFIG_CONTRACT_UNSUPPORTED"] {
		t.Fatalf("candidate downgraded: %+v", diagnostics)
	}
	_, _, diagnostics = AssembleWithReport(readProposal(t, "example.catalog-read.json"), base, false, 0)
	if len(diagnostics) != 0 {
		t.Fatalf("old path changed: %+v", diagnostics)
	}
}

func TestCandidateOptionalMCPRejectsPresentMismatch(t *testing.T) {
	var document map[string]any
	if err := json.Unmarshal(candidateData(t, "valid/with-mcp-servers.json"), &document); err != nil {
		t.Fatal(err)
	}
	document["mcpServers"].([]any)[0].(map[string]any)["required"] = false
	data, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	valid := MCPServerBinding{ID: "calendar.calendar-read.v1", Binding: "calendar.remote.v1", Capabilities: []string{"tools.list", "tools.call"}}
	for _, test := range []struct {
		name     string
		instance MCPServerBinding
		err      error
		skip     bool
		accept   bool
	}{
		{name: "absent", err: ErrMCPBindingAbsent, skip: true, accept: true},
		{name: "resolver-error", err: errors.New("resolver failed")},
		{name: "absent-error-with-present-binding", instance: valid, err: ErrMCPBindingAbsent},
		{name: "identity", instance: MCPServerBinding{ID: "wrong", Binding: valid.Binding}},
		{name: "binding", instance: MCPServerBinding{ID: valid.ID, Binding: "wrong"}},
		{name: "capability", instance: MCPServerBinding{ID: valid.ID, Binding: valid.Binding, Capabilities: []string{"tools.list"}}},
		{name: "valid", instance: valid, accept: true},
	} {
		t.Run(test.name, func(t *testing.T) {
			counted := &countingBinder{Binder: candidateBinder(t)}
			binder := candidateMCPBinder{Binder: counted, instance: test.instance, err: test.err}
			created, report, diagnostics := AssembleCandidateWithReport(data, binder, false, 0)
			if test.accept {
				if len(diagnostics) != 0 || created == nil {
					t.Fatalf("unexpected rejection: %+v", diagnostics)
				}
				if (len(report.SkippedMCPServers) == 1) != test.skip {
					t.Fatalf("skip report: %+v", report)
				}
			} else {
				if created != nil || !codes(diagnostics)["binding/CONFIG_BINDING_UNRESOLVED"] || counted.modelCalls != 0 {
					t.Fatalf("mismatch reached model factory: calls=%d diagnostics=%+v", counted.modelCalls, diagnostics)
				}
			}
		})
	}
}

func TestCandidateNestedNumericOverflowBeforeBindings(t *testing.T) {
	data := candidateData(t, "example.catalog-read.json")
	data = append([]byte(`{"extensions":[{"id":"example.numeric.v1","required":false,"config":{"nested":[1e999]}}],`), bytes.TrimPrefix(bytes.TrimSpace(data), []byte("{"))...)
	binder := &countingBinder{Binder: candidateBinder(t)}
	created, _, diagnostics := AssembleCandidateWithReport(data, binder, false, 0)
	if created != nil || !codes(diagnostics)["parse/CONFIG_JSON_INVALID"] || binder.modelCalls != 0 {
		t.Fatalf("overflow: calls=%d diagnostics=%+v", binder.modelCalls, diagnostics)
	}
}

func TestCandidateExtensionPreflightAndCleanup(t *testing.T) {
	data := candidateData(t, "valid/with-extensions.json")
	for _, mode := range []string{"verify", "install", "activate", "success"} {
		t.Run(mode, func(t *testing.T) {
			base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
			installer := &planInstaller{Binder: base}
			switch mode {
			case "verify":
				installer.failVerify = "memory.vector.v1"
			case "install":
				installer.failInstall = "memory.vector.v1"
				installer.cleanupErr = errors.New("cleanup failed")
			case "activate":
				installer.failActivate = "memory.vector.v1"
			}
			created, report, diagnostics := AssembleCandidateWithReport(data, installer, false, 0)
			if mode == "success" {
				if created == nil || len(diagnostics) != 0 || report.Release == nil {
					t.Fatalf("candidate lifecycle: %+v", diagnostics)
				}
				report.Release()
				count := len(installer.events)
				report.Release()
				if len(installer.events) != count {
					t.Fatal("release is not idempotent")
				}
			} else if created != nil || !codes(diagnostics)["binding/CONFIG_EXTENSION_UNRESOLVED"] {
				t.Fatalf("partial assembly or lost primary error: %+v", diagnostics)
			}
			if mode == "verify" {
				for _, event := range installer.events {
					if bytes.HasPrefix([]byte(event), []byte("install:")) || bytes.HasPrefix([]byte(event), []byte("activate:")) {
						t.Fatalf("activation before complete preflight: %v", installer.events)
					}
				}
			} else if !contains(installer.events, "cleanup:middleware.pii-redaction.v1") {
				t.Fatalf("candidate cleanup missing: %v", installer.events)
			}
		})
	}
}

func TestCandidateMCPDoesNotGrantToolAuthority(t *testing.T) {
	hidden := &countTool{name: "calendar.delete"}
	tools := registry(&countTool{name: "catalog.lookup"})
	tools.Register(hidden)
	binder := candidateMCPBinder{
		Binder: staticBinder{deps: Dependencies{
			Model:        toolCallModel("calendar.delete"),
			Tools:        tools,
			Policy:       allowPolicy{},
			Capabilities: []string{"final-tool-reauthorization"},
		}},
		instance: MCPServerBinding{
			ID: "calendar.calendar-read.v1", Binding: "calendar.remote.v1",
			Capabilities: []string{"tools.list", "tools.call"}, Value: hidden,
		},
	}
	created, _, diagnostics := AssembleCandidateWithReport(candidateData(t, "valid/with-mcp-servers.json"), binder, false, 0)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	_, err := created.Run(context.Background(), agent.Session{ID: "mcp"}, "delete")
	if err == nil || hidden.calls != 0 {
		t.Fatalf("MCP declaration granted authority: calls=%d error=%v", hidden.calls, err)
	}
}
