package middleware

import (
	"context"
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
