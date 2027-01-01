package otel

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/model"
	"github.com/axisvela/praxo-core-go/v2/pkg/policy"
	"github.com/axisvela/praxo-core-go/v2/pkg/tool"
	"go.opentelemetry.io/otel/codes"
	sdkmetric "go.opentelemetry.io/otel/sdk/metric"
	"go.opentelemetry.io/otel/sdk/metric/metricdata"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"
	"go.opentelemetry.io/otel/trace"
)

type lifecycleTestModel struct {
	calls int
}

func (m *lifecycleTestModel) Generate(context.Context, model.Request) (model.Response, error) {
	time.Sleep(time.Millisecond)
	m.calls++
	if m.calls == 1 {
		return model.Response{Message: model.Message{Role: model.RoleAssistant, ToolCalls: []model.ToolCall{{
			ID: "call-1", Name: "echo", Arguments: map[string]any{"value": "x"},
		}}}}, nil
	}
	return model.Response{Message: model.Message{Role: model.RoleAssistant, Content: "done"}}, nil
}

type lifecycleTestTool struct{}

func (lifecycleTestTool) Name() string        { return "echo" }
func (lifecycleTestTool) Description() string { return "echo" }
func (lifecycleTestTool) Invoke(context.Context, map[string]any) (any, error) {
	time.Sleep(time.Millisecond)
	return "ok", nil
}

type lifecycleTestPolicy struct {
	allow bool
}

func (p lifecycleTestPolicy) Authorize(context.Context, policy.Action) (policy.Decision, error) {
	return policy.Decision{Allowed: p.allow, Reason: "test"}, nil
}

func newLifecycleTestAgent(t *testing.T, observer agent.LifecycleObserver, allow bool) *agent.Agent {
	t.Helper()
	registry := tool.NewRegistry()
	registry.Register(lifecycleTestTool{})
	ag, err := agent.NewLegacy(agent.Options{
		Model: &lifecycleTestModel{}, Policy: lifecycleTestPolicy{allow: allow},
		Tools: registry, Lifecycle: observer,
	})
	if err != nil {
		t.Fatal(err)
	}
	return ag
}

func TestNewLifecycleRequiresProviderAndMode(t *testing.T) {
	if _, err := NewLifecycle(nil, LifecycleOptions{}); !errors.Is(err, ErrLifecycleTracerRequired) {
		t.Fatalf("err = %v", err)
	}
	provider := sdktrace.NewTracerProvider()
	t.Cleanup(func() { _ = provider.Shutdown(context.Background()) })
	if _, err := NewLifecycle(provider, LifecycleOptions{Mode: "legacy"}); !errors.Is(err, ErrLifecycleMode) {
		t.Fatalf("err = %v", err)
	}
}

func TestLifecycleRecordsTopologyDurationsAndMetrics(t *testing.T) {
	recorder := tracetest.NewSpanRecorder()
	provider := sdktrace.NewTracerProvider(sdktrace.WithSpanProcessor(recorder))
	t.Cleanup(func() { _ = provider.Shutdown(context.Background()) })
	reader := sdkmetric.NewManualReader()
	meterProvider := sdkmetric.NewMeterProvider(sdkmetric.WithReader(reader))
	t.Cleanup(func() { _ = meterProvider.Shutdown(context.Background()) })
	observer, err := NewLifecycle(provider, LifecycleOptions{MeterProvider: meterProvider})
	if err != nil {
		t.Fatal(err)
	}
	ag := newLifecycleTestAgent(t, observer, true)
	ctx, parent := provider.Tracer("incoming").Start(context.Background(), "consumer")
	if _, err := ag.Run(ctx, agent.Session{ID: "session-1"}, "go"); err != nil {
		t.Fatal(err)
	}
	parent.End()

	ended := recorder.Ended()
	byName := map[string][]sdktrace.ReadOnlySpan{}
	for _, span := range ended {
		byName[span.Name()] = append(byName[span.Name()], span)
	}
	for _, name := range []string{
		"agent.run", "policy.evaluate", "model.generate", "model.attempt", "tool.invoke", "tool.attempt",
	} {
		if len(byName[name]) == 0 {
			t.Fatalf("missing span %q in %#v", name, byName)
		}
	}
	run := byName["agent.run"][0]
	if run.Parent().SpanID() != parent.SpanContext().SpanID() {
		t.Fatal("run span did not inherit incoming parent")
	}
	modelAction := byName["model.generate"][0]
	if modelAction.Parent().SpanID() != run.SpanContext().SpanID() {
		t.Fatal("model action is not a child of run")
	}
	if byName["model.attempt"][0].Parent().SpanID() != modelAction.SpanContext().SpanID() {
		t.Fatal("model attempt is not a child of model action")
	}
	toolAction := byName["tool.invoke"][0]
	if toolAction.Parent().SpanID() != run.SpanContext().SpanID() {
		t.Fatal("tool action is not a child of run")
	}
	if byName["tool.attempt"][0].Parent().SpanID() != toolAction.SpanContext().SpanID() {
		t.Fatal("tool attempt is not a child of tool action")
	}
	for _, span := range ended {
		if span.EndTime().Before(span.StartTime()) {
			t.Fatalf("span %q has negative duration", span.Name())
		}
		attrs := spanAttributes(span)
		for _, key := range []string{"praxo.session.id", "praxo.run.id", "praxo.root_run.id", "praxo.action.id", "praxo.attempt.id"} {
			if _, ok := attrs[key]; ok {
				t.Fatalf("default privacy leaked %s on %q", key, span.Name())
			}
		}
	}
	runAttrs := spanAttributes(run)
	if runAttrs["praxo.outcome"] != "completed" || run.Status().Code != codes.Ok {
		t.Fatalf("run attrs=%v status=%v", runAttrs, run.Status())
	}
	var data metricdata.ResourceMetrics
	if err := reader.Collect(context.Background(), &data); err != nil {
		t.Fatal(err)
	}
	names := map[string]bool{}
	for _, scope := range data.ScopeMetrics {
		for _, item := range scope.Metrics {
			names[item.Name] = true
		}
	}
	for _, name := range []string{"praxo.execution.runs", "praxo.execution.run.duration", "praxo.execution.attempts"} {
		if !names[name] {
			t.Fatalf("missing lifecycle metric %q in %#v", name, names)
		}
	}
	if names["praxo.execution.failures"] {
		t.Fatal("lifecycle mode recorded legacy failure metric")
	}
}

