package mcp

import (
	"bufio"
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

type sharedMCPContract struct {
	ServerInfo struct {
		Name    string `json:"name"`
		Version string `json:"version"`
	} `json:"serverInfo"`
	Tools []string `json:"tools"`
	Calls []struct {
		Tool      string         `json:"tool"`
		Arguments map[string]any `json:"arguments"`
		Result    any            `json:"result"`
	} `json:"calls"`
	ErrorTool string `json:"errorTool"`
}

func repoRoot(t *testing.T) string {
	t.Helper()
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		t.Fatal("runtime.Caller failed")
	}
	dir := filepath.Dir(file)
	for {
		if _, err := os.Stat(filepath.Join(dir, "spec", "proposals", "portable-config")); err == nil {
			return dir
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			t.Fatal("repository root not found")
		}
		dir = parent
	}
}

func TestSharedFakeServerContract(t *testing.T) {
	root := repoRoot(t)
	proposal := filepath.Join(root, "spec", "proposals", "portable-config")
	data, err := os.ReadFile(filepath.Join(proposal, "fixtures", "mcp-fake-server-contract.json"))
	if err != nil {
		t.Fatal(err)
	}
	var contract sharedMCPContract
	if err := json.Unmarshal(data, &contract); err != nil {
		t.Fatal(err)
	}
	python := os.Getenv("PRAXO_PYTHON")
	if python == "" {
		python = "python"
	}
	server := filepath.Join(proposal, "fixtures", "fake_mcp_server.py")
	cmd := exec.Command(python, "-u", server, "--mode", "contract")
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	gateway, err := NewStdioGateway(ctx, cmd, nil)
	if err != nil {
		t.Fatalf("NewStdioGateway: %v", err)
	}
	tools := gateway.ListTools()
	if len(tools) != len(contract.Tools) {
		t.Fatalf("tools = %+v, want %v", tools, contract.Tools)
	}
	names := map[string]bool{}
	for _, item := range tools {
		names[item.Name] = true
	}
	for _, name := range contract.Tools {
		if !names[name] {
			t.Fatalf("missing tool %q in %+v", name, tools)
		}
	}
	for _, call := range contract.Calls {
		got, err := gateway.Execute(ctx, call.Tool, call.Arguments, "")
		if err != nil {
			t.Fatalf("Execute %s: %v", call.Tool, err)
		}
		gotJSON, _ := json.Marshal(got)
		wantJSON, _ := json.Marshal(call.Result)
		if string(gotJSON) != string(wantJSON) {
			t.Fatalf("%s result = %s, want %s", call.Tool, gotJSON, wantJSON)
		}
	}
	callCtx, callCancel := context.WithTimeout(ctx, 5*time.Second)
	defer callCancel()
	if _, err := gateway.Execute(callCtx, contract.ErrorTool, map[string]any{}, ""); err == nil {
		t.Fatalf("expected %s to fail", contract.ErrorTool)
	}
	if err := gateway.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if cmd.ProcessState == nil {
		t.Fatal("shared fake server process was not cleaned up")
	}
}

func TestSharedFakeServerTimeoutAndCleanup(t *testing.T) {
	root := repoRoot(t)
	server := filepath.Join(root, "spec", "proposals", "portable-config", "fixtures", "fake_mcp_server.py")
	python := os.Getenv("PRAXO_PYTHON")
	if python == "" {
		python = "python"
	}
	cmd := exec.Command(python, "-u", server, "--mode", "slow")
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	gateway, err := NewStdioGateway(ctx, cmd, nil)
	if err != nil {
		t.Fatalf("NewStdioGateway: %v", err)
	}
	callCtx, callCancel := context.WithTimeout(ctx, 150*time.Millisecond)
	defer callCancel()
	if _, err := gateway.Execute(callCtx, "slow", map[string]any{}, ""); err == nil {
		t.Fatal("expected timeout or cancellation error")
	}
	if err := gateway.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	wait := make(chan error, 1)
	go func() { wait <- cmd.Wait() }()
	select {
	case <-wait:
	case <-time.After(5 * time.Second):
		t.Fatal("shared fake server did not exit after Close")
	}
	if cmd.ProcessState == nil {
		t.Fatal("shared fake server process was not cleaned up")
	}
}

func TestSharedFakeHTTPServerContract(t *testing.T) {
	root := repoRoot(t)
	proposal := filepath.Join(root, "spec", "proposals", "portable-config")
	data, err := os.ReadFile(filepath.Join(proposal, "fixtures", "mcp-fake-server-contract.json"))
	if err != nil {
		t.Fatal(err)
	}
	var contract sharedMCPContract
	if err := json.Unmarshal(data, &contract); err != nil {
		t.Fatal(err)
	}
	python := os.Getenv("PRAXO_PYTHON")
	if python == "" {
		python = "python"
	}
	server := filepath.Join(proposal, "fixtures", "fake_mcp_http_server.py")
	cmd := exec.Command(python, "-u", server, "--port", "0", "--exit-on-delete")
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	cmd.Stderr = nil
	if err := cmd.Start(); err != nil {
		t.Fatalf("start shared HTTP fake server: %v", err)
	}
	defer func() {
		if cmd.ProcessState == nil {
			_ = cmd.Process.Kill()
			_, _ = cmd.Process.Wait()
		}
	}()
	type urlLine struct {
		URL string `json:"url"`
	}
	lines := make(chan string, 1)
	go func() {
		reader := bufio.NewReader(stdout)
		line, _ := reader.ReadString('\n')
		lines <- line
	}()
	var line string
	select {
	case line = <-lines:
	case <-time.After(10 * time.Second):
		t.Fatal("shared HTTP fake server did not print URL")
	}
	var info urlLine
	if err := json.Unmarshal([]byte(line), &info); err != nil || info.URL == "" {
		t.Fatalf("invalid URL line %q: %v", line, err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	gateway, err := NewStreamableHTTPGateway(ctx, info.URL, nil, nil)
	if err != nil {
		t.Fatalf("NewStreamableHTTPGateway: %v", err)
	}
	tools := gateway.ListTools()
	if len(tools) != len(contract.Tools) {
		t.Fatalf("tools = %+v, want %v", tools, contract.Tools)
	}
	for _, call := range contract.Calls {
		got, err := gateway.Execute(ctx, call.Tool, call.Arguments, "")
		if err != nil {
			t.Fatalf("Execute %s: %v", call.Tool, err)
		}
		gotJSON, _ := json.Marshal(got)
		wantJSON, _ := json.Marshal(call.Result)
		if string(gotJSON) != string(wantJSON) {
			t.Fatalf("%s result = %s, want %s", call.Tool, gotJSON, wantJSON)
		}
	}
	if err := gateway.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	wait := make(chan error, 1)
	go func() { wait <- cmd.Wait() }()
	select {
	case err := <-wait:
		if err != nil {
			t.Fatalf("shared HTTP fake server exit: %v", err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("shared HTTP fake server did not exit after DELETE")
	}
}
