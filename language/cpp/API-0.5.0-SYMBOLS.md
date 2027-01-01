# C++ API 0.5.0 Symbol Record

Recorded for the next version/API snapshot bump. The published files under
`language/cpp/api/*.txt` were not modified by the SPEC 0.5.0 correlation
implementation, so `python api-snapshot.py --check` is expected to report a
stale snapshot until the next release bump regenerates it.

## New public header

- `include/praxo/correlation.hpp`

## Namespace `praxo::correlation`

### Constants

- `kSpecVersion = "0.5.0"`
- `kErrorInvalid = "AGENT_CORRELATION_INVALID"`
- `kErrorConflict = "AGENT_CORRELATION_CONFLICT"`

### Types

- `class CorrelationError : public praxo::PraxoError`
  - `CorrelationError(const std::string& code, const std::string& detail = "")`

### Core validation and transitions

- `Json Validate(const Json& value, bool untrusted = false)`
- `Json ValidateRef(const Json& value, std::optional<std::vector<std::string>> expected_types = std::nullopt, bool untrusted = false)`
- `Json ValidateLink(const Json& value, bool untrusted = false)`
- `Json StartRun(const std::optional<Json>& parent, const Json& run_id, const std::optional<Json>& session_id = std::nullopt, const std::optional<Json>& host = std::nullopt)`
- `Json StartAction(const Json& snapshot, const Json& action_id)`
- `Json StartAttempt(const Json& snapshot, const Json& attempt_id)`
- `Json AuthorizeRetry(const Json& data)`
- `Json ResumeRun(const Json& previous, const Json& new_run_id, const std::optional<Json>& checkpoint_ref = std::nullopt, const std::optional<Json>& relation = std::nullopt, const std::optional<Json>& host_scope_ref = std::nullopt)`
- `Json AddCausalLink(const Json& snapshot, const Json& link, bool untrusted = false)`
- `Json AddDomainRef(const Json& snapshot, const Json& ref, bool untrusted = false)`
- `Json ResolveContext(const std::optional<Json>& explicit_context, const std::optional<Json>& ambient, bool untrusted_explicit = false)`
- `Json Project(const Json& snapshot, bool include_scope_ref = false, bool include_domain_refs = false)`

### Observation and cross-process propagation

- `Json ValidateTraceparent(const Json& value)`
- `std::string FormatTraceparent(const Json& trace_id, const Json& span_id, const std::optional<Json>& flags = std::nullopt)`
- `Json ValidateTracestate(const Json& value)`
- `Json EncodeObservation(const std::optional<Json>& trace_id = std::nullopt, const std::optional<Json>& span_id = std::nullopt, const std::optional<Json>& flags = std::nullopt, const std::optional<Json>& tracestate = std::nullopt, const std::optional<Json>& traceparent = std::nullopt)`
- `Json DecodeObservation(const Json& headers)`
- `Json EncodeEnvelope(const Json& snapshot)`
- `Json DecodeEnvelope(const Json& value)`
- `std::string EncodeWorker(const Json& snapshot)`
- `Json DecodeWorker(const Json& payload)`
- `Json EncodeMcpMeta(const Json& snapshot)`
- `Json DecodeMcpMeta(const Json& meta)`
- `Json AdoptContext(const Json& incoming, const Json& local_run_id, const std::optional<Json>& session_id = std::nullopt, const std::optional<Json>& host_scope_ref = std::nullopt)`
- `Json AdoptWorkerContext(const Json& payload, const Json& local_run_id, const std::optional<Json>& session_id = std::nullopt, const std::optional<Json>& host_scope_ref = std::nullopt)`
- `Json AdoptMcpContext(const Json& meta, const Json& local_run_id, const std::optional<Json>& session_id = std::nullopt, const std::optional<Json>& host_scope_ref = std::nullopt)`

### Product mappings

- `Json MapRef(const Json& product, const Json& kind, const Json& record, bool trusted = false)`
- `Json MapNomivelaEvidence(const Json& record)`
- `Json MapEidovelaContext(const Json& record, const Json& profile)`
- `Json MapSymbivelaRecord(const Json& record)`
- `Json MapRheovelaRecord(const Json& record)`
- `Json MapAegivelaRecord(const Json& record)`
- `Json MapHarmovelaEnvelope(const Json& record)`
- `Json MapOntovelaAssertion(const Json& record)`
- `Json MapOntovelaEffect(const Json& record)`
- `Json MapKelivelaRecord(const Json& record)`

