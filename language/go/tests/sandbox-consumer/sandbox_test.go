package consumer_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	kelivelasdk "github.com/axisvela/kelivela-open/sdk/go"
	"github.com/axisvela/praxo-core-go/adapters/kelivela"
	"github.com/axisvela/praxo-core-go/adapters/workspace/profile"
	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type fixtureModel struct{}

func (fixtureModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	if req.Messages[len(req.Messages)-1].Role == model.RoleTool {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "executed"}}, nil
	}
	return model.Response{Message: model.Message{
		Role: model.RoleAssistant,
		ToolCalls: []model.ToolCall{{
			ID: "execute-1", Name: "fs.execute",
			Arguments: map[string]any{"command": []any{"echo", "candidate"}},
		}},
	}}, nil
}

func TestSandboxAuthorization(t *testing.T) {
	for _, allow := range []bool{true, false} {
		name := "deny"
		if allow {
			name = "allow"
		}
		t.Run(name, func(t *testing.T) {
			var creates, effects, closes, checks atomic.Int32
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Header.Get("Authorization") != "Bearer fixture-token" {
					t.Error("missing fixture authentication")
					http.Error(w, "unauthorized", http.StatusUnauthorized)
					return
				}
				w.Header().Set("Content-Type", "application/json")
				var value any
				switch r.Method + " " + r.URL.Path {
				case "POST /sandbox/v1/sandboxes":
					creates.Add(1)
					value = kelivelasdk.Sandbox{ID: "fixture", State: "ready", Revision: 1}
				case "GET /sandbox/v1/sandboxes/fixture":
					state := "ready"
					if closes.Load() != 0 {
						state = "closed"
					}
					value = kelivelasdk.Sandbox{ID: "fixture", State: state, Revision: 2}
				case "POST /sandbox/v1/sandboxes/fixture/operations":
					var request kelivelasdk.SubmitOperationRequest
					if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
						t.Error(err)
					}
					if request.Kind != "command" || !reflect.DeepEqual(request.Argv, []string{"echo", "candidate"}) {
						t.Errorf("unexpected operation: %#v", request)
					}
					effects.Add(1)
					value = kelivelasdk.Operation{ID: "operation", SandboxID: "fixture", Kind: "command", State: "queued"}
				case "GET /sandbox/v1/operations/operation":
					exit := 0
					value = kelivelasdk.Operation{
						ID: "operation", SandboxID: "fixture", Kind: "command",
						State: "succeeded", ExitCode: &exit, Stdout: "candidate",
					}
				case "POST /sandbox/v1/sandboxes/fixture/close":
					closes.Add(1)
					value = kelivelasdk.Sandbox{ID: "fixture", State: "closed", Revision: 2}
				default:
					t.Errorf("unexpected request: %s %s", r.Method, r.URL)
					http.NotFound(w, r)
					return
				}
				if err := json.NewEncoder(w).Encode(value); err != nil {
					t.Error(err)
				}
			}))
			defer server.Close()
			client, err := kelivela.New(kelivela.Config{
				Endpoint: server.URL, Token: "fixture-token", TemplateID: "fixture", TemplateVersion: "1",
				TTL: time.Minute, Capabilities: []string{"commands.execute"},
				Requirements: kelivelasdk.Controls{Network: "deny", Isolation: "none"},
				Cleanup:      kelivela.CleanupDestroy, HTTP: server.Client(),
			})
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()
			session, err := client.Open(ctx, "candidate-"+name)
			if err != nil {
				t.Fatal(err)
			}
			defer func() {
				cleanupCtx, cleanupCancel := context.WithTimeout(context.Background(), 5*time.Second)
				defer cleanupCancel()
				if err := session.Close(cleanupCtx); err != nil {
					t.Error(err)
				}
				if creates.Load() != 1 || closes.Load() != 1 {
					t.Errorf("creates=%d cleanup=%d, want 1 each", creates.Load(), closes.Load())
				}
			}()
			p := profile.Profile{
				Kind: profile.KindSandbox, Files: session, Session: session,
				Trust: profile.TrustIsolated, Isolation: profile.IsolationProvider,
				Capabilities: profile.Capabilities{Execute: true},
			}
			tools, err := p.Tools()
			if err != nil {
				t.Fatal(err)
			}
			registry := tool.NewRegistry()
			for _, entry := range tools {
				registry.Register(entry)
			}
			ag, err := agent.New(agent.Options{
				Model: fixtureModel{}, Tools: registry, MaxSteps: 3, AllowedTools: []string{"fs.execute"},
				Policy: policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
					switch action.Kind {
					case "model.generate":
						return policy.Decision{Allowed: true}, nil
					case "tool.invoke":
						checks.Add(1)
						return policy.Decision{Allowed: allow && action.ToolName == "fs.execute", Reason: "fixture policy"}, nil
					default:
						return policy.Decision{Reason: "unsupported action"}, nil
					}
				}),
			})
			if err != nil {
				t.Fatal(err)
			}
			result, err := ag.Run(ctx, agent.Session{ID: "candidate-" + name}, "Execute the fixture command")
			if allow {
				if err != nil || result.Output != "executed" || effects.Load() != 1 {
					t.Fatalf("allow: output=%q effects=%d err=%v", result.Output, effects.Load(), err)
				}
			} else if err == nil || !strings.Contains(err.Error(), "tool.invoke denied") || effects.Load() != 0 {
				t.Fatalf("deny: effects=%d err=%v", effects.Load(), err)
			}
			if checks.Load() == 0 {
				t.Fatal("authorization was not consulted")
			}
		})
	}
}
