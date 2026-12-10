package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"testing"
)

func writeConfig(t *testing.T, body string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "config.json")
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func example(t *testing.T) string {
	t.Helper()
	data, err := os.ReadFile("../../../spec/proposals/portable-config/example.catalog-read.json")
	if err != nil {
		t.Fatal(err)
	}
	return writeConfig(t, string(data))
}

func runCLI(args ...string) (int, string, string) {
	var stdout, stderr bytes.Buffer
	code := run(args, &stdout, &stderr)
	return code, stdout.String(), stderr.String()
}

func TestValidateExample(t *testing.T) {
	code, out, _ := runCLI("validate", "--file", example(t), "--json")
	if code != 0 {
		t.Fatalf("code = %d output = %s", code, out)
	}
	var result struct {
		Valid bool `json:"valid"`
	}
	if err := json.Unmarshal([]byte(out), &result); err != nil || !result.Valid {
		t.Fatalf("result = %s err = %v", out, err)
	}
}

func TestValidateInvalidReturnsOne(t *testing.T) {
	path := writeConfig(t, `{"apiVersion":"praxo.config/v1"}`)
	code, _, _ := runCLI("validate", "--file", path)
	if code != 1 {
		t.Fatalf("code = %d, want 1", code)
	}
}

func TestValidateMissingFileReturnsTwo(t *testing.T) {
	code, _, _ := runCLI("validate", "--file", filepath.Join(t.TempDir(), "absent.json"))
	if code != 2 {
		t.Fatalf("code = %d, want 2", code)
	}
}

func TestCheckGoSupported(t *testing.T) {
	code, out, _ := runCLI("check", "--file", example(t), "--implementation", "go", "--json")
	if code != 0 {
		t.Fatalf("code = %d output = %s", code, out)
	}
	var report checkReport
	if err := json.Unmarshal([]byte(out), &report); err != nil || !report.Supported {
		t.Fatalf("report = %s err = %v", out, err)
	}
	if report.BindingResolution != "host-required" {
		t.Fatalf("binding resolution = %q", report.BindingResolution)
	}
}

func TestCheckUnknownImplementationRejected(t *testing.T) {
	code, _, _ := runCLI("check", "--file", example(t), "--implementation", "go; rm -rf /")
	if code != 1 {
		t.Fatalf("code = %d, want 1", code)
	}
}

func TestCheckUnsupportedContractRejected(t *testing.T) {
	data, err := os.ReadFile(example(t))
	if err != nil {
		t.Fatal(err)
	}
	var config map[string]any
	if err := json.Unmarshal(data, &config); err != nil {
		t.Fatal(err)
	}
	config["contractVersion"] = "0.2.0"
	body, err := json.Marshal(config)
	if err != nil {
		t.Fatal(err)
	}
	path := writeConfig(t, string(body))
	code, _, _ := runCLI("check", "--file", path, "--implementation", "go")
	if code != 1 {
		t.Fatalf("code = %d, want 1", code)
	}
}

func TestCheckUnknownCapabilityRejected(t *testing.T) {
	data, err := os.ReadFile(example(t))
	if err != nil {
		t.Fatal(err)
	}
	var config map[string]any
	if err := json.Unmarshal(data, &config); err != nil {
		t.Fatal(err)
	}
	agentConfig := config["agent"].(map[string]any)
	agentConfig["requirements"] = []string{"time-travel"}
	body, err := json.Marshal(config)
	if err != nil {
		t.Fatal(err)
	}
	path := writeConfig(t, string(body))
	code, _, _ := runCLI("check", "--file", path, "--implementation", "go")
	if code != 1 {
		t.Fatalf("code = %d, want 1", code)
	}
}

func TestLauncherBinaryIsSelfContained(t *testing.T) {
	goTool, err := exec.LookPath("go")
	if err != nil {
		t.Skip("go toolchain not on PATH")
	}
	binary := filepath.Join(t.TempDir(), "praxo-config-prototype")
	if runtime.GOOS == "windows" {
		binary += ".exe"
	}
	build := exec.Command(goTool, "build", "-o", binary, ".")
	build.Stderr = os.Stderr
	if err := build.Run(); err != nil {
		t.Fatalf("build launcher: %v", err)
	}
	dir := t.TempDir()
	data, err := os.ReadFile("../../../spec/proposals/portable-config/example.catalog-read.json")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "config.json"), data, 0o600); err != nil {
		t.Fatal(err)
	}
	run := func(args ...string) int {
		command := exec.Command(binary, args...)
		command.Dir = dir
		var stdout, stderr bytes.Buffer
		command.Stdout = &stdout
		command.Stderr = &stderr
		err := command.Run()
		if err == nil {
			return 0
		}
		exit, ok := err.(*exec.ExitError)
		if !ok {
			t.Fatalf("run launcher: %v", err)
		}
		return exit.ExitCode()
	}
	if code := run("validate", "--file", "config.json"); code != 0 {
		t.Fatalf("validate outside checkout = %d", code)
	}
	if code := run("check", "--file", "config.json", "--implementation", "go"); code != 0 {
		t.Fatalf("check outside checkout = %d", code)
	}
	if err := os.WriteFile(filepath.Join(dir, "bad.json"), []byte(`{"apiVersion":"praxo.config/v1"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if code := run("validate", "--file", "bad.json"); code != 1 {
		t.Fatalf("invalid config = %d, want 1", code)
	}
}

func TestValidateDoesNotEchoSecrets(t *testing.T) {
	path := writeConfig(t, `{
	  "apiVersion":"praxo.config/v1","contractVersion":"0.3.0",
	  "agent":{"model":{"adapter":"x","model":"m","credentials":{"apiKey":"sk-leak"}},
	  "governance":{"policy":{"mode":"required","binding":"p.x.v1"},"toolScope":{"mode":"none"}}}
	}`)
	code, out, _ := runCLI("validate", "--file", path, "--json")
	if code != 1 {
		t.Fatalf("code = %d", code)
	}
	if bytes.Contains([]byte(out), []byte("sk-leak")) {
		t.Fatal("diagnostics echoed a secret value")
	}
}
