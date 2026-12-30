package otel

import (
	"context"
	"errors"
	"sync"
	"time"

	"github.com/axisvela/praxo-core-go/v2/pkg/agent"
	"github.com/axisvela/praxo-core-go/v2/pkg/correlation"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/codes"
	"go.opentelemetry.io/otel/metric"
	"go.opentelemetry.io/otel/propagation"
	"go.opentelemetry.io/otel/trace"
)

var (
	ErrLifecycleTracerRequired = errors.New("otel: lifecycle tracer provider is required")
	ErrLifecycleMode           = errors.New("otel: lifecycle mode must be lifecycle-v1")
	ErrInvalidTraceParent      = errors.New("otel: invalid traceparent")
)

type LifecycleOptions struct {
	Mode                  string
	IncludeCorrelationIDs bool
	Links                 func(context.Context, agent.LifecycleEvent) []trace.Link
	MeterProvider         metric.MeterProvider
}

type lifecycleSpanKey struct {
	kind      agent.LifecycleKind
	runID     string
	actionID  string
	attemptID string
}

type activeLifecycleSpan struct {
	span      trace.Span
	startedAt time.Time
	event     agent.LifecycleEvent
}

type Lifecycle struct {
	tracer       trace.Tracer
	meter        metric.Meter
	options      LifecycleOptions
	mu           sync.Mutex
	active       map[lifecycleSpanKey]activeLifecycleSpan
	runs         metric.Int64Counter
	duration     metric.Float64Histogram
	attempts     metric.Int64Counter
	metricsReady bool
}

func NewLifecycle(provider trace.TracerProvider, options LifecycleOptions) (*Lifecycle, error) {
	if provider == nil {
		return nil, ErrLifecycleTracerRequired
	}
	mode := options.Mode
	if mode == "" {
		mode = correlation.LifecycleV1
	}
	if mode != correlation.LifecycleV1 {
		return nil, ErrLifecycleMode
	}
	options.Mode = mode
	lifecycle := &Lifecycle{
		tracer:  provider.Tracer("github.com/axisvela/praxo-core"),
		options: options,
		active:  map[lifecycleSpanKey]activeLifecycleSpan{},
	}
	if options.MeterProvider != nil {
		lifecycle.meter = options.MeterProvider.Meter("github.com/axisvela/praxo-core")
		runs, err := lifecycle.meter.Int64Counter("praxo.execution.runs")
		if err != nil {
			return nil, err
		}
		duration, err := lifecycle.meter.Float64Histogram("praxo.execution.run.duration", metric.WithUnit("s"))
		if err != nil {
			return nil, err
		}
		attempts, err := lifecycle.meter.Int64Counter("praxo.execution.attempts")
		if err != nil {
			return nil, err
		}
		lifecycle.runs = runs
		lifecycle.duration = duration
		lifecycle.attempts = attempts
		lifecycle.metricsReady = true
	}
	return lifecycle, nil
}

func (l *Lifecycle) ObserveLifecycle(ctx context.Context, event agent.LifecycleEvent) {
	if l == nil {
		return
	}
	switch event.Phase {
	case agent.LifecycleStart:
		l.start(ctx, event)
	case agent.LifecycleEnd:
		l.end(ctx, event)
	}
}

func lifecycleKey(event agent.LifecycleEvent) lifecycleSpanKey {
	key := lifecycleSpanKey{kind: event.Kind, runID: event.RunID, actionID: event.ActionID, attemptID: event.AttemptID}
	if event.Kind == agent.LifecycleRun {
		key.actionID = ""
		key.attemptID = ""
	}
	if event.Kind == agent.LifecycleModelAction || event.Kind == agent.LifecycleToolAction {
		key.attemptID = ""
	}
	return key
}

func lifecycleSpanName(kind agent.LifecycleKind) string {
	switch kind {
	case agent.LifecycleRun:
		return correlation.ObservationSpanNames["run"]
	case agent.LifecyclePolicy:
		return correlation.ObservationSpanNames["policy"]
	case agent.LifecycleModelAction:
		return correlation.ObservationSpanNames["modelAction"]
	case agent.LifecycleModelAttempt:
		return correlation.ObservationSpanNames["modelAttempt"]
	case agent.LifecycleToolAction:
		return correlation.ObservationSpanNames["toolAction"]
	case agent.LifecycleToolAttempt:
		return correlation.ObservationSpanNames["toolAttempt"]
	default:
		return "execution.unknown"
	}
}