func TestLifecycleCorrelationOptInAndPolicyDenialStatus(t *testing.T) {
	recorder := tracetest.NewSpanRecorder()
	provider := sdktrace.NewTracerProvider(sdktrace.WithSpanProcessor(recorder))
	t.Cleanup(func() { _ = provider.Shutdown(context.Background()) })
	observer, err := NewLifecycle(provider, LifecycleOptions{IncludeCorrelationIDs: true})
	if err != nil {
		t.Fatal(err)
	}
	ag := newLifecycleTestAgent(t, observer, false)
	if _, err := ag.Run(context.Background(), agent.Session{ID: "session-1"}, "go"); !errors.Is(err, agent.ErrPolicyDenied) {
		t.Fatalf("err = %v", err)
	}
	var run sdktrace.ReadOnlySpan
	for _, span := range recorder.Ended() {
		if span.Name() == "agent.run" {
			run = span
		}
	}
	if run == nil {
		t.Fatal("missing run span")
	}
	attrs := spanAttributes(run)
	if attrs["praxo.outcome"] != "policy-denied" || attrs["praxo.run.id"] == "" || attrs["praxo.session.id"] != "session-1" {
		t.Fatalf("attrs = %#v", attrs)
	}
	if run.Status().Code != codes.Unset {
		t.Fatalf("policy-denied status = %v", run.Status())
	}
	policySpans := 0
	for _, span := range recorder.Ended() {
		if span.Name() != "policy.evaluate" {
			continue
		}
		policySpans++
		attrs := spanAttributes(span)
		if attrs["praxo.outcome"] != "policy-denied" || attrs["praxo.error.code"] != "AGENT_POLICY_DENIED" {
			t.Fatalf("policy attrs = %#v", attrs)
		}
	}
	if policySpans == 0 {
		t.Fatal("missing policy span")
	}
}

func TestLifecycleLinksAndPropagation(t *testing.T) {
	recorder := tracetest.NewSpanRecorder()
	provider := sdktrace.NewTracerProvider(sdktrace.WithSpanProcessor(recorder))
	t.Cleanup(func() { _ = provider.Shutdown(context.Background()) })
	propagator := NewW3CPropagator()
	remote := trace.NewSpanContext(trace.SpanContextConfig{
		TraceID: trace.TraceID{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16},
		SpanID:  trace.SpanID{1, 2, 3, 4, 5, 6, 7, 8}, Remote: true, TraceFlags: trace.FlagsSampled,
	})
	ctx := trace.ContextWithSpanContext(context.Background(), remote)
	headers := propagator.Inject(ctx)
	if headers["traceparent"] == "" || headers["baggage"] != "" {
		t.Fatalf("headers = %#v", headers)
	}
	extracted, err := propagator.Extract(context.Background(), headers)
	if err != nil {
		t.Fatal(err)
	}
	if got := trace.SpanContextFromContext(extracted); got.TraceID() != remote.TraceID() || got.SpanID() != remote.SpanID() {
		t.Fatalf("extracted = %v", got)
	}
	if _, err := propagator.Extract(context.Background(), map[string]string{
		"traceparent": "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01",
	}); !errors.Is(err, ErrInvalidTraceParent) {
		t.Fatalf("uppercase err = %v", err)
	}
	link := trace.Link{SpanContext: remote}
	observer, err := NewLifecycle(provider, LifecycleOptions{
		Links: func(context.Context, agent.LifecycleEvent) []trace.Link { return []trace.Link{link} },
	})
	if err != nil {
		t.Fatal(err)
	}
	observer.ObserveLifecycle(context.Background(), agent.LifecycleEvent{
		Kind: agent.LifecycleRun, Phase: agent.LifecycleStart, RunID: "run-link",
	})
	observer.ObserveLifecycle(context.Background(), agent.LifecycleEvent{
		Kind: agent.LifecycleRun, Phase: agent.LifecycleEnd, RunID: "run-link", Outcome: agent.LifecycleOutcomeCompleted,
	})
	ended := recorder.Ended()
	if len(ended) != 1 || len(ended[0].Links()) != 1 || ended[0].Links()[0].SpanContext.SpanID() != remote.SpanID() {
		t.Fatalf("links = %#v", ended)
	}
}
