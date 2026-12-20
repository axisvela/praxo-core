package spec

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestGovernanceCandidateFixtureSeams(t *testing.T) {
	data, err := os.ReadFile(filepath.Join(repoRoot(t), "spec", "testdata", "governance-candidate.json"))
	if err != nil {
		t.Fatal(err)
	}
	var fixture struct {
		Seams   map[string]string `json:"seams"`
		Vectors []struct {
			ID           string `json:"id"`
			RequiresSeam string `json:"requiresSeam"`
		} `json:"vectors"`
	}
	if err := json.Unmarshal(data, &fixture); err != nil {
		t.Fatal(err)
	}
	if len(fixture.Vectors) == 0 {
		t.Fatal("no governance candidate vectors")
	}
	seen := map[string]bool{}
	for _, vector := range fixture.Vectors {
		if vector.ID == "" {
			t.Fatal("empty vector id")
		}
		if seen[vector.ID] {
			t.Fatalf("duplicate vector %q", vector.ID)
		}
		seen[vector.ID] = true
		if vector.RequiresSeam == "" {
			continue
		}
		reason, ok := fixture.Seams[vector.RequiresSeam]
		if !ok {
			t.Fatalf("%s requires undeclared seam %q", vector.ID, vector.RequiresSeam)
		}
		if reason == "" {
			t.Fatalf("seam %q has empty description", vector.RequiresSeam)
		}
	}
	for seam, reason := range fixture.Seams {
		if seam == "" || reason == "" {
			t.Fatalf("invalid seam %q", seam)
		}
	}
}
