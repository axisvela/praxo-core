package portableconfig

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type missingBinding struct {
	Binder
	kind string
}

type planInstaller struct {
	Binder
	events       []string
	failPlan     string
	failVerify   string
	failInstall  string
	failActivate string
	mismatch     string
	cleanupErr   error
}

func (p *planInstaller) Plan(id string, config json.RawMessage) (ExtensionPlan, error) {
	p.events = append(p.events, "plan:"+id)
	if id == p.failPlan {
		return ExtensionPlan{}, fmt.Errorf("plan unavailable")
	}
	if id == p.mismatch {
		return ExtensionPlan{ID: "wrong.id.v1"}, nil
	}
	return ExtensionPlan{ID: id, Version: "1.0.0", Digest: "sha256:test"}, nil
}

func (p *planInstaller) Verify(plan ExtensionPlan) error {
	p.events = append(p.events, "verify:"+plan.ID)
	if plan.ID == p.failVerify {
		return fmt.Errorf("digest mismatch")
	}
	return nil
}

func (p *planInstaller) Install(plan ExtensionPlan) (any, error) {
	p.events = append(p.events, "install:"+plan.ID)
	if plan.ID == p.failInstall {
		return nil, fmt.Errorf("install failed")
	}
	return plan.ID, nil
}

func (p *planInstaller) Activate(installed any) error {
	id := installed.(string)
	p.events = append(p.events, "activate:"+id)
	if id == p.failActivate {
		return fmt.Errorf("activate failed")
	}
	return nil
}

func (p *planInstaller) Cleanup(installed any) error {
	p.events = append(p.events, "cleanup:"+installed.(string))
	return p.cleanupErr
}

func TestExtensionFailureCleansUpActivatedValues(t *testing.T) {
	config, diagnostics := Validate(readProposal(t, "valid/with-extensions.json"), false)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	for _, mode := range []string{"install", "activate"} {
		t.Run(mode, func(t *testing.T) {
			base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
			installer := &planInstaller{Binder: base}
			if mode == "install" {
				installer.failInstall = "memory.vector.v1"
			} else {
				installer.failActivate = "memory.vector.v1"
			}
			_, _, diagnostics := AssembleConfigWithReport(config, installer, false, 0)
			if !codes(diagnostics)["binding/CONFIG_EXTENSION_UNRESOLVED"] {
				t.Fatalf("diagnostics = %+v", diagnostics)
			}
			want := "cleanup:middleware.pii-redaction.v1"
			if !contains(installer.events, want) {
				t.Fatalf("events = %v", installer.events)
			}
			if mode == "activate" && !contains(installer.events, "cleanup:memory.vector.v1") {
				t.Fatalf("failed activation not cleaned: %v", installer.events)
			}
		})
	}
}

