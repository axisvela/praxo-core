# OpenTelemetry Event Sink

This is the shared mapping for a native OpenTelemetry event sink. It is an
optional adapter contract, not a new Core wire state machine, sampler, collector,
or delivery guarantee.

## Boundary

- Each Core event maps to one OTLP span named `praxo.<event.type>`.
- The sink may use an OpenTelemetry SDK or emit OTLP/HTTP JSON through a
  caller-supplied transport. The Core does not require the OpenTelemetry SDK.
- Event data is excluded by default. A caller may allowlist individual keys.
- Session and run correlation identifiers are omitted by default. A caller may
  explicitly enable `IncludeCorrelationIDs` / `include_correlation_ids` /
  `includeCorrelationIds` / `includeCorrelationIds` (per implementation) when
  the telemetry backend is trusted and identifiers are opaque. Metric labels
  remain restricted to bounded `code`, `category`, and `operation` fields; raw
  messages and correlation identifiers are never metric labels.
- Trace and span identifiers are one-way hashes; raw event data, messages, and
  correlation identifiers are not embedded in exported attributes by default.

## OTLP/HTTP JSON

`POST {endpoint}` with `content-type: application/json`. A typical endpoint is
`http://127.0.0.1:4318/v1/traces`.

```json
{
  "resourceSpans": [
    {
      "resource": {
        "attributes": [
          {"key": "service.name", "value": {"stringValue": "praxo-core"}}
        ]
      },
      "scopeSpans": [
        {
          "scope": {"name": "praxo-core"},
          "spans": [
            {
              "traceId": "0123456789abcdef0123456789abcdef",
              "spanId": "0123456789abcdef",
              "name": "praxo.tool.call",
              "kind": 1,
              "startTimeUnixNano": "1794294000000000000",
              "endTimeUnixNano": "1794294000000000000",
              "attributes": [
                {"key": "praxo.event.type", "value": {"stringValue": "tool.call"}},
                {"key": "praxo.event.at", "value": {"stringValue": "2026-11-10T07:00:00Z"}}
              ]
            }
          ]
        }
      ]
    }
  ]
}
```

- Identifiers are hexadecimal strings: 16 bytes for `traceId`, 8 bytes for
  `spanId`.
- `startTimeUnixNano` and `endTimeUnixNano` are Unix nanoseconds. One span
  represents one event, not the duration of a complete run.
- Empty session/run identifiers and zero timestamps are omitted. Correlation
  identifiers are omitted unless explicitly enabled.
- Allowed data keys become `praxo.event.data.<key>` string attributes. Selecting
  a key does not redact its value.

## Metrics Projection

`OtelMetrics` / `Metrics` records execution failures with the bounded
`code`, `category`, and `operation` labels only. Labels are validated through the
same allowlist as OBS-01 before any metric is recorded; raw messages, causes,
arguments, tool names, URLs, session IDs, run IDs, and other correlation IDs are
rejected. Validation failure must not produce a transport request or metric.

- Go uses the OpenTelemetry metric SDK to increment
  `praxo.execution.failures` through a `metric.MeterProvider`; a missing meter
  reports `otel: meter provider is required`.
- Transport-seam implementations post OTLP/HTTP JSON to the configured metrics
  endpoint (default `http://127.0.0.1:4318/v1/metrics`) with one monotonic sum data point,
  `asInt: "1"`, and the bounded labels. They use the same transport budget,
  timeout, and redirect refusal rules as the trace sink.
- Non-2xx responses are errors containing the status and a bounded response
  body. The metric projection does not require the OpenTelemetry SDK outside Go.

## Transport Seam

Implementations without the OpenTelemetry SDK may accept a caller-supplied
transport with the HTTP request method, URL, headers, and body. The transport
returns a status code and a bounded response body. A 2xx status is success; any
other status is an error containing the status and a bounded body.



## Lifecycle Observation Mode

The event-per-span projection above remains the legacy event-sink contract. The
0.5.0 profile also defines an explicit `lifecycle-v1` observation mode. The Go
reference implements it in `adapters/otel.NewLifecycle` using Core lifecycle
observation hooks; Core emits hooks without importing adapter code. Python,
TypeScript, Java, Rust, C, C++, C#, D, Elixir, Julia, MATLAB/Octave, PHP, R,
Ruby, Swift, V, Dart, Delphi, Erlang, Fortran, Haskell, Lua, Nim, Objective-C,
OCaml, Perl, PowerShell and Zig also contain transport-seam lifecycle
observer/adapter sources.

- Spans: `agent.run`, `policy.evaluate`, `model.generate`, `model.attempt`,
  `tool.invoke`, `tool.attempt`, with real start/end times and nested
  parent-child topology.
- `LifecycleOptions.Links` supplies W3C span links for async/fan-in/resume
  edges without fabricating a single parent.
- Outcomes map as documented in the 0.5.0 profile: completed is `Ok`,
  policy-denied/unknown are `Unset` with `praxo.outcome`, failed/timeout/
  cancelled are `Error` with bounded error codes only.
