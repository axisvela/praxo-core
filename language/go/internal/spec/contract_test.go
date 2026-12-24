package spec

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func selectVectorDirectory(root, version string) (string, error) {
	return selectContractDirectory(root, version, "vectors")
}

func selectContractDirectory(root, version, kind string) (string, error) {
	spec := filepath.Join(root, vectorDir)
	data, err := os.ReadFile(filepath.Join(spec, "contract-versions.json"))
	if err != nil {
		return "", err
	}
	var catalog struct {
		Schema   int `json:"schema"`
		Versions map[string]struct {
			Status    string `json:"status"`
			Vectors   string `json:"vectors"`
			Wire      string `json:"wire"`
			Execution string `json:"execution"`
		} `json:"versions"`
	}
	if err := json.Unmarshal(data, &catalog); err != nil {
		return "", err
	}
	if catalog.Schema != 1 {
		return "", fmt.Errorf("unsupported contract catalog schema")
	}
	active, err := os.ReadFile(filepath.Join(spec, "SPEC_VERSION"))
	if err != nil {
		return "", err
	}
	count := 0
	for key, entry := range catalog.Versions {
		if entry.Status == "active" {
			count++
			if key != strings.TrimSpace(string(active)) {
				return "", fmt.Errorf("contract catalog does not match SPEC_VERSION")
			}
		}
	}
	if count != 1 {
		return "", fmt.Errorf("contract catalog requires one active version")
	}
	entry, ok := catalog.Versions[version]
	if !ok || (entry.Status != "active" && entry.Status != "supported") {
		return "", fmt.Errorf("reference contract %q is not active or supported", version)
	}
	var directory string
	switch kind {
	case "vectors":
		directory = entry.Vectors
	case "wire":
		directory = entry.Wire
	case "execution":
		directory = entry.Execution
		if directory == "" {
			directory = "execution"
		}
	default:
		return "", fmt.Errorf("unknown contract directory kind %q", kind)
	}
	if directory == "" || filepath.IsAbs(directory) {
		return "", fmt.Errorf("invalid contract vector directory")
	}
	dir, err := filepath.EvalSymlinks(filepath.Join(spec, directory))
	if err != nil {
		return "", err
	}
	base, err := filepath.EvalSymlinks(spec)
	if err != nil {
		return "", err
	}
	rel, err := filepath.Rel(base, dir)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) || filepath.IsAbs(rel) {
		return "", fmt.Errorf("contract vector directory escapes spec")
	}
	info, err := os.Stat(dir)
	if err != nil {
		return "", err
	}
	if !info.IsDir() {
		return "", fmt.Errorf("contract vector path is not a directory")
	}
	return dir, nil
}

func TestContractSelectionRetainsReferenceVersion(t *testing.T) {
	root := t.TempDir()
	oldDir := filepath.Join(root, vectorDir, "old-vectors")
	newDir := filepath.Join(root, vectorDir, "new-vectors")
	for _, dir := range []string{oldDir, newDir} {
		if err := os.MkdirAll(dir, 0700); err != nil {
			t.Fatal(err)
		}
	}
	oldDir, err := filepath.EvalSymlinks(oldDir)
	if err != nil {
		t.Fatal(err)
	}
	newDir, err = filepath.EvalSymlinks(newDir)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, vectorDir, "SPEC_VERSION"), []byte("9.9.0\n"), 0600); err != nil {
		t.Fatal(err)
	}
	writeContractCatalog(t, root, fmt.Sprintf(`{"schema":1,"versions":{
		"0.2.0":{"status":"supported","vectors":"old-vectors"},
		%q:{"status":"supported","vectors":"new-vectors"},
		"9.9.0":{"status":"active","vectors":"global-vectors"}}}`, referenceContractVersion))
	got, err := selectVectorDirectory(root, "0.2.0")
	if err != nil || got != oldDir {
		t.Fatalf("directory=%q error=%v, want %q", got, err, oldDir)
	}
	got, err = selectVectorDirectory(root, referenceContractVersion)
	if err != nil || got != newDir {
		t.Fatalf("directory=%q error=%v, want %q", got, err, newDir)
	}
	for _, file := range loadVectorFiles(t, repoRoot(t)) {
		data, err := json.Marshal(file)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(newDir, file.Group+".json"), data, 0600); err != nil {
			t.Fatal(err)
		}
	}
	files := loadVectorFiles(t, root)
	if problems := vectorInventoryProblems(files, referenceContractVersion); len(problems) != 0 {
		t.Fatal(problems)
	}
	for _, file := range files {
		for _, vector := range file.Vectors {
			if err := runVector(file.Group, vector); err != nil {
				t.Fatalf("%s: %v", vector.ID, err)
			}
		}
	}
}

