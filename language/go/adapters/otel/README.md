# OpenTelemetry Event Sink

`adapters/otel` maps `pkg/event` events to OpenTelemetry spans. It is an
optional module; the core framework does not depend on the OpenTelemetry SDK.

```bash
go get github.com/axisvela/praxo-core-go/adapters/otel@v0.2.0
```

```go
provider := sdktrace.NewTracerProvider(
    sdktrace.WithBatcher(exporter),
)
defer provider.Shutdown(ctx)

ag, err := agent.New(agent.Options{
    Model:  modelAdapter,
    Events: otelsink.New(provider),
})
```

Each event becomes a `praxo.<event.type>` span with attributes:

- `praxo.event.type`
- Optional `praxo.session.id` / `praxo.run.id` only when
  `IncludeCorrelationIDs` is explicitly enabled (omitted by default)
- `praxo.event.at`

Empty session/run identifiers and a zero timestamp are omitted. The timestamp
is formatted in UTC.

`Event.Data` is excluded by default. To export selected fields, configure the
sink before sharing it with an agent:

```go
sink := otelsink.New(provider)
sink.AllowedDataKeys = []string{"tool"}
```

Only present, explicitly allowed keys become `praxo.event.data.<key>`
attributes; selected values are formatted as text. This allowlist does not
redact selected values: do not select
arguments, results, credentials, or other sensitive content without a separate
redaction policy. Session/run identifiers and event types are still exported;
use opaque identifiers and restrict access to your telemetry backend.

Event spans inherit the parent span from the context passed to `Emit`. Each
span represents one emitted event, not the duration of a complete agent run.
See the [event and OpenTelemetry schema](https://github.com/axisvela/praxo-core/blob/main/docs/reference/events.md)
for the stable event names, payloads, and compatibility rules.

This default differs from the published `v0.1.0`, which exports all event data.
The safer behavior is introduced in v0.2.0. Users upgrading from v0.1.0 must
explicitly select any event data fields they still want exported.



## Lifecycle Mode (`lifecycle-v1`)

The legacy event projection above remains the default event-sink behavior. An
explicit lifecycle observer records real run, policy, model/tool action and
attempt spans with actual start/end times, parent-child topology, span links,
bounded outcome/error attributes and lifecycle metrics:

```go
observer, err := otelsink.NewLifecycle(provider, otelsink.LifecycleOptions{
    Mode:          correlation.LifecycleV1,
    MeterProvider: meterProvider,
})
ag, err := agent.New(agent.Options{
    Model:     modelAdapter,
    Policy:    policyHook,
    Scope:     scope,
    Lifecycle: observer,
})
```

- Span names follow the 0.5.0 profile: `agent.run`, `policy.evaluate`,
  `model.generate`, `model.attempt`, `tool.invoke`, `tool.attempt`.
- `run` nests policy/action spans; attempts nest their logical action. Async,
  fan-in or resume links can be supplied through `LifecycleOptions.Links`.
- Outcome mapping is bounded: completed is `Ok`, policy-denied and unknown are
  `Unset` with `praxo.outcome`, failed/timeout/cancelled are `Error` with bounded
  error codes. Raw messages are never exported.
- Correlation IDs are omitted unless `IncludeCorrelationIDs` is explicitly
  enabled; prompts, arguments, outputs, grants and tokens are not collected.
- Lifecycle metrics are `praxo.execution.runs`, `praxo.execution.run.duration`
  and `praxo.execution.attempts`; lifecycle mode does not also record the legacy
  `praxo.execution.failures` metric.
- `NewW3CPropagator` injects/extracts strict W3C `traceparent`/`tracestate` and
  ignores baggage by default. Invalid or uppercase headers fail closed.
- `adapters/otel` tests include a loopback OTLP/HTTP collector that decodes the
  exported protobuf and verifies trace/span/parent IDs, durations, links,
  status and privacy defaults (COR-13 local scope). A real external collector
  remains unverified.

## Runnable Example

The example runs a deterministic agent loop with an in-memory exporter, so it
needs no collector, network, model key, or external service:

```bash
cd adapters/otel
GOWORK=off go run ./example
```

It prints one span per emitted event (`run.started`, `tool.call`,
`run.completed`) and configures `AllowedDataKeys` to export only the tool name.
The example's tests assert that tool arguments and results are not exported.

## Test

```bash
cd adapters/otel
GOWORK=off go test ./...
```