## New public headers (Task 4 O3 lifecycle)

- `include/praxo/lifecycle.hpp`
- `include/praxo/otel_lifecycle.hpp`

## Namespace `praxo` (lifecycle)

### Constants and wire helpers

- `kLifecycleV1 = "lifecycle-v1"`
- `kLifecycleLegacyEventProjection = "legacy-event-projection"`
- `enum class LifecycleKind { Run, Policy, ModelAction, ModelAttempt, ToolAction, ToolAttempt }`
- `enum class LifecyclePhase { Start, End }`
- `enum class LifecycleOutcome { Completed, PolicyDenied, Failed, Cancelled, Timeout, Unknown }`
- `const char* lifecycle_kind_wire(LifecycleKind) noexcept`
- `const char* lifecycle_phase_wire(LifecyclePhase) noexcept`
- `const char* lifecycle_outcome_wire(LifecycleOutcome) noexcept`
- `const char* lifecycle_span_name(LifecycleKind) noexcept`
- `const char* lifecycle_operation(LifecycleKind) noexcept`

### Types and observer

- `struct LifecycleError { std::string code; std::string category; std::string operation; }`
- `struct LifecycleEvent { LifecycleKind kind; LifecyclePhase phase; std::string run_id; std::string root_run_id; std::string parent_run_id; std::string action_id; std::string attempt_id; std::string session_id; std::chrono::system_clock::time_point at; LifecycleOutcome outcome; std::optional<LifecycleError> error; std::int64_t at_unix_nanos() const noexcept; }`
- `using LifecycleObserver = std::function<void(const LifecycleEvent&)>`
- `using LifecycleClock = std::function<std::chrono::system_clock::time_point()>`
- `AgentOptions::lifecycle` (`LifecycleObserver`, default empty)

## Namespace `praxo` (OTel lifecycle and W3C propagation)

### Constants and span context

- `kOtelLifecycleMode = "lifecycle-v1"`
- `kOtelDefaultTracesEndpoint = "http://127.0.0.1:4318/v1/traces"`
- `kOtelDefaultMetricsEndpoint = "http://127.0.0.1:4318/v1/metrics"`
- `kOtelInvalidTraceparentCode = "AGENT_CORRELATION_INVALID"`
- `struct OtelSpanContext { std::string trace_id; std::string span_id; std::string flags; std::string trace_state; bool valid() const; bool sampled() const; }`
- `struct OtelSpanLink { OtelSpanContext context; }`
- `struct OtelLifecycleOptions { std::string mode; std::string endpoint; std::string metrics_endpoint; std::string service_name; OtelTransport transport; bool include_correlation_ids; bool emit_metrics; bool deduplicate_legacy_events; LifecycleClock clock; std::function<std::vector<OtelSpanLink>(const LifecycleEvent&)> links; std::optional<OtelSpanContext> parent; std::string parent_traceparent; }`

### W3C propagator

- `class W3cPropagator`
  - `std::map<std::string, std::string> inject(const OtelSpanContext& context) const`
  - `std::optional<OtelSpanContext> extract(const std::map<std::string, std::string>& headers) const`
- `using W3CPropagator = W3cPropagator`
- `using Propagator = W3cPropagator`

### OTel lifecycle adapter

- `class OtelLifecycle : public EventSink`
  - `explicit OtelLifecycle(OtelLifecycleOptions options = {})`
  - `explicit OtelLifecycle(OtelTransport transport, OtelLifecycleOptions options = {})`
  - `OtelLifecycle(std::string endpoint, OtelTransport transport)`
  - `OtelLifecycle(std::string endpoint, std::string metrics_endpoint, OtelTransport transport)`
  - `OtelLifecycle(std::string endpoint, std::string metrics_endpoint, std::string service_name, OtelTransport transport)`
  - `void observe(const LifecycleEvent& event) noexcept`
  - `void observe_lifecycle(const LifecycleEvent& event) noexcept`
  - `void ObserveLifecycle(const LifecycleEvent& event) noexcept`
  - `void operator()(const LifecycleEvent& event) noexcept`
  - `void emit(const Event& event) override`
  - `static void validate_metric_labels(const std::map<std::string, std::string>& labels)`
  - `static void validate_labels(const std::map<std::string, std::string>& labels)`
  - `const OtelLifecycleOptions& options() const noexcept`
  - `std::string last_error() const`
  - `std::vector<std::string> errors() const`
  - `std::size_t active_count() const`
