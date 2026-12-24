package lifecycle_test

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/adapters/mcp"
	config "github.com/axisvela/praxo-core-go/v2/internal/portableconfig"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type fixtureProcess struct {
	cmd    *exec.Cmd
	exited chan struct{}
	err    error
}

func startHTTP(t *testing.T, python, server string) (string, *fixtureProcess) {
	t.Helper()
	cmd := exec.Command(python, "-u", server, "--port", "0", "--exit-on-delete")
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	process := &fixtureProcess{cmd: cmd, exited: make(chan struct{})}
	go func() { process.err = cmd.Wait(); close(process.exited) }()
	t.Cleanup(func() {
		select {
		case <-process.exited:
			return
		default:
			_ = cmd.Process.Kill()
		}
		select {
		case <-process.exited:
		case <-time.After(5 * time.Second):
			t.Error("HTTP fixture process did not exit")
		}
	})
	lines := make(chan string, 1)
	go func() { line, _ := bufio.NewReader(stdout).ReadString('\n'); lines <- line }()
	select {
	case line := <-lines:
		var info struct{ URL string }
		if err := json.Unmarshal([]byte(line), &info); err != nil || info.URL == "" {
			t.Fatalf("HTTP fixture address missing: %v", err)
		}
		return info.URL, process
	case <-time.After(10 * time.Second):
		t.Fatal("HTTP fixture startup timed out")
		return "", nil
	}
}

type host struct {
	mode, python, server, endpoint string
	process                        *fixtureProcess
	stdio                          *exec.Cmd
	gateway                        *mcp.Gateway
	allowed                        bool
	executions                     atomic.Int32
	closes                         atomic.Int32
}

type responseModel struct{}

func (responseModel) Generate(_ context.Context, request model.Request) (model.Response, error) {
	for _, message := range request.Messages {
		if message.Role == model.RoleTool {
			if !strings.Contains(message.Content, "hello") {
				return model.Response{}, errors.New("remote tool result missing")
			}
			return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "verified-hello"}}, nil
		}
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{
		{ID: "remote-call", Name: "echo", Arguments: map[string]any{"text": "hello"}},
	}}}, nil
}

type hostPolicy struct{ host *host }

func (p hostPolicy) Authorize(_ context.Context, action policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: action.Kind != "tool.invoke" || p.host.allowed}, nil
}

type remoteTool struct{ host *host }

func (remoteTool) Name() string        { return "echo" }
func (remoteTool) Description() string { return "fixture echo" }
func (t remoteTool) Invoke(ctx context.Context, args map[string]any) (any, error) {
	t.host.executions.Add(1)
	return t.host.gateway.Execute(ctx, "echo", args, "")
}

func (h *host) Model(string, string) (model.Model, error) { return responseModel{}, nil }
func (h *host) Tool(name, binding string) (tool.Tool, error) {
	if name != "echo" || binding != "tool.echo.v1" {
		return nil, errors.New("tool missing")
	}
	return remoteTool{host: h}, nil
}
func (h *host) Policy(string) (policy.Hook, error) { return hostPolicy{host: h}, nil }
func (*host) SupportsCapability(id string) bool    { return id == "final-tool-reauthorization" }
func (*host) SupportsExtension(string) bool        { return false }
func (*host) Extension(string, json.RawMessage) (any, error) {
	return nil, errors.New("extension missing")
}

type ownedGateway struct{ host *host }

