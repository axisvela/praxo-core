package main

import (
	"context"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/event"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"
)

func TestWorkspacePolicy(t *testing.T) {
	tests := []struct {
		name    string
		action  policy.Action
		allowed bool
	}{
		{name: "model", action: policy.Action{Kind: "model.generate"}, allowed: true},
		{name: "workspace tool", action: policy.Action{Kind: "tool.invoke", ToolName: "fs.read"}, allowed: true},
		{name: "other tool", action: policy.Action{Kind: "tool.invoke", ToolName: "exec"}},
		{name: "other action", action: policy.Action{Kind: "memory.read"}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			decision, err := workspacePolicy(context.Background(), test.action)
			if err != nil {
				t.Fatal(err)
			}
			if decision.Allowed != test.allowed {
				t.Fatalf("decision = %#v", decision)
			}
		})
	}
}

func TestEventSinkExportsOpenTelemetryAttributes(t *testing.T) {
	exporter := tracetest.NewInMemoryExporter()
	provider := sdktrace.NewTracerProvider(sdktrace.WithSyncer(exporter))
	t.Cleanup(func() {
		if err := provider.Shutdown(context.Background()); err != nil {
			t.Errorf("shutdown provider: %v", err)
		}
	})

	sink := newEventSink(provider)
	err := sink.Emit(context.Background(), event.Event{
		Type:      "tool.call",
		SessionID: "session-123",
		RunID:     "run-456",
	})
	if err != nil {
		t.Fatal(err)
	}

	spans := exporter.GetSpans()
	if len(spans) != 1 {
		t.Fatalf("spans = %d, want 1", len(spans))
	}
	if spans[0].Name != "praxo.tool.call" {
		t.Fatalf("span name = %q, want %q", spans[0].Name, "praxo.tool.call")
	}

	attributes := make(map[string]string, len(spans[0].Attributes))
	for _, attribute := range spans[0].Attributes {
		attributes[string(attribute.Key)] = attribute.Value.AsString()
	}
	for key, want := range map[string]string{
		"praxo.event.type": "tool.call",
		"praxo.session.id": "session-123",
		"praxo.run.id":     "run-456",
	} {
		if got := attributes[key]; got != want {
			t.Errorf("%s = %q, want %q", key, got, want)
		}
	}
}

func TestEventSinkWithoutOpenTelemetryProvider(t *testing.T) {
	if err := newEventSink(nil).Emit(context.Background(), event.Event{Type: "run.started"}); err != nil {
		t.Fatal(err)
	}
}

func TestNewTracerProviderRejectsUnknownExporter(t *testing.T) {
	t.Setenv("PRAXO_OTEL_EXPORTER", "unknown")
	if _, err := newTracerProvider(context.Background()); err == nil {
		t.Fatal("expected an error for an unknown exporter")
	}
}