func (l *Lifecycle) start(ctx context.Context, event agent.LifecycleEvent) {
	key := lifecycleKey(event)
	if event.At.IsZero() {
		event.At = time.Now().UTC()
	}
	parent, hasParent := l.parentSpanContext(key, event)
	startCtx := ctx
	if hasParent {
		startCtx = trace.ContextWithSpanContext(ctx, parent)
	}
	options := []trace.SpanStartOption{trace.WithAttributes(lifecycleAttributes(event, l.options.IncludeCorrelationIDs)...)}
	options = append(options, trace.WithTimestamp(event.At))
	if l.options.Links != nil {
		if links := l.options.Links(ctx, event); len(links) > 0 {
			options = append(options, trace.WithLinks(links...))
		}
	}
	_, span := l.tracer.Start(startCtx, lifecycleSpanName(event.Kind), options...)
	l.mu.Lock()
	l.active[key] = activeLifecycleSpan{span: span, startedAt: event.At, event: event}
	l.mu.Unlock()
}

func (l *Lifecycle) end(ctx context.Context, event agent.LifecycleEvent) {
	if event.At.IsZero() {
		event.At = time.Now().UTC()
	}
	key := lifecycleKey(event)
	l.mu.Lock()
	active, ok := l.active[key]
	if ok {
		delete(l.active, key)
	}
	l.mu.Unlock()
	if !ok {
		return
	}
	attrs := []attribute.KeyValue{attribute.String("praxo.outcome", string(event.Outcome))}
	if event.Error != nil {
		attrs = append(attrs,
			attribute.String("praxo.error.code", event.Error.Code),
			attribute.String("praxo.error.category", event.Error.Category),
			attribute.String("praxo.error.operation", event.Error.Operation),
		)
	}
	active.span.SetAttributes(attrs...)
	switch event.Outcome {
	case agent.LifecycleOutcomeCompleted:
		active.span.SetStatus(codes.Ok, "")
	case agent.LifecycleOutcomeFailed, agent.LifecycleOutcomeTimeout:
		active.span.SetStatus(codes.Error, boundedErrorCode(event))
	case agent.LifecycleOutcomeCancelled:
		active.span.SetStatus(codes.Error, "AGENT_CANCELLED")
	default:
		active.span.SetStatus(codes.Unset, "")
	}
	active.span.End(trace.WithTimestamp(event.At))
	l.recordMetrics(ctx, active, event)
}

func boundedErrorCode(event agent.LifecycleEvent) string {
	if event.Error != nil && event.Error.Code != "" {
		return event.Error.Code
	}
	if event.Outcome == agent.LifecycleOutcomeTimeout {
		return "AGENT_DEADLINE_EXCEEDED"
	}
	return "EXECUTION_FAILED"
}

func (l *Lifecycle) parentSpanContext(key lifecycleSpanKey, event agent.LifecycleEvent) (trace.SpanContext, bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	var candidates []lifecycleSpanKey
	switch event.Kind {
	case agent.LifecycleModelAttempt:
		candidates = []lifecycleSpanKey{{kind: agent.LifecycleModelAction, runID: key.runID, actionID: key.actionID}}
	case agent.LifecycleToolAttempt:
		candidates = []lifecycleSpanKey{{kind: agent.LifecycleToolAction, runID: key.runID, actionID: key.actionID}}
	case agent.LifecyclePolicy:
		candidates = []lifecycleSpanKey{
			{kind: agent.LifecycleModelAction, runID: key.runID, actionID: key.actionID},
			{kind: agent.LifecycleToolAction, runID: key.runID, actionID: key.actionID},
			{kind: agent.LifecycleRun, runID: key.runID},
		}
	case agent.LifecycleModelAction, agent.LifecycleToolAction:
		candidates = []lifecycleSpanKey{{kind: agent.LifecycleRun, runID: key.runID}}
	}
	for _, candidate := range candidates {
		if active, ok := l.active[candidate]; ok {
			if spanContext := active.span.SpanContext(); spanContext.IsValid() {
				return spanContext, true
			}
		}
	}
	return trace.SpanContext{}, false
}