- Lifecycle metrics are `praxo.execution.runs`,
  `praxo.execution.run.duration` and `praxo.execution.attempts`; lifecycle mode
  does not duplicate the legacy `praxo.execution.failures` metric.
- Correlation identifiers are omitted by default. Prompts, arguments, results,
  grants, approval tokens, credentials and provider bodies are not collected.
- `NewW3CPropagator` handles strict W3C `traceparent`/`tracestate`; baggage is
  excluded by default and invalid headers fail closed.
- Go tests exercise a local loopback OTLP/HTTP receiver and decode the exported
  protobuf for COR-13 local evidence. A real external collector is not run.
- PHP lifecycle tests run through `language/php/tests/run.php` or standalone
  `language/php/tests/lifecycle_otel.php`. Swift's
  `LifecycleOtelTests.swift` runs through SwiftPM discovery and the Windows
  contract runner. Local verification on 2026-12-31 passed the PHP suite and
  59 Windows XCTest cases, including seven lifecycle tests. These checks use
  injected transports for lifecycle OTLP, not an external collector; they do
  not establish full SwiftPM/macOS or native MATLAB acceptance.
- Ruby's `language/ruby/tests/lifecycle_otel_test.rb` runs from the regular suite
  and isolated built-gem consumer, including a local OTLP/HTTP receiver.
- Dart, Lua, Ruby, Perl, Erlang, Delphi/Free Pascal, Fortran, Haskell, Nim,
  Objective-C, PowerShell, Zig and the remaining active Core implementations
  have native lifecycle adapter tests wired into their regular gates; Lua also
  passes an isolated LuaRocks consumer. Local results on 2026-12-31 include:
  Lua 358 assertions plus full/isolated runs; Dart full suite; Perl 985 core
  assertions; Erlang full suite; Delphi/Free Pascal full gate; Fortran full gate
  including 37 lifecycle assertions; Haskell full gate;
  Nim full gate; Objective-C 1,833 checks; PowerShell full gate; Zig lifecycle
  and OTel tests plus conformance; OCaml full gate including its lifecycle test
  with the existing VS 2022 BuildTools environment. PowerShell inherits the
  shared C# Core boundary that ModelMiddleware-internal
  provider retries are one shared attempt; it does not fabricate attempts.
  These are deterministic and injected-transport checks, not external collector,
  Apple Foundation, commercial Delphi, or native MATLAB acceptance.
- COBOL remains bound to 0.4.0 and is not part of the active 0.5.0 lifecycle
  claim.

### Ruby Lifecycle Export

Set `options.lifecycle` to `Praxo::Adapters::OtelLifecycle.new(...)` on ordinary
or governed Ruby Agent options. The adapter implements `observe_lifecycle`;
a custom observer may implement that method or be a callable.

Observation does not perform HTTP requests. Call `adapter.flush` explicitly
after execution or during host shutdown. The pending request queue is bounded
by `max_pending` (default 1024); further requests are dropped and counted by
`adapter.dropped`. A failed flush retains the failed request for an explicit
retry, which is not an exactly-once delivery guarantee.

The adapter supports `transport`, `include_correlation_ids`, `metrics_enabled`,
`traceparent`, `tracestate` and a `links` callback. `OtelW3CPropagator` provides
strict `extract` / `inject` / `with_context` helpers and excludes baggage.
`OtelLegacyProjectionDedup` can wrap a legacy sink with
`skip_lifecycle_covered_events: true` to avoid duplicating covered lifecycle
events; remaining event deduplication is bounded by `max_seen`.

## Baseline Status

The canonical per-language list is the
[adapter status](../languages/adapter-status.md#opentelemetry) table. Go maps
events through `adapters/otel` and a `trace.Tracer`. Python, TypeScript, Java,
Rust, R, C#, Ruby, PHP, Elixir, Lua, C, C++, Fortran, Haskell, OCaml, Swift, Dart, Perl, D, Delphi/Free Pascal, Objective-C, Nim, V, Zig, Julia, MATLAB/Octave, Erlang, and COBOL provide
transport-seam sinks over a caller-supplied OTLP/HTTP transport. Shared-runtime
samples inherit their host Core; no other implementation has an in-tree OTel
sink. All current implementations use deterministic fixtures or an in-memory
exporter in tests; no live collector, sampling policy, or vendor backend is
claimed.

Metrics projection is available in Go and the Python, TypeScript, Java, Rust,
C#, C++, Swift, Dart, Elixir, Ruby, OCaml, Perl, C, Erlang, Julia, Fortran,
Haskell, R, PHP, Delphi/Free Pascal, MATLAB/Octave, Objective-C, COBOL,
PowerShell, Zig, V, D, and Nim OTel sinks. An OTel sink that maps spans only
remains an honest partial scope for metrics emission.

## Testing

Use an in-memory exporter or an injected transport. Required assertions: span
name, trace/span identifier shape, start and end timestamps, default omission
of session/run correlation attributes, explicit correlation opt-in, default
data exclusion, explicit allowlist behavior, 2xx success, and non-2xx error.
Metrics projection tests must assert the exported metric name, bounded labels,
rejection of extra or correlation labels before transport, and non-2xx error.
