package governance

import (
	"reflect"
	"testing"
)

func TestOmittedPolicyRejected(t *testing.T) {
	_, err := Resolve(Config{Scope: &ToolScope{Mode: ToolScopeNone}})
	if err == nil {
		t.Fatal("expected omitted policy to be rejected")
	}
}

func TestPolicyOptOutIsIndependentOfScope(t *testing.T) {
	if _, err := Resolve(Config{AllowNoPolicy: true}); err == nil {
		t.Fatal("policy opt-out must not disable the scope requirement")
	}
	effective, err := Resolve(Config{
		AllowNoPolicy: true,
		Scope:         &ToolScope{Mode: ToolScopeNone},
	})
	if err != nil {
		t.Fatal(err)
	}
	if effective.PolicyRequired() {
		t.Fatal("policy opt-out should permit absent policy")
	}
	if len(effective.AllowedTools()) != 0 {
		t.Fatalf("allowed tools = %v, want none", effective.AllowedTools())
	}
}

func TestAllRegisteredIsIndependentOfPolicy(t *testing.T) {
	if _, err := Resolve(Config{Scope: &ToolScope{Mode: ToolScopeAllRegistered}}); err == nil {
		t.Fatal("all-registered scope must not disable the policy requirement")
	}
	effective, err := Resolve(Config{
		PolicyPresent: true,
		Scope:         &ToolScope{Mode: ToolScopeAllRegistered},
		Registered:    []string{"a", "b"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if !effective.PolicyRequired() {
		t.Fatal("all-registered scope must not disable policy")
	}
	if !reflect.DeepEqual(effective.AllowedTools(), []string{"a", "b"}) {
		t.Fatalf("allowed tools = %v", effective.AllowedTools())
	}
	if effective.ScopeMode() != ToolScopeAllRegistered {
		t.Fatalf("scope mode = %v", effective.ScopeMode())
	}
}

func TestExplicitEmptyScopeAllowsZeroTools(t *testing.T) {
	effective, err := Resolve(Config{
		PolicyPresent: true,
		Scope:         &ToolScope{Mode: ToolScopeNone},
		Registered:    []string{"a"},
	})
	if err != nil {
		t.Fatal(err)
	}
	if effective.AllowedTools() == nil || len(effective.AllowedTools()) != 0 {
		t.Fatalf("allowed tools = %#v, want explicit empty", effective.AllowedTools())
	}
}

func TestNamedScopeSnapshotsAndDeduplicates(t *testing.T) {
	scope := &ToolScope{Mode: ToolScopeNamed, Names: []string{"a", "b", "a"}}
	effective, err := Resolve(Config{PolicyPresent: true, Scope: scope})
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(effective.AllowedTools(), []string{"a", "b"}) {
		t.Fatalf("allowed tools = %v", effective.AllowedTools())
	}
	scope.Names[0] = "mutated"
	if effective.AllowedTools()[0] != "a" {
		t.Fatal("named scope was not snapshotted")
	}
}

func TestAllRegisteredSnapshotIsFrozen(t *testing.T) {
	registered := []string{"a", "b"}
	effective, err := Resolve(Config{
		PolicyPresent: true,
		Scope:         &ToolScope{Mode: ToolScopeAllRegistered},
		Registered:    registered,
	})
	if err != nil {
		t.Fatal(err)
	}
	registered[0] = "mutated"
	if !reflect.DeepEqual(effective.AllowedTools(), []string{"a", "b"}) {
		t.Fatalf("allowed tools = %v", effective.AllowedTools())
	}
	returned := effective.AllowedTools()
	returned[0] = "mutated"
	if effective.AllowedTools()[0] != "a" {
		t.Fatal("returned slice changed effective scope")
	}
}

func TestNamedScopeRequiresName(t *testing.T) {
	if _, err := Resolve(Config{
		PolicyPresent: true,
		Scope:         &ToolScope{Mode: ToolScopeNamed},
	}); err == nil {
		t.Fatal("expected empty named scope to be rejected")
	}
}

func TestUnknownModeRejected(t *testing.T) {
	if _, err := Resolve(Config{
		PolicyPresent: true,
		Scope:         &ToolScope{Mode: ToolScopeMode(42)},
	}); err == nil {
		t.Fatal("expected unknown scope mode to be rejected")
	}
}

func TestPolicyOptOutOnlyChangesRequirement(t *testing.T) {
	effective, err := Resolve(Config{PolicyPresent: true, AllowNoPolicy: true, Scope: &ToolScope{Mode: ToolScopeNone}})
	if err != nil {
		t.Fatal(err)
	}
	if effective.PolicyRequired() {
		t.Fatal("absence should be permitted")
	}
	if effective.ScopeMode() != ToolScopeNone {
		t.Fatal("policy opt-out widened scope")
	}
}
