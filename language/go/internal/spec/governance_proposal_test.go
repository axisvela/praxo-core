package spec

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestGovernanceProposalGoVectors(t *testing.T) {
	for _, vector := range governanceFixture(t, "spec/proposals/governance/v1.json") {
		switch vector.Scope {
		case "common":
			t.Run(vector.ID, func(t *testing.T) { runGovernanceCandidate(t, vector) })
		case "seam":
			if vector.RequiresSeam != "on-tool-call" {
				t.Fatalf("%s requires unsupported Go seam %q", vector.ID, vector.RequiresSeam)
			}
			t.Run(vector.ID, func(t *testing.T) { runGovernanceCandidate(t, vector) })
		default:
			t.Fatalf("%s has invalid scope %q", vector.ID, vector.Scope)
		}
	}
}

func TestGovernanceProposalNegativeCases(t *testing.T) {
	data, err := os.ReadFile(filepath.Join(repoRoot(t), "spec", "proposals", "governance", "v1.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		BaseSpecVersion   string `json:"baseSpecVersion"`
		TargetSpecVersion string `json:"targetSpecVersion"`
		Status            string `json:"status"`
		Seams             map[string]struct {
			Applicability []string `json:"applicability"`
			Reason        string   `json:"reason"`
		} `json:"seams"`
		NegativeCases []struct {
			ID        string   `json:"id"`
			Scope     string   `json:"scope"`
			Status    string   `json:"status"`
			Blocker   string   `json:"blocker"`
			DependsOn string   `json:"dependsOn"`
			Evidence  []string `json:"evidence"`
			Expect    string   `json:"expect"`
		} `json:"negativeCases"`
	}
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	if fixture.Status != "proposed" || fixture.BaseSpecVersion != "0.3.0" || fixture.TargetSpecVersion != "0.4.0" {
		t.Fatalf("proposal metadata = %+v", fixture)
	}
	seam, ok := fixture.Seams["on-tool-call"]
	if !ok || len(seam.Applicability) != 1 || seam.Applicability[0] != "go" || seam.Reason == "" {
		t.Fatalf("on-tool-call seam = %+v", seam)
	}
	if len(fixture.NegativeCases) != 4 {
		t.Fatalf("negative cases = %d, want 4", len(fixture.NegativeCases))
	}
	root := repoRoot(t)
	for _, item := range fixture.NegativeCases {
		if item.ID == "" || item.Scope == "" || item.Expect == "" {
			t.Fatalf("incomplete negative case %+v", item)
		}
		switch item.Status {
		case "reference-implemented":
			if len(item.Evidence) == 0 {
				t.Fatalf("%s has no evidence", item.ID)
			}
			for _, path := range item.Evidence {
				if _, err := os.Stat(filepath.Join(root, filepath.FromSlash(path))); err != nil {
					t.Fatalf("%s evidence missing: %v", item.ID, err)
				}
			}
		case "specified":
			if item.Blocker != "native_and_artifact_acceptance" || item.DependsOn != "DELEG-02" {
				t.Fatalf("%s specified metadata = %+v", item.ID, item)
			}
		default:
			t.Fatalf("%s has unknown status %q", item.ID, item.Status)
		}
	}
}
