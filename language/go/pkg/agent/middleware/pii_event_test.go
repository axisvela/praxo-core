package middleware

import (
	"context"
	"strings"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
)

func TestPIIRedactedSink(t *testing.T) {
	redactor := NewPIIRedactor(DefaultPIIRules()...)
	var got event.Event
	sink := PIIRedactedSink(event.FuncSink(func(_ context.Context, ev event.Event) error {
		got = ev
		return nil
	}), redactor)
	original := event.Event{
		Type:      "tool",
		SessionID: "s",
		RunID:     "r",
		Data: map[string]any{
			"email":  "a@b.com",
			"nested": map[string]any{"note": "ssn 123-45-6789"},
		},
	}
	if err := sink.Emit(context.Background(), original); err != nil {
		t.Fatal(err)
	}
	if got.Data["email"] != "[REDACTED:email]" {
		t.Fatalf("event email = %v", got.Data["email"])
	}
	nested := got.Data["nested"].(map[string]any)
	if nested["note"] != "ssn [REDACTED:ssn]" {
		t.Fatalf("nested = %v", nested)
	}
	if original.Data["email"] != "a@b.com" {
		t.Fatalf("original event was mutated: %+v", original.Data)
	}
	if got.Type != original.Type || got.SessionID != original.SessionID || got.RunID != original.RunID {
		t.Fatalf("event metadata changed: %+v", got)
	}
}

func TestPIIRedactedSinkRejectsBoundedEventData(t *testing.T) {
	redactor := NewPIIRedactor(DefaultPIIRules()...)
	cases := map[string]map[string]any{
		"depth": func() map[string]any {
			root := map[string]any{"value": "a@b.com"}
			for i := 0; i < piiRedactionMaxDepth+1; i++ {
				root = map[string]any{"nested": root}
			}
			return root
		}(),
		"nodes": func() map[string]any {
			items := make([]any, piiRedactionMaxNodes)
			for i := range items {
				items[i] = "x"
			}
			return map[string]any{"items": items}
		}(),
		"string": map[string]any{"value": strings.Repeat("x", piiRedactionMaxStringBytes+1)},
	}
	for name, data := range cases {
		t.Run(name, func(t *testing.T) {
			called := false
			sink := PIIRedactedSink(event.FuncSink(func(context.Context, event.Event) error {
				called = true
				return nil
			}), redactor)
			if err := sink.Emit(context.Background(), event.Event{Type: "tool", Data: data}); err == nil {
				t.Fatal("expected bounded redaction error")
			}
			if called {
				t.Fatal("wrapped sink was called after redaction bounds exceeded")
			}
		})
	}
}
