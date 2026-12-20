package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sync/atomic"
	"testing"
)

func fixturePath(name string) string {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		panic("runtime.Caller failed")
	}
	dir := filepath.Dir(file)
	for {
		candidate := filepath.Join(dir, "spec", "proposals", "portable-config")
		if info, err := os.Stat(candidate); err == nil && info.IsDir() {
			if name == "" {
				return candidate
			}
			return filepath.Join(candidate, filepath.FromSlash(name))
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			panic("portable-config fixtures not found")
		}
		dir = parent
	}
}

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
	data, err := os.ReadFile(fixturePath("example.catalog-read.json"))
	if err != nil {
		t.Fatal(err)
	}
	return writeConfig(t, string(data))
}

func configMap(t *testing.T, name string) map[string]any {
	t.Helper()
	data, err := os.ReadFile(fixturePath(name))
	if err != nil {
		t.Fatal(err)
	}
	var config map[string]any
	if err := json.Unmarshal(data, &config); err != nil {
		t.Fatal(err)
	}
	return config
}

func writeMap(t *testing.T, config map[string]any) string {
	t.Helper()
	body, err := json.Marshal(config)
	if err != nil {
		t.Fatal(err)
	}
	return writeConfig(t, string(body))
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

func buildLauncherBinary(t *testing.T) string {
	t.Helper()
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
	return binary
}

func openAIServer(calls *atomic.Int32, authorization *atomic.Value) *httptest.Server {
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		authorization.Store(r.Header.Get("Authorization"))
		w.Header().Set("Content-Type", "application/json")
		if calls.Add(1) == 1 {
			_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"","tool_calls":[{"id":"c1","type":"function","function":{"name":"catalog.lookup","arguments":"{}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}}`))
			return
		}
		_, _ = w.Write([]byte(`{"choices":[{"message":{"role":"assistant","content":"done"},"finish_reason":"stop"}],"usage":{"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}}`))
	}))
}

func TestLauncherBinaryIsSelfContained(t *testing.T) {
	binary := buildLauncherBinary(t)
	dir := t.TempDir()
	data, err := os.ReadFile(fixturePath("example.catalog-read.json"))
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

	allowed := referenceConfig(t)
	allowedBody, err := json.Marshal(allowed)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "allowed.json"), allowedBody, 0o600); err != nil {
		t.Fatal(err)
	}
	if code := run("run", "--file", "allowed.json", "--json"); code != 0 {
		t.Fatalf("allowed run outside checkout = %d", code)
	}

	denied := referenceConfig(t)
	denied["agent"].(map[string]any)["governance"].(map[string]any)["policy"].(map[string]any)["binding"] = "policy.deny-tools.v1"
	deniedBody, err := json.Marshal(denied)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "denied.json"), deniedBody, 0o600); err != nil {
		t.Fatal(err)
	}
	if code := run("run", "--file", "denied.json", "--json"); code != 1 {
		t.Fatalf("denied run outside checkout = %d, want 1", code)
	}
}

func referenceConfig(t *testing.T) map[string]any {
	t.Helper()
	config := configMap(t, "example.catalog-read.json")
	config["agent"].(map[string]any)["model"].(map[string]any)["adapter"] = "reference"
	return config
}

func TestRunReferenceProducesNormalizedReport(t *testing.T) {
	code, out, _ := runCLI("run", "--file", writeMap(t, referenceConfig(t)), "--json")
	if code != 0 {
		t.Fatalf("code = %d output = %s", code, out)
	}
	var report runReport
	if err := json.Unmarshal([]byte(out), &report); err != nil {
		t.Fatal(err)
	}
	if report.Outcome != "ok" || report.Output != "done" || len(report.Invocations) != 1 {
		t.Fatalf("report = %+v", report)
	}
}

func TestRunPolicyDenialHasZeroEffects(t *testing.T) {
	config := referenceConfig(t)
	config["agent"].(map[string]any)["governance"].(map[string]any)["policy"].(map[string]any)["binding"] = "policy.deny-tools.v1"
	code, out, _ := runCLI("run", "--file", writeMap(t, config), "--json")
	if code != 1 {
		t.Fatalf("code = %d output = %s", code, out)
	}
	var report runReport
	if err := json.Unmarshal([]byte(out), &report); err != nil {
		t.Fatal(err)
	}
	if report.Outcome != "error" || len(report.Invocations) != 0 {
		t.Fatalf("report = %+v", report)
	}
}