func TestContractSelectionFailsClosed(t *testing.T) {
	activeForRef := fmt.Sprintf(`"schema":1,"versions":{%q:{"status":"active","vectors":"vectors"}`, referenceContractVersion)
	cases := map[string]struct {
		specFile      string
		selectVersion string
		catalog       string
	}{
		"missing":    {referenceContractVersion, referenceContractVersion, ""},
		"schema":     {referenceContractVersion, referenceContractVersion, `{"schema":2}`},
		"unknown":    {referenceContractVersion, "0.2.0", `{` + activeForRef + `}}`},
		"proposed":   {referenceContractVersion, "0.2.0", `{` + activeForRef + `,"0.2.0":{"status":"proposed"}}`},
		"mismatch":   {"9.9.0", referenceContractVersion, `{` + activeForRef + `}}`},
		"empty path": {referenceContractVersion, "0.2.0", `{` + activeForRef + `,"0.2.0":{"status":"supported"}}`},
		"escape":     {referenceContractVersion, "0.2.0", `{` + activeForRef + `,"0.2.0":{"status":"supported","vectors":".."}}`},
	}
	for name, tc := range cases {
		t.Run(name, func(t *testing.T) {
			root := t.TempDir()
			if err := os.Mkdir(filepath.Join(root, vectorDir), 0700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(root, vectorDir, "SPEC_VERSION"), []byte(tc.specFile), 0600); err != nil {
				t.Fatal(err)
			}
			if tc.catalog != "" {
				writeContractCatalog(t, root, tc.catalog)
			}
			if _, err := selectVectorDirectory(root, tc.selectVersion); err == nil {
				t.Fatal("expected contract selection failure")
			}
		})
	}
}

func writeContractCatalog(t *testing.T, root, content string) {
	t.Helper()
	if err := os.WriteFile(filepath.Join(root, vectorDir, "contract-versions.json"), []byte(content), 0600); err != nil {
		t.Fatal(err)
	}
}

func TestWireContractDoesNotFollowGlobalVersion(t *testing.T) {
	root := t.TempDir()
	oldDir := filepath.Join(root, vectorDir, "old-wire")
	newDir := filepath.Join(root, vectorDir, "new-wire")
	for _, dir := range []string{oldDir, newDir} {
		if err := os.MkdirAll(dir, 0700); err != nil {
			t.Fatal(err)
		}
	}
	oldDir, err := filepath.EvalSymlinks(oldDir)
	if err != nil {
		t.Fatal(err)
	}
	newDir, err = filepath.EvalSymlinks(newDir)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, vectorDir, "SPEC_VERSION"), []byte("9.9.0"), 0600); err != nil {
		t.Fatal(err)
	}
	writeContractCatalog(t, root, fmt.Sprintf(`{"schema":1,"versions":{
		"0.2.0":{"status":"supported","vectors":"vectors","wire":"old-wire"},
		%q:{"status":"supported","vectors":"new-vectors","wire":"new-wire"},
		"9.9.0":{"status":"active","vectors":"global-vectors","wire":"global-wire"}}}`, referenceContractVersion))
	got, err := selectContractDirectory(root, "0.2.0", "wire")
	if err != nil || got != oldDir {
		t.Fatalf("wire=%q error=%v, want %q", got, err, oldDir)
	}
	got, err = selectContractDirectory(root, referenceContractVersion, "wire")
	if err != nil || got != newDir {
		t.Fatalf("wire=%q error=%v, want %q", got, err, newDir)
	}
	for _, kind := range []string{"missing", "vectors"} {
		if _, err := selectContractDirectory(root, "0.2.0", kind); err == nil {
			t.Fatalf("missing or unknown directory accepted: %s", kind)
		}
	}
}

func TestExecutionContractDoesNotFollowGlobalVersion(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, vectorDir, "execution-0.3.0"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, vectorDir, "SPEC_VERSION"), []byte("0.4.0\n"), 0600); err != nil {
		t.Fatal(err)
	}
	writeContractCatalog(t, root, `{"schema":1,"versions":{
		"0.3.0":{"status":"supported","vectors":"vectors-0.3.0","execution":"execution-0.3.0"},
		"0.4.0":{"status":"active","vectors":"vectors","execution":"execution"}}}`)
	want, err := filepath.EvalSymlinks(filepath.Join(root, vectorDir, "execution-0.3.0"))
	if err != nil {
		t.Fatal(err)
	}
	got, err := selectContractDirectory(root, "0.3.0", "execution")
	if err != nil || got != want {
		t.Fatalf("execution=%q error=%v, want %q", got, err, want)
	}
	writeContractCatalog(t, root, `{"schema":1,"versions":{
		"0.3.0":{"status":"supported","vectors":"vectors-0.3.0"},
		"0.4.0":{"status":"active","vectors":"vectors"}}}`)
	if _, err := selectContractDirectory(root, "0.3.0", "execution"); err == nil {
		t.Fatal("default execution directory must fail closed when missing on disk")
	}
}
