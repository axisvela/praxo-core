package agent

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
)

type stubModel struct {
	response model.Response
	err      error
	calls    int
}

func (s *stubModel) Generate(context.Context, model.Request) (model.Response, error) {
	s.calls++
	return s.response, s.err
}

type fakeSelector struct {
	names []string
	err   error
	query string
	tools []model.ToolSpec
}

func (f *fakeSelector) Select(_ context.Context, query string, tools []model.ToolSpec) ([]string, error) {
	f.query = query
	f.tools = tools
	return f.names, f.err
}

type recordingModel struct {
	last model.Request
}

func (r *recordingModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	r.last = req
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

func TestPIIRedactsBeforeToolSelection(t *testing.T) {
	redactor := NewPIIRedactor(DefaultPIIRules()...)
	selector := &fakeSelector{names: []string{}}
	main := &recordingModel{}
	ag, err := NewLegacy(Options{
		Model:        main,
		ToolSelector: selector,
		PIIRedactor:  &redactor,
	})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := ag.Run(context.Background(), Session{ID: "s"}, "contact a@b.com"); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(selector.query, "a@b.com") || !strings.Contains(selector.query, "[REDACTED:email]") {
		t.Fatalf("selector query = %q, want redacted email", selector.query)
	}
}

func TestPIIRedactsSummarizerInput(t *testing.T) {
	redactor := NewPIIRedactor(DefaultPIIRules()...)
	summaries := &recordingModel{}
	ag, err := NewLegacy(Options{
		Model:        &stubModel{response: model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}},
		PIIRedactor:  &redactor,
		Context:      &ContextBudget{MaxTokens: 250, KeepRecent: 1},
		Compactor:    ModelSummarizer{Model: summaries, MaxSummaryTokens: 64},
	})
	if err != nil {
		t.Fatal(err)
	}
	session := Session{ID: "s", Messages: []model.Message{
		{Role: model.RoleUser, Content: "email a@b.com " + strings.Repeat("x", 800)},
		{Role: model.RoleAssistant, Content: strings.Repeat("y", 800)},
	}}
	if _, err := ag.Run(context.Background(), session, "continue"); err != nil {
		t.Fatal(err)
	}
	if len(summaries.last.Messages) == 0 {
		t.Fatal("summarizer was not called")
	}
	for _, msg := range summaries.last.Messages {
		if strings.Contains(msg.Content, "a@b.com") {
			t.Fatalf("summarizer received raw email: %+v", summaries.last.Messages)
		}
	}
}

func TestNewWiresParityMiddleware(t *testing.T) {
	redactor := NewPIIRedactor(DefaultPIIRules()...)
	ag, err := NewLegacy(Options{
		Model:            &stubModel{},
		StructuredOutput: &StructuredOutput{Name: "answer", Schema: answerSchema()},
		ToolSelector:     &fakeSelector{names: []string{"echo"}},
		PIIRedactor:      &redactor,
		ModelCallLimit:   2,
		ToolCallLimit:    3,
		FallbackModel:    &stubModel{},
		ToolRetry:        &tool.RetryPolicy{Attempts: 2},
	})
	if err != nil {
		t.Fatal(err)
	}
	names := make(map[string]bool)
	for _, mw := range ag.Middleware {
		names[mw.Name] = true
	}
	for _, want := range []string{"structured-output", "tool-selection", "pii", "call-limit"} {
		if !names[want] {
			t.Fatalf("missing middleware %q in %+v", want, names)
		}
	}
	if len(ag.ModelMiddleware) != 1 || ag.ToolRetry == nil {
		t.Fatalf("model middleware=%d tool retry=%v", len(ag.ModelMiddleware), ag.ToolRetry)
	}
}

type retryOnceTool struct {
	attempts int
}

func (r *retryOnceTool) Name() string        { return "flaky" }
func (r *retryOnceTool) Description() string { return "fails once" }
func (r *retryOnceTool) Invoke(context.Context, map[string]any) (any, error) {
	r.attempts++
	if r.attempts == 1 {
		return nil, errors.New("transient")
	}
	return "ok", nil
}

type toolOnceModel struct {
	calls int
}

func (m *toolOnceModel) Generate(context.Context, model.Request) (model.Response, error) {
	m.calls++
	if m.calls == 1 {
		return model.Response{Message: model.Message{ToolCalls: []model.ToolCall{{ID: "c1", Name: "flaky"}}}}, nil
	}
	return model.Response{Message: model.Message{Content: "done"}}, nil
}

func TestNewRequiresPolicyAndToolScope(t *testing.T) {
	if _, err := NewLegacy(Options{Model: &stubModel{}, RequirePolicy: true}); err == nil {
		t.Fatal("expected missing policy error")
	}
	if _, err := NewLegacy(Options{Model: &stubModel{}, RequireToolScope: true}); err == nil {
		t.Fatal("expected empty tool scope error")
	}
	hook := policy.FuncHook(func(context.Context, policy.Action) (policy.Decision, error) {
		return policy.Decision{Allowed: true}, nil
	})
	if _, err := NewLegacy(Options{
		Model:            &stubModel{},
		Policy:           hook,
		AllowedTools:     []string{"echo"},
		RequirePolicy:    true,
		RequireToolScope: true,
	}); err != nil {
		t.Fatalf("explicit governance rejected: %v", err)
	}
}

func TestAgentToolRetry(t *testing.T) {
	registry := tool.NewRegistry()
	flaky := &retryOnceTool{}
	registry.Register(flaky)
	ag, err := NewLegacy(Options{
		Model:     &toolOnceModel{},
		Tools:     registry,
		ToolRetry: &tool.RetryPolicy{Attempts: 2},
	})
	if err != nil {
		t.Fatal(err)
	}
	result, err := ag.Run(context.Background(), Session{ID: "s"}, "go")
	if err != nil {
		t.Fatal(err)
	}
	if result.Output != "done" || flaky.attempts != 2 {
		t.Fatalf("output=%q attempts=%d", result.Output, flaky.attempts)
	}
}
