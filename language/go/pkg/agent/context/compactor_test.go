package agentcontext

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/model"
)

type summaryModel struct {
	summary string
	err     error
	calls   int
	last    model.Request
}

func (m *summaryModel) Generate(_ context.Context, req model.Request) (model.Response, error) {
	m.calls++
	m.last = req
	if m.err != nil {
		return model.Response{}, m.err
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: m.summary}}, nil
}

func TestModelSummarizerCompactsOldContext(t *testing.T) {
	msgs := []model.Message{
		{Role: model.RoleSystem, Content: "system"},
		{Role: model.RoleUser, Content: strings.Repeat("u", 800)},
		{Role: model.RoleAssistant, Content: strings.Repeat("a", 800)},
		{Role: model.RoleUser, Content: strings.Repeat("v", 800)},
		{Role: model.RoleAssistant, Content: strings.Repeat("b", 800)},
	}
	m := &summaryModel{summary: "earlier work: decided X"}
	out, err := (ModelSummarizer{Model: m, MaxSummaryTokens: 64}).Compact(context.Background(), msgs, ContextBudget{MaxTokens: 250, KeepRecent: 2})
	if err != nil {
		t.Fatal(err)
	}
	if m.calls != 1 {
		t.Fatalf("summary calls = %d, want 1", m.calls)
	}
	found := false
	for _, msg := range out {
		if msg.Role == model.RoleSystem && strings.HasPrefix(msg.Content, summaryMarkerPrefix) {
			found = true
		}
	}
	if !found {
		t.Fatalf("summary marker missing: %+v", out)
	}
	if EstimateTokens(out) > 250 {
		t.Fatalf("summary output over budget: %d", EstimateTokens(out))
	}
}

func TestModelSummarizerFallsBackOnError(t *testing.T) {
	msgs := []model.Message{{Role: model.RoleSystem, Content: "system"}}
	for i := 0; i < 8; i++ {
		msgs = append(msgs, model.Message{Role: model.RoleUser, Content: strings.Repeat("x", 400)})
	}
	out, err := (ModelSummarizer{Model: &summaryModel{err: errors.New("boom")}}).Compact(context.Background(), msgs, ContextBudget{MaxTokens: 250, KeepRecent: 2})
	if err != nil {
		t.Fatal(err)
	}
	if EstimateTokens(out) > 250 {
		t.Fatalf("fallback output over budget: %d", EstimateTokens(out))
	}
}

func TestModelSummarizerCarriesPriorSummary(t *testing.T) {
	msgs := []model.Message{
		{Role: model.RoleSystem, Content: "[context summary: ORIGINAL_FACT]"},
		{Role: model.RoleUser, Content: strings.Repeat("u", 800)},
		{Role: model.RoleAssistant, Content: strings.Repeat("a", 800)},
		{Role: model.RoleUser, Content: "latest"},
	}
	m := &summaryModel{summary: "new summary"}
	out, err := (ModelSummarizer{Model: m, MaxSummaryTokens: 64}).Compact(context.Background(), msgs, ContextBudget{MaxTokens: 250, KeepRecent: 1})
	if err != nil {
		t.Fatal(err)
	}
	if m.calls != 1 {
		t.Fatalf("summary calls = %d, want 1", m.calls)
	}
	foundInput := false
	for _, msg := range m.last.Messages {
		if strings.Contains(msg.Content, "ORIGINAL_FACT") {
			foundInput = true
		}
	}
	if !foundInput {
		t.Fatalf("prior summary not passed to summarizer: %+v", m.last.Messages)
	}
	foundOutput := false
	for _, msg := range out {
		if msg.Role == model.RoleSystem && strings.HasPrefix(msg.Content, summaryMarkerPrefix) && strings.Contains(msg.Content, "new summary") {
			foundOutput = true
		}
	}
	if !foundOutput {
		t.Fatalf("new summary missing: %+v", out)
	}
}