func TestCleanupFailureDoesNotReplacePrimaryError(t *testing.T) {
	config, diagnostics := Validate(readProposal(t, "valid/with-extensions.json"), false)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
	installer := &planInstaller{
		Binder: base, failInstall: "memory.vector.v1", cleanupErr: fmt.Errorf("cleanup failed"),
	}
	_, _, diagnostics = AssembleConfigWithReport(config, installer, false, 0)
	if !codes(diagnostics)["binding/CONFIG_EXTENSION_UNRESOLVED"] {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
}

func contains(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}

func TestAssembleInstallsResolvedExtensions(t *testing.T) {
	base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
	installer := &planInstaller{Binder: base}
	_, report, diagnostics := AssembleWithReport(
		readProposal(t, "valid/with-extensions.json"), installer, false, 0)
	if len(diagnostics) != 0 {
		t.Fatalf("diagnostics = %+v", diagnostics)
	}
	if len(report.Extensions) != 2 || len(report.SkippedExtensions) != 0 {
		t.Fatalf("report = %+v", report)
	}
	want := []string{
		"plan:middleware.pii-redaction.v1", "verify:middleware.pii-redaction.v1",
		"plan:memory.vector.v1", "verify:memory.vector.v1",
		"install:middleware.pii-redaction.v1", "activate:middleware.pii-redaction.v1",
		"install:memory.vector.v1", "activate:memory.vector.v1",
	}
	if strings.Join(installer.events, ",") != strings.Join(want, ",") {
		t.Fatalf("events = %v", installer.events)
	}
}

func TestConvenienceAssemblyDoesNotDropExtensionCleanup(t *testing.T) {
	config, diagnostics := Validate(readProposal(t, "valid/with-extensions.json"), false)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	for _, test := range []struct {
		name string
		run  func(*planInstaller) (bool, []Diagnostic)
	}{
		{"with_binder", func(installer *planInstaller) (bool, []Diagnostic) {
			created, diagnostics := AssembleWithBinder(
				readProposal(t, "valid/with-extensions.json"), installer, false, 0)
			return created != nil, diagnostics
		}},
		{"config", func(installer *planInstaller) (bool, []Diagnostic) {
			created, diagnostics := AssembleConfig(config, installer, false, 0)
			return created != nil, diagnostics
		}},
	} {
		t.Run(test.name, func(t *testing.T) {
			base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
			installer := &planInstaller{Binder: base}
			created, diagnostics := test.run(installer)
			if created {
				t.Fatal("convenience assembly must not return an agent whose cleanup handle was discarded")
			}
			if !codes(diagnostics)["binding/CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED"] {
				t.Fatalf("diagnostics = %+v", diagnostics)
			}
			for _, want := range []string{"cleanup:memory.vector.v1", "cleanup:middleware.pii-redaction.v1"} {
				if !contains(installer.events, want) {
					t.Fatalf("events = %v, want %s", installer.events, want)
				}
			}
		})
	}
}

func TestLaterExtensionPlanFailureHasZeroEffects(t *testing.T) {
	config, diagnostics := Validate(readProposal(t, "valid/with-extensions.json"), false)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	required := true
	config.Extensions[1].Required = &required
	for _, mode := range []string{"plan", "verify", "mismatch"} {
		t.Run(mode, func(t *testing.T) {
			base := extensionRegistry(t, "middleware.pii-redaction.v1", "memory.vector.v1").Binder()
			installer := &planInstaller{Binder: base}
			want := "binding/CONFIG_EXTENSION_UNRESOLVED"
			switch mode {
			case "plan":
				installer.failPlan = "memory.vector.v1"
				want = "semantics/CONFIG_EXTENSION_UNSUPPORTED"
			case "verify":
				installer.failVerify = "memory.vector.v1"
			case "mismatch":
				installer.mismatch = "memory.vector.v1"
			}
			_, _, diagnostics := AssembleConfigWithReport(config, installer, false, 0)
			if !codes(diagnostics)[want] {
				t.Fatalf("diagnostics = %+v", diagnostics)
			}
			for _, event := range installer.events {
				if strings.HasPrefix(event, "install:") || strings.HasPrefix(event, "activate:") {
					t.Fatalf("effects before plan rejection: %v", installer.events)
				}
			}
		})
	}
}

func (b missingBinding) Model(adapter, name string) (model.Model, error) {
	if b.kind == "model" {
		return nil, fmt.Errorf("missing model")
	}
	return b.Binder.Model(adapter, name)
}

func (b missingBinding) Tool(name, binding string) (tool.Tool, error) {
	if b.kind == "tool" {
		return nil, fmt.Errorf("missing tool")
	}
	return b.Binder.Tool(name, binding)
}

func (b missingBinding) Policy(binding string) (policy.Hook, error) {
	if b.kind == "policy" {
		return nil, fmt.Errorf("missing policy")
	}
	return b.Binder.Policy(binding)
}

func TestMissingBindingsDoNotInstallExtensions(t *testing.T) {
	for _, kind := range []string{"model", "tool", "policy"} {
		t.Run(kind, func(t *testing.T) {
			config, diagnostics := Validate(readProposal(t, "example.catalog-read.json"), false)
			if len(diagnostics) != 0 {
				t.Fatal(diagnostics)
			}
			config.Extensions = []Extension{{ID: "middleware.pii-redaction.v1"}}
			config.Agent.Requirements = nil
			base := extensionRegistry(t, "middleware.pii-redaction.v1").Binder()
			installer := &planInstaller{Binder: missingBinding{Binder: base, kind: kind}}
			_, _, diagnostics = AssembleConfigWithReport(config, installer, false, 0)
			if !codes(diagnostics)["binding/CONFIG_BINDING_UNRESOLVED"] {
				t.Fatalf("diagnostics = %+v", diagnostics)
			}
			for _, event := range installer.events {
				if strings.HasPrefix(event, "install:") || strings.HasPrefix(event, "activate:") {
					t.Fatalf("effects before binding rejection: %v", installer.events)
				}
			}
		})
	}
}

func TestLaterRequiredExtensionHasZeroEffects(t *testing.T) {
	config, diagnostics := Validate(readProposal(t, "valid/with-extensions.json"), false)
	if len(diagnostics) != 0 {
		t.Fatal(diagnostics)
	}
	required := true
	config.Extensions[1].Required = &required
	items := extensionRegistry(t)
	effects := 0
	if err := items.RegisterExtension("middleware.pii-redaction.v1", func(json.RawMessage) (any, error) {
		effects++
		return nil, nil
	}); err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"resolver", "installer"} {
		t.Run(mode, func(t *testing.T) {
			var binder Binder = items.Binder()
			installer := &planInstaller{Binder: binder}
			if mode == "installer" {
				binder = installer
			}
			_, _, diagnostics := AssembleConfigWithReport(config, binder, false, 0)
			if !codes(diagnostics)["semantics/CONFIG_EXTENSION_UNSUPPORTED"] {
				t.Fatalf("diagnostics = %+v", diagnostics)
			}
			if effects != 0 {
				t.Fatalf("resolver effects = %d", effects)
			}
			for _, event := range installer.events {
				if strings.HasPrefix(event, "install:") || strings.HasPrefix(event, "activate:") {
					t.Fatalf("installer effects = %v", installer.events)
				}
			}
		})
	}
}
