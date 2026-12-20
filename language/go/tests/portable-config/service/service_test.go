package service

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type scriptModel struct {
	steps []model.Response
	next  int
}

func (m *scriptModel) Generate(_ context.Context, _ model.Request) (model.Response, error) {
	if m.next >= len(m.steps) {
		return model.Response{}, errors.New("script exhausted")
	}
	response := m.steps[m.next]
	m.next++
	return response, nil
}

type countTool struct {
	name  string
	calls *atomic.Int32
}

func (t countTool) Name() string        { return t.name }
func (t countTool) Description() string { return t.name }
func (t countTool) Invoke(context.Context, map[string]any) (any, error) {
	t.calls.Add(1)
	return map[string]any{"ok": true}, nil
}

type allowPolicy struct{}

func (allowPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: true}, nil
}

type denyPolicy struct{}

func (denyPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: false, Reason: "denied"}, nil
}

type testBinder struct {
	model  model.Model
	tool   tool.Tool
	policy policy.Hook
}

func (b testBinder) Model(string, string) (model.Model, error)      { return b.model, nil }
func (b testBinder) Tool(string, string) (tool.Tool, error)         { return b.tool, nil }
func (b testBinder) Policy(string) (policy.Hook, error)             { return b.policy, nil }
func (b testBinder) SupportsCapability(string) bool                 { return true }
func (b testBinder) SupportsExtension(string) bool                  { return false }
func (b testBinder) Extension(string, json.RawMessage) (any, error) { return nil, nil }

func fixturePath(name string) string {
	_, file, _, ok := runtime.Caller(0)
	if !ok {
		panic("runtime.Caller failed")
	}
	dir := filepath.Dir(file)
	for {
		candidate := filepath.Join(dir, "spec", "proposals", "portable-config")
		if info, err := os.Stat(candidate); err == nil && info.IsDir() {
			return filepath.Join(candidate, filepath.FromSlash(name))
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			panic("portable-config fixtures not found")
		}
		dir = parent
	}
}

func exampleConfig(t *testing.T) []byte {
	t.Helper()
	data, err := os.ReadFile(fixturePath("example.catalog-read.json"))
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func allowBinder(calls *atomic.Int32) testBinder {
	return testBinder{
		model: &scriptModel{steps: []model.Response{
			{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{{ID: "c1", Name: "catalog.lookup", Arguments: map[string]any{}}}}},
			{Message: model.Message{Role: model.RoleAssistant, Content: "done"}},
		}},
		tool:   countTool{name: "catalog.lookup", calls: calls},
		policy: allowPolicy{},
	}
}

type lifecycleBinder struct {
	testBinder
	cleanups atomic.Int32
}

func (b *lifecycleBinder) SupportsExtension(string) bool { return true }

func (b *lifecycleBinder) Extension(string, json.RawMessage) (any, error) {
	return struct{}{}, nil
}

func (b *lifecycleBinder) Plan(id string, _ json.RawMessage) (portableconfig.ExtensionPlan, error) {
	return portableconfig.ExtensionPlan{ID: id, Version: "1.0.0"}, nil
}

func (b *lifecycleBinder) Install(plan portableconfig.ExtensionPlan) (any, error) {
	return plan.ID, nil
}

func (b *lifecycleBinder) Activate(any) error { return nil }

func (b *lifecycleBinder) Cleanup(any) error {
	b.cleanups.Add(1)
	return nil
}

func extensionConfig(t *testing.T) []byte {
	t.Helper()
	data, err := os.ReadFile(fixturePath("valid/with-extensions.json"))
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestServiceReloadReleasesRetiredAssembly(t *testing.T) {
	var calls atomic.Int32
	binder := &lifecycleBinder{testBinder: allowBinder(&calls)}
	binder.model = &scriptModel{steps: []model.Response{
		{Message: model.Message{Role: model.RoleAssistant, Content: "done"}},
	}}
	data := extensionConfig(t)
	instance, err := New(data, binder, false, 0)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	body, _ := json.Marshal(runRequest{Prompt: "go"})
	response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status = %d", response.StatusCode)
	}
	if err := instance.Reload(data); err != nil {
		t.Fatal(err)
	}
	if binder.cleanups.Load() != 2 {
		t.Fatalf("cleanups = %d", binder.cleanups.Load())
	}
}