func lifecycleAttributes(event agent.LifecycleEvent, includeCorrelation bool) []attribute.KeyValue {
	attrs := []attribute.KeyValue{
		attribute.String("praxo.lifecycle.kind", string(event.Kind)),
		attribute.String("praxo.lifecycle.mode", correlation.LifecycleV1),
	}
	if includeCorrelation {
		if event.SessionID != "" {
			attrs = append(attrs, attribute.String("praxo.session.id", event.SessionID))
		}
		if event.RunID != "" {
			attrs = append(attrs, attribute.String("praxo.run.id", event.RunID))
		}
		if event.RootRunID != "" {
			attrs = append(attrs, attribute.String("praxo.root_run.id", event.RootRunID))
		}
		if event.ParentRunID != "" {
			attrs = append(attrs, attribute.String("praxo.parent_run.id", event.ParentRunID))
		}
		if event.ActionID != "" {
			attrs = append(attrs, attribute.String("praxo.action.id", event.ActionID))
		}
		if event.AttemptID != "" {
			attrs = append(attrs, attribute.String("praxo.attempt.id", event.AttemptID))
		}
	}
	return attrs
}

func (l *Lifecycle) recordMetrics(ctx context.Context, active activeLifecycleSpan, event agent.LifecycleEvent) {
	if !l.metricsReady {
		return
	}
	attrs := []attribute.KeyValue{attribute.String("outcome", string(event.Outcome))}
	if event.Error != nil {
		attrs = append(attrs,
			attribute.String("code", event.Error.Code),
			attribute.String("category", event.Error.Category),
			attribute.String("operation", event.Error.Operation),
		)
	}
	option := metric.WithAttributes(attrs...)
	if event.Kind == agent.LifecycleRun {
		l.runs.Add(ctx, 1, option)
		elapsed := event.At.Sub(active.startedAt).Seconds()
		if elapsed < 0 {
			elapsed = 0
		}
		l.duration.Record(ctx, elapsed, option)
		return
	}
	if event.Kind == agent.LifecycleModelAttempt || event.Kind == agent.LifecycleToolAttempt {
		l.attempts.Add(ctx, 1, metric.WithAttributes(attribute.String("kind", string(event.Kind)), attribute.String("outcome", string(event.Outcome))))
	}
}

type Propagator struct {
	inner propagation.TextMapPropagator
}

func NewW3CPropagator() Propagator {
	return Propagator{inner: propagation.NewCompositeTextMapPropagator(propagation.TraceContext{})}
}

func (p Propagator) Inject(ctx context.Context) map[string]string {
	carrier := propagation.MapCarrier{}
	p.inner.Inject(ctx, carrier)
	return map[string]string(carrier)
}

func (p Propagator) Extract(ctx context.Context, headers map[string]string) (context.Context, error) {
	for key, value := range headers {
		if hasControl(value) {
			return ctx, ErrInvalidTraceParent
		}
		lowered := lowerHeader(key)
		switch lowered {
		case "traceparent":
			if _, err := correlation.ParseTraceParent(value); err != nil {
				return ctx, ErrInvalidTraceParent
			}
		case "tracestate":
			if _, err := correlation.ParseTraceState(value); err != nil {
				return ctx, ErrInvalidTraceParent
			}
		}
	}
	if traceParent(headers) == "" {
		return ctx, nil
	}
	carrier := propagation.MapCarrier{}
	for key, value := range headers {
		carrier.Set(key, value)
	}
	return p.inner.Extract(ctx, carrier), nil
}

func traceParent(headers map[string]string) string {
	for key, value := range headers {
		if lowerHeader(key) == "traceparent" {
			return value
		}
	}
	return ""
}

func lowerHeader(value string) string {
	out := []byte(value)
	for index, char := range out {
		if char >= 'A' && char <= 'Z' {
			out[index] = char + ('a' - 'A')
		}
	}
	return string(out)
}

func hasControl(value string) bool {
	for _, char := range value {
		if char < 32 || char == 127 {
			return true
		}
	}
	return false
}
