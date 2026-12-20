package agent

import (
	"context"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

func TestGovernedRemovedPolicyRejectedBeforeCallbacks(t *testing.T) {
	tools, tracked := governedRegistry("echo")
	m := &namedCallModel{name: "echo"}
	ag, err := New(Options{
		Model: m, Policy: allowPolicy{}, Tools: tools,
		Scope: &ToolScope{Mode: ToolScopeAllRegistered},
	})
	if err != nil {
		t.Fatal(err)
	}
	callbacks := 0
	ag.Middleware = []Middleware{{BeforeRun: func(context.Context, *RunState) error {
		callbacks++
		return nil
	}}}
	ag.Hooks.OnRunStart = func(context.Context, string, Session) error {
		callbacks++
		return nil
	}
	ag.Hooks.OnRunError = func(context.Context, string, error) { callbacks++ }
	ag.OnStream = func(StreamPart) error { callbacks++; return nil }
	ag.Policy = nil
	_, err = ag.RunWithContext(context.Background(), Session{ID: "s"}, "go", RunContext{"user": "test"})
	if err == nil || !strings.Contains(err.Error(), "policy required") {
		t.Fatalf("error = %v", err)
	}
	if callbacks != 0 || m.calls != 0 || tracked["echo"].calls != 0 {
		t.Fatalf("callbacks=%d model=%d tools=%d", callbacks, m.calls, tracked["echo"].calls)
	}
}

func TestGovernedPolicySnapshotSurvivesCallbackMutation(t *testing.T) {
	for _, phase := range []string{"before-run", "run-start", "step", "model-result", "before-tool", "tool-call"} {
		t.Run(phase, func(t *testing.T) {
			tools, tracked := governedRegistry("echo")
			m := &namedCallModel{name: "echo"}
			checks := 0
			ag, err := New(Options{
				Model: m, Tools: tools, Scope: &ToolScope{Mode: ToolScopeAllRegistered},
				Policy: policy.FuncHook(func(_ context.Context, action policy.Action) (policy.Decision, error) {
					checks++
					allowed := action.Kind != "tool.invoke" || action.Arguments["value"] == "x"
					if phase == "before-run" || phase == "run-start" || phase == "step" {
						allowed = false
					}
					if phase == "model-result" {
						allowed = action.Kind != "tool.invoke"
					}
					return policy.Decision{Allowed: allowed, Reason: "snapshot denial"}, nil
				}),
			})
			if err != nil {
				t.Fatal(err)
			}
			mutate := func() { ag.Policy = nil }
			switch phase {
			case "before-run":
				ag.Middleware = []Middleware{{BeforeRun: func(context.Context, *RunState) error { mutate(); return nil }}}
			case "run-start":
				ag.Hooks.OnRunStart = func(context.Context, string, Session) error { mutate(); return nil }
			case "step":
				ag.Hooks.OnStep = func(context.Context, string, int, []model.Message) error { mutate(); return nil }
			case "model-result":
				ag.Hooks.OnModelResult = func(context.Context, string, model.Response) error { mutate(); return nil }
			case "before-tool":
				ag.Middleware = []Middleware{{BeforeTool: func(_ context.Context, call *ToolCall) error {
					mutate()
					call.Call.Arguments["value"] = "edited"
					return nil
				}}}
			case "tool-call":
				ag.Hooks.OnToolCall = func(_ context.Context, _ string, call model.ToolCall) error {
					mutate()
					call.Arguments["value"] = "edited"
					return nil
				}
			}
			_, err = ag.Run(context.Background(), Session{ID: "s"}, "go")
			if err == nil || !strings.Contains(err.Error(), "snapshot denial") || ag.Policy != nil {
				t.Fatalf("error=%v policy=%v", err, ag.Policy)
			}
			wantChecks, wantModels := 1, 0
			if phase == "model-result" {
				wantChecks, wantModels = 2, 1
			} else if phase == "before-tool" || phase == "tool-call" {
				wantChecks, wantModels = 3, 1
			}
			if checks != wantChecks || m.calls != wantModels || tracked["echo"].calls != 0 {
				t.Fatalf("checks=%d model=%d tools=%d", checks, m.calls, tracked["echo"].calls)
			}
		})
	}
}

func TestRunSnapshotOwnsMutableConfig(t *testing.T) {
	ag, err := NewLegacy(Options{
		Model: simpleModel{}, AllowedTools: []string{"echo"}, InterruptOn: map[string]bool{"echo": true},
		Context: &ContextBudget{MaxTokens: 100}, ToolRetry: &tool.RetryPolicy{Attempts: 2},
		ResponseFormat:   &model.ResponseFormat{Schema: answerSchema()},
		StructuredOutput: &StructuredOutput{Schema: answerSchema()},
		Middleware:       []Middleware{{Name: "original"}},
		ModelMiddleware:  []ModelMiddleware{nil},
	})
	if err != nil {
		t.Fatal(err)
	}
	run, err := ag.snapshot()
	if err != nil {
		t.Fatal(err)
	}
	ag.AllowedTools[0] = "late"
	ag.InterruptOn["echo"] = false
	ag.Context.MaxTokens = 1
	ag.ToolRetry.Attempts = 9
	ag.ResponseFormat.Schema["properties"].(map[string]any)["answer"] = nil
	ag.StructuredOutput.Schema["properties"].(map[string]any)["answer"] = nil
	ag.Middleware[0].Name = "changed"
	ag.ModelMiddleware[0] = func(next func(context.Context, model.Request) (model.Response, error)) func(context.Context, model.Request) (model.Response, error) {
		return next
	}
	ag.Hooks.OnRunStart = func(context.Context, string, Session) error { return nil }
	if run.AllowedTools[0] != "echo" || !run.InterruptOn["echo"] || run.Context.MaxTokens != 100 || run.ToolRetry.Attempts != 2 {
		t.Fatal("run shares mutable scope, approval, context, or retry configuration")
	}
	if run.ResponseFormat.Schema["properties"].(map[string]any)["answer"] == nil || run.StructuredOutput.Schema["properties"].(map[string]any)["answer"] == nil {
		t.Fatal("run shares nested schemas")
	}
	if run.Middleware[0].Name != "original" || run.ModelMiddleware[0] != nil || run.Hooks.OnRunStart != nil {
		t.Fatal("run shares callback configuration")
	}
}

func TestRunSnapshotStructuredMiddlewareUsesOwnedSchema(t *testing.T) {
	schema := func() map[string]any {
		return map[string]any{
			"type": "object",
			"properties": map[string]any{
				"answer": map[string]any{"type": "string"},
			},
			"required": []any{"answer"},
		}
	}
	ag, err := NewLegacy(Options{
		Model:            simpleModel{},
		StructuredOutput: &StructuredOutput{Schema: schema()},
	})
	if err != nil {
		t.Fatal(err)
	}
	run, err := ag.snapshot()
	if err != nil {
		t.Fatal(err)
	}
	ag.StructuredOutput.Schema["required"] = []any{"other"}
	var structured Middleware
	for _, mw := range run.Middleware {
		if mw.Name == "structured-output" {
			structured = mw
			break
		}
	}
	if structured.AfterRun == nil {
		t.Fatal("structured-output middleware missing")
	}
	result := &Result{Output: `{"answer":"ok"}`}
	if err := structured.AfterRun(context.Background(), result, nil); err != nil {
		t.Fatalf("run middleware used mutated schema: %v", err)
	}
}

func TestGovernedConfigChangesApplyBetweenRuns(t *testing.T) {
	ag, err := New(Options{Model: simpleModel{}, Policy: allowPolicy{}, Scope: &ToolScope{Mode: ToolScopeNone}})
	if err != nil {
		t.Fatal(err)
	}
	starts := 0
	ag.Hooks.OnRunStart = func(context.Context, string, Session) error {
		starts++
		ag.Model = nil
		ag.Policy = nil
		ag.Hooks.OnRunStart = nil
		return nil
	}
	if _, err := ag.Run(context.Background(), Session{ID: "s"}, "go"); err != nil {
		t.Fatal(err)
	}
	m := &namedCallModel{}
	ag.Model = m
	ag.Policy = policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
		return policy.Decision{Reason: "replacement denial"}, nil
	})
	if _, err := ag.Run(context.Background(), Session{ID: "s"}, "go"); err == nil || !strings.Contains(err.Error(), "replacement denial") {
		t.Fatalf("replacement policy error = %v", err)
	}
	if starts != 1 || m.calls != 0 {
		t.Fatalf("starts=%d replacement model=%d", starts, m.calls)
	}
}

func TestPolicyRemovalPreservesExplicitOptOutAndLegacy(t *testing.T) {
	for _, legacy := range []bool{false, true} {
		opts := Options{Model: simpleModel{}, Policy: allowPolicy{}}
		constructor := NewLegacy
		if !legacy {
			constructor = New
			opts.AllowNoPolicy = true
			opts.Scope = &ToolScope{Mode: ToolScopeNone}
		}
		ag, err := constructor(opts)
		if err != nil {
			t.Fatal(err)
		}
		ag.Policy = nil
		if _, err := ag.Run(context.Background(), Session{ID: "s"}, "go"); err != nil {
			t.Fatalf("legacy=%v: %v", legacy, err)
		}
	}
}
