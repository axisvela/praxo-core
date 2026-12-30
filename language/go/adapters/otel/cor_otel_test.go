package otel

import (
	"context"
	"encoding/hex"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracehttp"
	"go.opentelemetry.io/otel/propagation"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/trace"
	collectortrace "go.opentelemetry.io/proto/otlp/collector/trace/v1"
	tracev1 "go.opentelemetry.io/proto/otlp/trace/v1"
	"google.golang.org/protobuf/proto"
)

func TestCOR13LoopbackOTLPLifecyclePayload(t *testing.T) {
	received := make(chan []byte, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		received <- body
		w.Header().Set("content-type", "application/x-protobuf")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte{})
	}))
	defer server.Close()
	exporter, err := otlptrace.New(context.Background(), otlptracehttp.NewClient(
		otlptracehttp.WithEndpointURL(server.URL+"/v1/traces"),
		otlptracehttp.WithInsecure(),
	))
	if err != nil {
		t.Fatal(err)
	}
	provider := sdktrace.NewTracerProvider(sdktrace.WithBatcher(exporter))
	defer func() { _ = provider.Shutdown(context.Background()) }()
	remote := trace.NewSpanContext(trace.SpanContextConfig{
		TraceID: trace.TraceID{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
		SpanID:  trace.SpanID{1, 2, 3, 4, 5, 6, 7, 8}, Remote: true, TraceFlags: trace.FlagsSampled,
	})
	incoming := trace.ContextWithSpanContext(context.Background(), remote)
	observer, err := NewLifecycle(provider, LifecycleOptions{
		Links: func(_ context.Context, event agent.LifecycleEvent) []trace.Link {
			if event.Kind == agent.LifecycleRun {
				return []trace.Link{{SpanContext: remote}}
			}
			return nil
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	ag := newLifecycleTestAgent(t, observer, true)
	if _, err := ag.Run(incoming, agent.Session{ID: "session-1"}, "go"); err != nil {
		t.Fatal(err)
	}
	if err := provider.ForceFlush(context.Background()); err != nil {
		t.Fatal(err)
	}
	var payload []byte
	select {
	case payload = <-received:
	default:
		t.Fatal("loopback OTLP collector received no payload")
	}
	var request collectortrace.ExportTraceServiceRequest
	if err := proto.Unmarshal(payload, &request); err != nil {
		t.Fatalf("OTLP protobuf decode: %v", err)
	}
	spans := map[string]*tracev1.Span{}
	for _, resource := range request.ResourceSpans {
		for _, scope := range resource.ScopeSpans {
			for _, span := range scope.Spans {
				spans[span.Name] = span
			}
		}
	}
	for _, name := range []string{"agent.run", "policy.evaluate", "model.generate", "model.attempt", "tool.invoke", "tool.attempt"} {
		span := spans[name]
		if span == nil {
			t.Fatalf("missing OTLP span %q", name)
		}
		if len(span.TraceId) != 16 || len(span.SpanId) != 8 {
			t.Fatalf("span %q has invalid ids", name)
		}
		if span.EndTimeUnixNano < span.StartTimeUnixNano || span.StartTimeUnixNano == 0 {
			t.Fatalf("span %q has invalid timestamps", name)
		}
	}
	run := spans["agent.run"]
	if len(run.ParentSpanId) != 8 || len(run.Links) != 1 || len(run.Links[0].SpanId) != 8 {
		t.Fatalf("run parent/links invalid: parent=%x links=%+v", run.ParentSpanId, run.Links)
	}
	if hex.EncodeToString(run.ParentSpanId) != remote.SpanID().String() {
		t.Fatal("run OTLP parent does not match incoming trace context")
	}
	if string(spans["model.attempt"].ParentSpanId) != string(spans["model.generate"].SpanId) {
		t.Fatal("model attempt OTLP parent mismatch")
	}
	if string(spans["tool.attempt"].ParentSpanId) != string(spans["tool.invoke"].SpanId) {
		t.Fatal("tool attempt OTLP parent mismatch")
	}
	for _, span := range spans {
		for _, attr := range span.Attributes {
			switch attr.Key {
			case "praxo.run.id", "praxo.session.id", "praxo.action.id", "praxo.attempt.id":
				t.Fatalf("OTLP payload leaked %s", attr.Key)
			}
		}
	}
}

func TestCOR13W3CPropagatorCarrier(t *testing.T) {
	var carrier propagation.MapCarrier = map[string]string{}
	remote := trace.NewSpanContext(trace.SpanContextConfig{
		TraceID: trace.TraceID{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
		SpanID:  trace.SpanID{1, 2, 3, 4, 5, 6, 7, 8}, Remote: true, TraceFlags: trace.FlagsSampled,
	})
	ctx := trace.ContextWithSpanContext(context.Background(), remote)
	propagator := NewW3CPropagator()
	headers := propagator.Inject(ctx)
	for key, value := range headers {
		carrier.Set(key, value)
	}
	if carrier.Get("traceparent") == "" || carrier.Get("baggage") != "" {
		t.Fatalf("carrier = %#v", carrier)
	}
	extracted, err := propagator.Extract(context.Background(), map[string]string{
		"traceparent": carrier.Get("traceparent"), "baggage": "tenant=secret",
	})
	if err != nil {
		t.Fatal(err)
	}
	if got := trace.SpanContextFromContext(extracted); got.TraceID() != remote.TraceID() {
		t.Fatalf("extracted = %v", got)
	}
}