func TestRunRejectsUnsupportedAdapter(t *testing.T) {
	config := referenceConfig(t)
	config["agent"].(map[string]any)["model"].(map[string]any)["adapter"] = "unsupported"
	if code, _, _ := runCLI("run", "--file", writeMap(t, config)); code != 1 {
		t.Fatalf("code = %d, want 1", code)
	}
}

func TestRunRejectsUnknownBindings(t *testing.T) {
	config := referenceConfig(t)
	config["agent"].(map[string]any)["tools"].([]any)[0].(map[string]any)["binding"] = "tool.unknown.v1"
	if code, _, _ := runCLI("run", "--file", writeMap(t, config)); code != 1 {
		t.Fatalf("unknown tool binding code = %d", code)
	}
	config = referenceConfig(t)
	config["agent"].(map[string]any)["governance"].(map[string]any)["policy"].(map[string]any)["binding"] = "policy.unknown.v1"
	if code, _, _ := runCLI("run", "--file", writeMap(t, config)); code != 1 {
		t.Fatalf("unknown policy binding code = %d", code)
	}
}

func TestRunNoPolicyRequiresOptIn(t *testing.T) {
	config := configMap(t, "semantics/no-policy.json")
	config["agent"].(map[string]any)["model"].(map[string]any)["adapter"] = "reference"
	path := writeMap(t, config)
	if code, _, _ := runCLI("run", "--file", path); code != 1 {
		t.Fatalf("no opt-in code = %d", code)
	}
	if code, _, _ := runCLI("run", "--file", path, "--allow-no-policy"); code != 0 {
		t.Fatalf("opt-in code = %d", code)
	}
}

func TestRunOpenAICompatible(t *testing.T) {
	var calls atomic.Int32
	var authorization atomic.Value
	server := openAIServer(&calls, &authorization)
	defer server.Close()

	t.Setenv("PRAXO_TEST_KEY", "test-key")
	config := configMap(t, "example.catalog-read.json")
	model := config["agent"].(map[string]any)["model"].(map[string]any)
	model["adapter"] = "openai-compatible"
	model["baseUrl"] = server.URL
	model["credentials"] = map[string]any{"apiKeyEnv": "PRAXO_TEST_KEY"}

	code, out, _ := runCLI("run", "--file", writeMap(t, config), "--json")
	if code != 0 {
		t.Fatalf("code = %d output = %s", code, out)
	}
	var report runReport
	if err := json.Unmarshal([]byte(out), &report); err != nil {
		t.Fatal(err)
	}
	if report.Outcome != "ok" || report.Output != "done" || len(report.Invocations) != 1 {
		t.Fatalf("report = %+v", report)
	}
	if authorization.Load() != "Bearer test-key" {
		t.Fatalf("authorization = %v", authorization.Load())
	}
}

func TestLauncherBinaryProviderConsumer(t *testing.T) {
	binary := buildLauncherBinary(t)
	var calls atomic.Int32
	var authorization atomic.Value
	server := openAIServer(&calls, &authorization)
	defer server.Close()

	config := configMap(t, "example.catalog-read.json")
	model := config["agent"].(map[string]any)["model"].(map[string]any)
	model["adapter"] = "openai-compatible"
	model["baseUrl"] = server.URL
	model["credentials"] = map[string]any{"apiKeyEnv": "PRAXO_TEST_KEY"}
	body, err := json.Marshal(config)
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "config.json"), body, 0o600); err != nil {
		t.Fatal(err)
	}
	command := exec.Command(binary, "run", "--file", "config.json", "--json")
	command.Dir = dir
	command.Env = append(os.Environ(), "PRAXO_TEST_KEY=test-key")
	output, err := command.Output()
	if err != nil {
		t.Fatalf("run packaged consumer: %v", err)
	}
	var report runReport
	if err := json.Unmarshal(output, &report); err != nil {
		t.Fatal(err)
	}
	if report.Outcome != "ok" || report.Output != "done" || len(report.Invocations) != 1 {
		t.Fatalf("report = %+v", report)
	}
	if authorization.Load() != "Bearer test-key" {
		t.Fatalf("authorization = %v", authorization.Load())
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