func (r ownedGateway) Close(ctx context.Context) error {
	r.host.closes.Add(1)
	if err := r.host.gateway.Close(); err != nil {
		return err
	}
	if r.host.process != nil {
		select {
		case <-r.host.process.exited:
			return r.host.process.err
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	return nil
}

func (h *host) PlanMCPServer(id, binding string) (config.MCPServerPlan, error) {
	if id != "fixture.server.v1" || binding != "mcp.fixture.v1" {
		return config.MCPServerPlan{}, config.ErrMCPBindingAbsent
	}
	return config.MCPServerPlan{
		Binding: config.MCPServerBinding{ID: id, Binding: binding, Capabilities: []string{"tools.list", "tools.call"}},
		Open: func(ctx context.Context) (config.MCPTransport, error) {
			var err error
			if h.mode == "stdio" {
				h.stdio = exec.Command(h.python, "-u", h.server, "--mode", "contract")
				h.gateway, err = mcp.NewStdioGateway(ctx, h.stdio, nil)
			} else {
				h.gateway, err = mcp.NewStreamableHTTPGateway(ctx, h.endpoint, nil, nil)
			}
			if err != nil {
				return nil, err
			}
			return ownedGateway{host: h}, nil
		},
	}, nil
}

const definition = `{
	"apiVersion":"praxo.config/v1","contractVersion":"0.4.0",
	"agent":{
		"model":{"adapter":"fixture","model":"fixture"},
		"governance":{"policy":{"mode":"required","binding":"policy.fixture.v1"},"toolScope":{"mode":"named","names":["echo"]}},
		"tools":[{"name":"echo","binding":"tool.echo.v1"}],
		"requirements":["final-tool-reauthorization"]
	},
	"mcpServers":[{"id":"fixture.server.v1","transport":"host-bound","binding":"mcp.fixture.v1","capabilities":["tools.list","tools.call"]}]
}`

func TestCandidateLifecycleWithRealMCPTransports(t *testing.T) {
	_, file, _, _ := runtime.Caller(0)
	fixtures := filepath.Join(filepath.Dir(file), "../../../../../spec/proposals/portable-config/fixtures")
	python := os.Getenv("PRAXO_PYTHON")
	if python == "" {
		python = "python"
	}
	if _, err := exec.LookPath(python); err != nil {
		t.Fatal("Python is required for MCP lifecycle acceptance")
	}
	for _, mode := range []string{"stdio", "http"} {
		for _, allowed := range []bool{true, false} {
			name := mode + "/deny"
			if allowed {
				name = mode + "/allow"
			}
			t.Run(name, func(t *testing.T) {
				h := &host{mode: mode, python: python, allowed: allowed}
				if mode == "stdio" {
					h.server = filepath.Join(fixtures, "fake_mcp_server.py")
				} else {
					h.endpoint, h.process = startHTTP(t, python, filepath.Join(fixtures, "fake_mcp_http_server.py"))
				}
				ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
				defer cancel()
				created, report, diagnostics := config.AssembleCandidateContext(ctx, []byte(definition), h, false, 0)
				if len(diagnostics) != 0 || created == nil {
					t.Fatalf("candidate assembly: %+v", diagnostics)
				}
				t.Cleanup(report.Release)
				result, err := created.Run(ctx, agent.Session{ID: name}, "echo hello")
				if allowed {
					if err != nil || result.Output != "verified-hello" || h.executions.Load() != 1 {
						t.Fatalf("MCP allow: result=%+v executions=%d error=%v", result, h.executions.Load(), err)
					}
				} else if err == nil || h.executions.Load() != 0 {
					t.Fatalf("MCP denial reached transport: executions=%d error=%v", h.executions.Load(), err)
				}
				var wg sync.WaitGroup
				for i := 0; i < 8; i++ {
					wg.Add(1)
					go func() {
						defer wg.Done()
						if diagnostics := report.ReleaseContext(context.Background()); len(diagnostics) != 0 {
							t.Error(diagnostics)
						}
					}()
				}
				wg.Wait()
				if h.closes.Load() != 1 {
					t.Fatalf("transport close count=%d", h.closes.Load())
				}
				if h.stdio != nil && h.stdio.ProcessState == nil {
					t.Fatal("stdio fixture process was not reaped")
				}
				if h.process != nil {
					select {
					case <-h.process.exited:
						if h.process.err != nil {
							t.Fatalf("HTTP session cleanup: %v", h.process.err)
						}
					default:
						t.Fatal("HTTP DELETE did not stop fixture server")
					}
				}
			})
		}
	}
}

type failingExtensionHost struct {
	*host
	extensionCloses atomic.Int32
}

func (*failingExtensionHost) SupportsExtension(id string) bool { return id == "example.failure.v1" }
func (*failingExtensionHost) Plan(id string, _ json.RawMessage) (config.ExtensionPlan, error) {
	return config.ExtensionPlan{ID: id, Version: "1.0.0", Digest: "sha256:fixture"}, nil
}
func (*failingExtensionHost) Verify(config.ExtensionPlan) error         { return nil }
func (*failingExtensionHost) Install(config.ExtensionPlan) (any, error) { return "candidate", nil }
func (*failingExtensionHost) Activate(any) error                        { return errors.New("fixture activation failure") }
func (h *failingExtensionHost) CleanupContext(context.Context, any) error {
	h.extensionCloses.Add(1)
	return nil
}

func TestLaterExtensionFailureClosesRealMCPTransport(t *testing.T) {
	_, file, _, _ := runtime.Caller(0)
	fixtures := filepath.Join(filepath.Dir(file), "../../../../../spec/proposals/portable-config/fixtures")
	python := os.Getenv("PRAXO_PYTHON")
	if python == "" {
		python = "python"
	}
	var document map[string]any
	if err := json.Unmarshal([]byte(definition), &document); err != nil {
		t.Fatal(err)
	}
	document["extensions"] = []any{map[string]any{"id": "example.failure.v1"}}
	data, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"stdio", "http"} {
		t.Run(mode, func(t *testing.T) {
			h := &host{mode: mode, python: python, allowed: true}
			if mode == "stdio" {
				h.server = filepath.Join(fixtures, "fake_mcp_server.py")
			} else {
				h.endpoint, h.process = startHTTP(t, python, filepath.Join(fixtures, "fake_mcp_http_server.py"))
			}
			failing := &failingExtensionHost{host: h}
			ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
			defer cancel()
			created, report, diagnostics := config.AssembleCandidateContext(ctx, data, failing, false, 0)
			if report.Release != nil {
				t.Cleanup(report.Release)
			}
			if created != nil || len(diagnostics) != 1 || diagnostics[0].Code != "CONFIG_EXTENSION_UNRESOLVED" ||
				h.executions.Load() != 0 || h.closes.Load() != 1 || failing.extensionCloses.Load() != 1 {
				t.Fatalf("partial assembly or cleanup failure: diagnostics=%+v calls=%d closes=%d extensionCloses=%d",
					diagnostics, h.executions.Load(), h.closes.Load(), failing.extensionCloses.Load())
			}
			if h.stdio != nil && h.stdio.ProcessState == nil {
				t.Fatal("failed candidate left stdio process running")
			}
			if h.process != nil {
				select {
				case <-h.process.exited:
					if h.process.err != nil {
						t.Fatal(h.process.err)
					}
				default:
					t.Fatal("failed candidate did not DELETE the HTTP session")
				}
			}
		})
	}
}
