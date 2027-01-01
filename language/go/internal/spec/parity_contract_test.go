package spec

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func splitParityContract(root, name, text string) (string, error) {
	matrix, err := os.ReadFile(filepath.Join(root, vectorDir, "languages.md"))
	if err != nil {
		return "", err
	}
	language, tag := "", ""
	for _, line := range strings.Split(string(matrix), "\n") {
		cells := strings.Split(line, "|")
		if len(cells) != 8 || strings.TrimSpace(cells[3]) != "released" {
			continue
		}
		candidate := strings.Trim(strings.TrimSpace(cells[4]), "`")
		slug, _, _ := strings.Cut(candidate, "/v")
		matches := slug == strings.TrimPrefix(name, "bridge-")
		if metaValue(text, "- Tier:") == "sample" {
			heading := strings.TrimSuffix(strings.TrimPrefix(strings.TrimSpace(strings.Split(text, "\n")[0]), "# "), " Parity")
			matches = heading == strings.TrimSpace(cells[1])
		}
		if matches {
			if tag != "" {
				return "", fmt.Errorf("ambiguous parity release %q", name)
			}
			language, tag = strings.TrimSpace(cells[1]), candidate
		}
	}
	data, err := os.ReadFile(filepath.Join(root, vectorDir, "implementation-bindings.json"))
	if err != nil {
		return "", err
	}
	var bindings struct {
		Schema int `json:"schema"`
		Groups []struct {
			Version  string            `json:"specVersion"`
			Releases map[string]string `json:"releases"`
		} `json:"releaseGroups"`
	}
	if err := json.Unmarshal(data, &bindings); err != nil {
		return "", err
	}
	if bindings.Schema != 1 {
		return "", fmt.Errorf("unsupported implementation binding schema")
	}
	version := ""
	for _, group := range bindings.Groups {
		if tag != "" && group.Releases[language] == tag {
			if version != "" {
				return "", fmt.Errorf("duplicate parity release binding")
			}
			version = group.Version
		}
	}
	if version == "" {
		return "", fmt.Errorf("unbound parity release %q", name)
	}
	if _, err := selectVectorDirectory(root, version); err != nil {
		return "", err
	}
	return version, nil
}

func TestParityContractDoesNotFollowGlobalVersion(t *testing.T) {
	root := t.TempDir()
	spec := filepath.Join(root, vectorDir)
	if err := os.MkdirAll(filepath.Join(spec, "vectors"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(spec, "new-vectors"), 0700); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"languages.md", "implementation-bindings.json"} {
		if err := os.WriteFile(filepath.Join(spec, name), readFile(t, filepath.Join(repoRoot(t), vectorDir, name)), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(spec, "SPEC_VERSION"), []byte("0.3.0"), 0600); err != nil {
		t.Fatal(err)
	}
	writeContractCatalog(t, root, `{"schema":1,"versions":{
		"0.2.0":{"status":"supported","vectors":"vectors"},
		"0.3.0":{"status":"active","vectors":"vectors"},
		"0.4.0":{"status":"supported","vectors":"vectors"},
		"0.5.0":{"status":"supported","vectors":"new-vectors"}}}`)
	text := string(readFile(t, filepath.Join(repoRoot(t), vectorDir, "parity", "rust.md")))
	version, err := splitParityContract(root, "rust", text)
	if err != nil || version != "0.5.0" {
		t.Fatalf("version=%q error=%v", version, err)
	}
	if _, err := splitParityContract(root, "unknown", text); err == nil {
		t.Fatal("unbound inventory accepted")
	}
	symbols := map[string]map[string]bool{}
	problems := validateSplitParity(strings.Replace(text, "- SPEC_VERSION: 0.5.0", "- SPEC_VERSION: 0.2.0", 1), version, symbols)
	if !strings.Contains(strings.Join(problems, "\n"), "SPEC_VERSION") {
		t.Fatal("parity version mismatch accepted")
	}
}
