package spec

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSplitParityInProgressScope(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "spec", "parity"), 0o755); err != nil {
		t.Fatal(err)
	}
	matrix := "## Matrix\n\n" +
		"| Language | Tier | Status | Tag | Maturity | Notes |\n" +
		"| --- | --- | --- | --- | --- | --- |\n" +
		"| Rust | Core | in progress | none | complete | working tree |\n"
	if err := os.WriteFile(filepath.Join(root, "spec", "languages.md"), []byte(matrix), 0o644); err != nil {
		t.Fatal(err)
	}
	inventory := "# Rust Parity\n\n- Tier: core\n\n| Go symbol | Rust symbol | Status | Phase |\n| --- | --- | --- | --- |\n"
	if err := os.WriteFile(filepath.Join(root, "spec", "parity", "rust.md"), []byte(inventory), 0o644); err != nil {
		t.Fatal(err)
	}
	_, problems := discoverSplitParity(root)
	if len(problems) != 0 {
		t.Fatalf("unexpected problems: %v", problems)
	}
}
