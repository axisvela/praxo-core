package portableconfig

import (
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

func TestBindingRegistryResolvesVersionedBindings(t *testing.T) {
	registry := NewBindingRegistry()
	entry := &countTool{name: "catalog.lookup"}
	if err := registry.RegisterTool(RegisteredTool{ID: "tool.catalog-lookup.v1", Name: "catalog.lookup", Tool: entry}); err != nil {
		t.Fatal(err)
	}
	if err := registry.RegisterPolicy(RegisteredPolicy{ID: "policy.catalog-read.v1", Hook: allowPolicy{}}); err != nil {
		t.Fatal(err)
	}
	if err := registry.AddCapability("final-tool-reauthorization"); err != nil {
		t.Fatal(err)
	}
	if err := registry.SetModelFactory(func(_, _ string) (model.Model, error) {
		return &scriptModel{}, nil
	}); err != nil {
		t.Fatal(err)
	}

	binder := registry.Binder()
	resolved, err := binder.Tool("catalog.lookup", "tool.catalog-lookup.v1")
	if err != nil || resolved.Name() != "catalog.lookup" {
		t.Fatalf("tool = %v, %v", resolved, err)
	}
	if _, err := binder.Tool("other", "tool.catalog-lookup.v1"); err == nil {
		t.Fatal("expected name mismatch rejection")
	}
	if _, err := binder.Tool("catalog.lookup", "tool.missing.v1"); err == nil {
		t.Fatal("expected unknown tool binding rejection")
	}
	if _, err := binder.Policy("policy.catalog-read.v1"); err != nil {
		t.Fatal(err)
	}
	if _, err := binder.Policy("policy.missing.v1"); err == nil {
		t.Fatal("expected unknown policy binding rejection")
	}
	if !binder.SupportsCapability("final-tool-reauthorization") || binder.SupportsCapability("unknown") {
		t.Fatal("capability set mismatch")
	}
	if _, err := binder.Model("reference", "model"); err != nil {
		t.Fatal(err)
	}
}

func TestBindingRegistryRejectsInvalidAndDuplicate(t *testing.T) {
	registry := NewBindingRegistry()
	if err := registry.RegisterTool(RegisteredTool{ID: "tool.catalog-lookup", Name: "catalog.lookup", Tool: &countTool{name: "catalog.lookup"}}); err == nil {
		t.Fatal("expected invalid id rejection")
	}
	if err := registry.RegisterTool(RegisteredTool{ID: "tool.catalog-lookup.v1", Tool: &countTool{name: "catalog.lookup"}}); err == nil {
		t.Fatal("expected missing name rejection")
	}
	valid := RegisteredTool{ID: "tool.catalog-lookup.v1", Name: "catalog.lookup", Tool: &countTool{name: "catalog.lookup"}}
	if err := registry.RegisterTool(valid); err != nil {
		t.Fatal(err)
	}
	if err := registry.RegisterTool(valid); err == nil {
		t.Fatal("expected duplicate rejection")
	}
	if err := registry.RegisterPolicy(RegisteredPolicy{ID: "policy.without-version", Hook: allowPolicy{}}); err == nil {
		t.Fatal("expected invalid policy id rejection")
	}
	if err := registry.AddCapability("Bad Capability"); err == nil {
		t.Fatal("expected invalid capability rejection")
	}
	if err := registry.SetModelFactory(nil); err == nil {
		t.Fatal("expected nil factory rejection")
	}
}
