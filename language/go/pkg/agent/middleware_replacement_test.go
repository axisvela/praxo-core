package agent

import (
	"context"
	"errors"
	"fmt"
	"reflect"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
)

func TestModelMiddlewareRequestReplacement(t *testing.T) {
	for _, skip := range []bool{false, true} {
		t.Run(fmt.Sprint(skip), func(t *testing.T) {
			replacement := &model.Request{ToolChoice: "none"}
			m := &flakyModel{failures: 1, err: errors.New("transient")}
			ag := &Agent{validated: true, Model: m, Retry: RetryPolicy{Attempts: 2}}
			ag.Middleware = []Middleware{{BeforeModel: func(_ context.Context, call *ModelCall) error {
				call.Request = replacement
				call.Skip = skip
				call.Response = &model.Response{Message: model.Message{Content: "cached"}}
				return nil
			}}, {BeforeModel: func(_ context.Context, call *ModelCall) error {
				if call.Request != replacement {
					t.Fatal("next middleware did not see replacement")
				}
				return nil
			}, AfterModel: func(_ context.Context, call *ModelCall, _ *model.Response) error {
				if call.Request != replacement {
					t.Fatal("after middleware did not see replacement")
				}
				return nil
			}}}
			ag.Hooks.OnModelCall = func(_ context.Context, _ string, req model.Request) error {
				if req.ToolChoice != "none" {
					t.Fatalf("hook request = %+v", req)
				}
				return nil
			}
			attempts := 0
			ag.ModelMiddleware = []ModelMiddleware{func(next func(context.Context, model.Request) (model.Response, error)) func(context.Context, model.Request) (model.Response, error) {
				return func(ctx context.Context, req model.Request) (model.Response, error) {
					attempts++
					if req.ToolChoice != "none" {
						t.Fatalf("generation request = %+v", req)
					}
					return next(ctx, req)
				}
			}}
			if _, err := ag.Run(context.Background(), Session{}, "go"); err != nil {
				t.Fatal(err)
			}
			want := 2
			if skip {
				want = 0
			}
			if attempts != want {
				t.Fatalf("attempts = %d, want %d", attempts, want)
			}
		})
	}
}

