package example

import (
	"context"
	"errors"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/axisvela/praxo-core/adapters/workspace/remote"
	"github.com/axisvela/praxo-core/v2/pkg/agent"
	"github.com/axisvela/praxo-core/v2/pkg/model"
	"github.com/axisvela/praxo-core/v2/pkg/policy"
	"github.com/axisvela/praxo-core/v2/pkg/tool"
	"github.com/axisvela/praxo-core/v2/pkg/vfs"
)

type testExecBackend struct{}

func (testExecBackend) Execute(_ context.Context, req remote.ExecRequest) (remote.ExecResult, error) {
	return remote.ExecResult{ExitCode: 0, Stdout: strings.Join(req.Argv, " ")}, nil
}

func (testExecBackend) Stop(context.Context, string, string) (bool, error) {
	return true, nil
}

type scriptedRemoteModel struct {
	step  int
	paths []string
}

func (m *scriptedRemoteModel) Generate(_ context.Context, _ model.Request) (model.Response, error) {
	m.step++
	switch m.step {
	case 1:
		return model.Response{Message: model.Message{
			Role: model.RoleAssistant,
			ToolCalls: []model.ToolCall{{
				ID: "write-1", Name: "fs.write",
				Arguments: map[string]any{"path": m.paths[0], "content": "hello"},
			}},
		}}, nil
	case 2:
		return model.Response{Message: model.Message{
			Role: model.RoleAssistant,
			ToolCalls: []model.ToolCall{{
				ID: "exec-1", Name: "fs.execute",
				Arguments: map[string]any{"command": []any{"echo", "ok"}},
			}},
		}}, nil
	default:
		return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
	}
}

func newRemoteAssembly(t *testing.T) (*remote.Assembly, *remote.Client, context.Context) {
	t.Helper()
	ctx := context.Background()
	service := remote.NewService(testExecBackend{})
	server := httptest.NewServer(remote.NewHandler(service, remote.NewBearerAuthenticator(
		map[string]remote.Principal{"token": "alice"},
	)))
	t.Cleanup(server.Close)
	base, err := url.Parse(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	client, err := remote.NewClient(remote.ClientConfig{BaseURL: base, Token: "token"})
	if err != nil {
		t.Fatal(err)
	}
	assembly, err := client.Assemble(ctx, remote.Config{
		Endpoint:       server.URL,
		SessionMode:    remote.SessionModeCreate,
		TTL:            time.Minute,
		Cleanup:        remote.CleanupDestroy,
		Files:          remote.FilesReadWrite,
		Execute:        true,
		Network:        remote.NetworkDeny,
		CommandTimeout: 10 * time.Second,
		MaxOutputBytes: 1 << 20,
	}, "assembly-1")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = assembly.Close(ctx, "assembly-close")
	})
	return assembly, client, ctx
}

func TestRemoteWorkspaceAgentRunAndCleanup(t *testing.T) {
	assembly, client, ctx := newRemoteAssembly(t)
	registry := tool.NewRegistry()
	for _, item := range assembly.Tools {
		registry.Register(item)
	}
	authorizer := policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		switch action.Kind {
		case "model.generate":
			return policy.Decision{Allowed: true}, nil
		case "tool.invoke":
			return policy.Decision{Allowed: action.ToolName == "fs.write" || action.ToolName == "fs.execute"}, nil
		default:
			return policy.Decision{Allowed: false}, nil
		}
	})
	instance, err := agent.New(agent.Options{
		Model:            &scriptedRemoteModel{paths: []string{"note.txt"}},
		Tools:            registry,
		Policy:           authorizer,
		RequirePolicy:    true,
		RequireToolScope: true,
		AllowedTools:     []string{"fs.write", "fs.execute"},
		MaxSteps:         5,
	})
	if err != nil {
		t.Fatal(err)
	}
	result, err := instance.Run(ctx, agent.Session{ID: "remote-run"}, "write and run")
	if err != nil {
		t.Fatal(err)
	}
	if result.Output != "done" {
		t.Fatalf("output = %q", result.Output)
	}
	data, err := assembly.Session.Read(ctx, "note.txt")
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "hello" {
		t.Fatalf("file = %q", data)
	}
	if err := assembly.Close(ctx, "assembly-close"); err != nil {
		t.Fatal(err)
	}
	metadata, err := client.GetSession(ctx, assembly.Session.ID())
	if err != nil {
		t.Fatal(err)
	}
	if metadata.State != remote.StateClosed {
		t.Fatalf("session state = %s, want closed", metadata.State)
	}
}

func TestRemoteWorkspaceAgentDeniedWriteHasNoEffect(t *testing.T) {
	assembly, _, ctx := newRemoteAssembly(t)
	registry := tool.NewRegistry()
	for _, item := range assembly.Tools {
		registry.Register(item)
	}
	authorizer := policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
		if action.Kind == "model.generate" {
			return policy.Decision{Allowed: true}, nil
		}
		return policy.Decision{Allowed: action.ToolName == "fs.read"}, nil
	})
	instance, err := agent.New(agent.Options{
		Model:            &scriptedRemoteModel{paths: []string{"blocked.txt"}},
		Tools:            registry,
		Policy:           authorizer,
		RequirePolicy:    true,
		RequireToolScope: true,
		AllowedTools:     []string{"fs.write", "fs.execute"},
		MaxSteps:         5,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := instance.Run(ctx, agent.Session{ID: "remote-denied"}, "write"); err == nil {
		t.Fatal("expected the denied write to fail the run")
	}
	if _, err := assembly.Session.Read(ctx, "blocked.txt"); !errors.Is(err, vfs.ErrNotFound) {
		t.Fatalf("read blocked file = %v, want ErrNotFound", err)
	}
}