func TestServiceAllowsOneRun(t *testing.T) {
	var calls atomic.Int32
	instance, err := New(exampleConfig(t), allowBinder(&calls), false, 0)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	body, _ := json.Marshal(runRequest{Prompt: "go"})
	response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status = %d", response.StatusCode)
	}
	var result runResponse
	if err := json.NewDecoder(response.Body).Decode(&result); err != nil {
		t.Fatal(err)
	}
	if result.Output != "done" || result.Steps != 2 || calls.Load() != 1 {
		t.Fatalf("result = %+v calls = %d", result, calls.Load())
	}
}

func TestServiceDeniesWithoutToolEffects(t *testing.T) {
	var calls atomic.Int32
	binder := allowBinder(&calls)
	binder.policy = denyPolicy{}
	instance, err := New(exampleConfig(t), binder, false, 0)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	body, _ := json.Marshal(runRequest{Prompt: "go"})
	response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("status = %d", response.StatusCode)
	}
	if calls.Load() != 0 {
		t.Fatalf("tool calls = %d", calls.Load())
	}
}

func TestServiceRejectsNonPost(t *testing.T) {
	var calls atomic.Int32
	instance, err := New(exampleConfig(t), allowBinder(&calls), false, 0)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	response, err := http.Get(server.URL + "/run")
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusMethodNotAllowed {
		t.Fatalf("status = %d", response.StatusCode)
	}
}

func TestServiceRejectsInvalidConfig(t *testing.T) {
	var calls atomic.Int32
	if _, err := New([]byte(`{"apiVersion":"praxo.config/v1"}`), allowBinder(&calls), false, 0); err == nil {
		t.Fatal("expected invalid config")
	}
}

func TestServiceRejectsNonLoopback(t *testing.T) {
	var calls atomic.Int32
	instance, err := New(exampleConfig(t), allowBinder(&calls), false, 0)
	if err != nil {
		t.Fatal(err)
	}
	if err := instance.ListenAndServe("0.0.0.0:0"); !errors.Is(err, ErrNotLocal) {
		t.Fatalf("err = %v", err)
	}
}

type blockingModel struct{}

func (blockingModel) Generate(ctx context.Context, _ model.Request) (model.Response, error) {
	<-ctx.Done()
	return model.Response{}, ctx.Err()
}

func TestServiceBearerToken(t *testing.T) {
	var calls atomic.Int32
	instance, err := NewWithOptions(exampleConfig(t), allowBinder(&calls), false, 0,
		Options{BearerToken: "secret"})
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	body, _ := json.Marshal(runRequest{Prompt: "go"})
	response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthorized status = %d", response.StatusCode)
	}
	request, _ := http.NewRequest(http.MethodPost, server.URL+"/run", bytes.NewReader(body))
	request.Header.Set("Authorization", "Bearer secret")
	response, err = http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("authorized status = %d", response.StatusCode)
	}
}