func TestToolMiddlewareCallReplacement(t *testing.T) {
	for _, parallel := range []int{1, 2} {
		for _, outcome := range []string{"allow", "policy-deny", "policy-error", "allowlist-deny", "skip"} {
			t.Run(fmt.Sprintf("%d/%s", parallel, outcome), func(t *testing.T) {
				original, replacementTool := &recordingTool{}, &recordingTool{}
				replacement := &model.ToolCall{ID: "replacement-id", Name: "replacement", Arguments: map[string]any{"value": "edited"}}
				ag := interruptAgent(&interruptModel{}, original, nil)
				ag.MaxParallelTools = parallel
				ag.Tools.Register(renamedRecordingTool{recordingTool: replacementTool, name: "replacement"})
				ag.InterruptOn = map[string]bool{"replacement": true}
				ag.AllowedTools = []string{"echo", "replacement"}
				if outcome == "allowlist-deny" {
					ag.AllowedTools = []string{"echo"}
				}
				var observed []string
				check := func(phase string, call model.ToolCall) {
					t.Helper()
					if !reflect.DeepEqual(call, *replacement) {
						t.Fatalf("%s call = %+v", phase, call)
					}
					observed = append(observed, phase)
				}
				ag.Middleware = []Middleware{{BeforeTool: func(_ context.Context, call *ToolCall) error {
					call.Call = replacement
					call.Skip = outcome == "skip"
					call.Result = "cached"
					return nil
				}}, {BeforeTool: func(_ context.Context, call *ToolCall) error {
					check("before", *call.Call)
					return nil
				}, AfterTool: func(_ context.Context, call *ToolCall, _ *ToolResult) error {
					check("after", *call.Call)
					return nil
				}}}
				ag.OnInterruptDecision = func(_ context.Context, interrupt Interrupt) (InterruptDecision, error) {
					check("interrupt", interrupt.Call)
					return InterruptDecision{Action: InterruptApprove}, nil
				}
				ag.Hooks.OnToolCall = func(_ context.Context, _ string, call model.ToolCall) error {
					check("hook", call)
					return nil
				}
				ag.Hooks.OnToolResult = func(_ context.Context, _ string, call model.ToolCall, _ any, _ error) error {
					check("result", call)
					return nil
				}
				ag.OnStream = func(part StreamPart) error {
					if part.Kind == StreamTasks && part.Data.(map[string]any)["name"] != replacement.Name {
						t.Fatalf("task data = %v", part.Data)
					}
					return nil
				}
				toolMessages := 0
				ag.Hooks.OnModelCall = func(_ context.Context, _ string, req model.Request) error {
					for _, message := range req.Messages {
						if message.Role == model.RoleTool {
							toolMessages++
							if message.ToolID != replacement.ID {
								t.Fatalf("tool message = %+v", message)
							}
						}
					}
					return nil
				}
				ag.Events = event.FuncSink(func(_ context.Context, e event.Event) error {
					if e.Type == "tool.call" && e.Data["name"] != replacement.Name {
						t.Fatalf("event data = %v", e.Data)
					}
					return nil
				})
				policyErr := errors.New("policy unavailable")
				var names []string
				ag.Policy = policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
					if action.Kind == "tool.invoke" {
						names = append(names, action.ToolName)
						if action.ToolName == "replacement" {
							if action.Arguments["value"] != "edited" {
								t.Fatalf("policy arguments = %v", action.Arguments)
							}
							if outcome == "policy-error" {
								return policy.Decision{}, policyErr
							}
							return policy.Decision{Allowed: outcome != "policy-deny"}, nil
						}
					}
					return policy.Decision{Allowed: true}, nil
				})
				_, err := ag.Run(context.Background(), Session{}, "go")
				if original.args != nil {
					t.Fatal("original tool executed")
				}
				if outcome == "allow" || outcome == "skip" {
					if err != nil {
						t.Fatal(err)
					}
					want := []string{"before", "interrupt", "hook", "after", "result"}
					if outcome == "skip" {
						want = []string{"after", "result"}
					}
					if !reflect.DeepEqual(observed, want) {
						t.Fatalf("phases = %v, want %v", observed, want)
					}
					if toolMessages != 1 {
						t.Fatalf("tool messages = %d, want 1", toolMessages)
					}
				} else if err == nil {
					t.Fatal("replacement denial ignored")
				}
				if outcome == "policy-error" && !errors.Is(err, policyErr) {
					t.Fatalf("policy error lost: %v", err)
				}
				if (replacementTool.args != nil) != (outcome == "allow") {
					t.Fatalf("replacement args = %v, outcome = %s", replacementTool.args, outcome)
				}
				if outcome != "skip" && outcome != "allowlist-deny" && !reflect.DeepEqual(names, []string{"echo", "replacement"}) {
					t.Fatalf("authorized names = %v", names)
				}
			})
		}
	}
}

func TestMiddlewareNilReplacement(t *testing.T) {
	for _, boundary := range []string{"model", "tool"} {
		for _, skip := range []bool{false, true} {
			t.Run(fmt.Sprintf("%s/%t", boundary, skip), func(t *testing.T) {
				impl := &recordingTool{}
				ag := interruptAgent(&interruptModel{}, impl, nil)
				var cleanupErr error
				ag.Middleware = []Middleware{{
					BeforeModel: func(_ context.Context, call *ModelCall) error {
						if boundary == "model" {
							call.Request, call.Skip = nil, skip
							call.Response = &model.Response{}
						}
						return nil
					},
					BeforeTool: func(_ context.Context, call *ToolCall) error {
						call.Call, call.Skip = nil, skip
						return nil
					},
					AfterRun: func(_ context.Context, _ *Result, err error) error {
						cleanupErr = err
						return nil
					},
				}, {
					BeforeModel: func(_ context.Context, call *ModelCall) error {
						if call.Request == nil {
							t.Fatal("nil request reached next middleware")
						}
						return nil
					},
					BeforeTool: func(context.Context, *ToolCall) error {
						t.Fatal("nil call reached next middleware")
						return nil
					},
				}}
				_, err := ag.Run(context.Background(), Session{}, "go")
				if err == nil || !strings.Contains(err.Error(), "nil") || cleanupErr != err || impl.args != nil {
					t.Fatalf("err=%v cleanup=%v args=%v", err, cleanupErr, impl.args)
				}
			})
		}
	}
}