func TestServiceSlowBodyReleasesAdmission(t *testing.T) {
	var calls atomic.Int32
	instance, err := NewWithOptions(exampleConfig(t), allowBinder(&calls), false, 0,
		Options{BodyReadTimeout: 100 * time.Millisecond, MaxConcurrent: 1})
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	connection, err := net.Dial("tcp", strings.TrimPrefix(server.URL, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	defer connection.Close()
	_, err = fmt.Fprintf(connection,
		"POST /run HTTP/1.1\r\nHost: test\r\nContent-Type: application/json\r\nContent-Length: 100\r\n\r\n{")
	if err != nil {
		t.Fatal(err)
	}
	connection.SetReadDeadline(time.Now().Add(3 * time.Second))
	status, err := bufio.NewReader(connection).ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(status, "408") {
		t.Fatalf("status line = %q", status)
	}

	body, _ := json.Marshal(runRequest{Prompt: "go"})
	response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("status after slow body = %d", response.StatusCode)
	}
}

func TestServiceReloadRejectsOversizedConfigFile(t *testing.T) {
	var calls atomic.Int32
	instance, err := New(exampleConfig(t), allowBinder(&calls), false, 0)
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "oversized.json")
	if err := os.WriteFile(path, bytes.Repeat([]byte(" "), maxConfigBytes+1), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := instance.ReloadFile(path); !errors.Is(err, errConfigFileTooLarge) {
		t.Fatalf("err = %v", err)
	}
}

func TestServiceRunTimeout(t *testing.T) {
	var calls atomic.Int32
	binder := allowBinder(&calls)
	binder.model = blockingModel{}
	instance, err := NewWithOptions(exampleConfig(t), binder, false, 0,
		Options{RunTimeout: time.Millisecond})
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	body, _ := json.Marshal(runRequest{Prompt: "go"})
	response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusGatewayTimeout {
		t.Fatalf("status = %d", response.StatusCode)
	}
}

func TestServiceReloadSwapsAgent(t *testing.T) {
	var calls atomic.Int32
	binder := allowBinder(&calls)
	instance, err := New(exampleConfig(t), binder, false, 0)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	run := func() string {
		body, _ := json.Marshal(runRequest{Prompt: "go"})
		response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		defer response.Body.Close()
		var result runResponse
		if err := json.NewDecoder(response.Body).Decode(&result); err != nil {
			t.Fatal(err)
		}
		return result.Output
	}
	if output := run(); output != "done" {
		t.Fatalf("initial output = %q", output)
	}
	stored := instance.binder.(testBinder)
	stored.model = &scriptModel{steps: []model.Response{{Message: model.Message{Role: model.RoleAssistant, Content: "reloaded"}}}}
	instance.binder = stored
	if err := instance.Reload(exampleConfig(t)); err != nil {
		t.Fatal(err)
	}
	if output := run(); output != "reloaded" {
		t.Fatalf("reloaded output = %q", output)
	}
}

func tenantService(t *testing.T, output string) *Service {
	t.Helper()
	var calls atomic.Int32
	binder := allowBinder(&calls)
	binder.model = &scriptModel{steps: []model.Response{{Message: model.Message{Role: model.RoleAssistant, Content: output}}}}
	instance, err := New(exampleConfig(t), binder, false, 0)
	if err != nil {
		t.Fatal(err)
	}
	return instance
}

func TestTenantRouterIsolatesRoutes(t *testing.T) {
	router := NewTenantRouter(map[string]*Service{
		"tenant-a": tenantService(t, "alpha"),
		"tenant-b": tenantService(t, "beta"),
	})
	server := httptest.NewServer(router.Handler())
	defer server.Close()
	request := func(tenant string) *http.Response {
		body, _ := json.Marshal(runRequest{Prompt: "go"})
		req, _ := http.NewRequest(http.MethodPost, server.URL+"/run", bytes.NewReader(body))
		if tenant != "" {
			req.Header.Set(tenantHeader, tenant)
		}
		response, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		return response
	}
	for tenant, want := range map[string]string{"tenant-a": "alpha", "tenant-b": "beta"} {
		response := request(tenant)
		var result runResponse
		if err := json.NewDecoder(response.Body).Decode(&result); err != nil {
			t.Fatal(err)
		}
		response.Body.Close()
		if result.Output != want {
			t.Fatalf("%s output = %q", tenant, result.Output)
		}
	}
	if response := request(""); response.StatusCode != http.StatusBadRequest {
		t.Fatalf("missing tenant status = %d", response.StatusCode)
		response.Body.Close()
	}
	if response := request("tenant-c"); response.StatusCode != http.StatusNotFound {
		t.Fatalf("unknown tenant status = %d", response.StatusCode)
		response.Body.Close()
	}
}

func TestServiceWatchFileReloads(t *testing.T) {
	data := exampleConfig(t)
	path := filepath.Join(t.TempDir(), "config.json")
	if err := os.WriteFile(path, data, 0o600); err != nil {
		t.Fatal(err)
	}
	var calls atomic.Int32
	binder := allowBinder(&calls)
	binder.model = &scriptModel{steps: []model.Response{{Message: model.Message{Role: model.RoleAssistant, Content: "one"}}}}
	instance, err := New(data, binder, false, 0)
	if err != nil {
		t.Fatal(err)
	}
	stored := instance.binder.(testBinder)
	stored.model = &scriptModel{steps: []model.Response{{Message: model.Message{Role: model.RoleAssistant, Content: "two"}}}}
	instance.binder = stored
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() { done <- instance.WatchFile(ctx, path, 5*time.Millisecond) }()
	time.Sleep(50 * time.Millisecond)
	if err := os.WriteFile(path, append(data, '\n'), 0o600); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(instance.Handler())
	defer server.Close()
	deadline := time.Now().Add(5 * time.Second)
	for {
		body, _ := json.Marshal(runRequest{Prompt: "go"})
		response, err := http.Post(server.URL+"/run", "application/json", bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		var result runResponse
		_ = json.NewDecoder(response.Body).Decode(&result)
		response.Body.Close()
		if result.Output == "two" {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("reload did not apply, last output = %q", result.Output)
		}
		time.Sleep(10 * time.Millisecond)
	}
	cancel()
	if err := <-done; err != nil && !errors.Is(err, context.Canceled) {
		t.Fatalf("watch error = %v", err)
	}
}
