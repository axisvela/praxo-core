# PRAXO-CORE C API 0.5.0 execution correlation symbols

Published snapshots under `language/c/api/*.txt` are immutable. The next
version bump must add `include/praxo_correlation.h` and the following symbols
to the new version snapshot.

## Header

- `include/praxo_correlation.h`

## Constants

- `PRAXO_CORRELATION_SPEC_VERSION` (`"0.5.0"`)
- `PRAXO_CORRELATION_INVALID` (`"AGENT_CORRELATION_INVALID"`)
- `PRAXO_CORRELATION_CONFLICT` (`"AGENT_CORRELATION_CONFLICT"`)

## Validation

- `px_correlation_validate`
- `px_correlation_validate_ref`
- `px_correlation_validate_link`

## Execution operations

- `px_correlation_start_run`
- `px_correlation_start_action`
- `px_correlation_start_attempt`
- `px_correlation_authorize_retry`
- `px_correlation_resume_run`
- `px_correlation_add_causal_link`
- `px_correlation_add_domain_ref`
- `px_correlation_resolve_context`
- `px_correlation_project`

## Propagation

- `px_correlation_validate_traceparent`
- `px_correlation_format_traceparent`
- `px_correlation_validate_tracestate`
- `px_correlation_encode_observation`
- `px_correlation_decode_observation`
- `px_correlation_encode_envelope`
- `px_correlation_decode_envelope`
- `px_correlation_encode_worker`
- `px_correlation_decode_worker`
- `px_correlation_encode_mcp_meta`
- `px_correlation_decode_mcp_meta`
- `px_correlation_adopt_context`
- `px_correlation_adopt_worker_context`
- `px_correlation_adopt_mcp_context`

## Product mappings

- `px_correlation_map_ref`
- `px_correlation_map_nomivela_evidence`
- `px_correlation_map_eidovela_context`
- `px_correlation_map_symbivela_record`
- `px_correlation_map_rheovela_record`
- `px_correlation_map_aegivela_record`
- `px_correlation_map_harmovela_envelope`
- `px_correlation_map_ontovela_assertion`
- `px_correlation_map_ontovela_effect`
- `px_correlation_map_kelivela_record`

## Lifecycle observation (0.5.0)

### Headers

- `include/praxo_lifecycle.h`
- `include/praxo_otel_lifecycle.h`

### Lifecycle constants

- `PRAXO_LIFECYCLE_V1` (`"lifecycle-v1"`)
- `PRAXO_LIFECYCLE_LEGACY_EVENT_PROJECTION` (`"legacy-event-projection"`)
- `PRAXO_LIFECYCLE_RUN`, `PRAXO_LIFECYCLE_POLICY`,
  `PRAXO_LIFECYCLE_MODEL_ACTION`, `PRAXO_LIFECYCLE_MODEL_ATTEMPT`,
  `PRAXO_LIFECYCLE_TOOL_ACTION`, `PRAXO_LIFECYCLE_TOOL_ATTEMPT`
- `PRAXO_LIFECYCLE_START`, `PRAXO_LIFECYCLE_END`
- `PRAXO_LIFECYCLE_OUTCOME_COMPLETED`,
  `PRAXO_LIFECYCLE_OUTCOME_POLICY_DENIED`,
  `PRAXO_LIFECYCLE_OUTCOME_FAILED`,
  `PRAXO_LIFECYCLE_OUTCOME_CANCELLED`,
  `PRAXO_LIFECYCLE_OUTCOME_TIMEOUT`, `PRAXO_LIFECYCLE_OUTCOME_UNKNOWN`
- `PRAXO_LIFECYCLE_SPAN_RUN`, `PRAXO_LIFECYCLE_SPAN_POLICY`,
  `PRAXO_LIFECYCLE_SPAN_MODEL_ACTION`,
  `PRAXO_LIFECYCLE_SPAN_MODEL_ATTEMPT`,
  `PRAXO_LIFECYCLE_SPAN_TOOL_ACTION`,
  `PRAXO_LIFECYCLE_SPAN_TOOL_ATTEMPT`
- `PRAXO_OTEL_LIFECYCLE_MODE_ERROR`,
  `PRAXO_OTEL_LIFECYCLE_TRACEPARENT_ERROR`,
  `PRAXO_OTEL_LIFECYCLE_TRANSPORT_ERROR`,
  `PRAXO_OTEL_LIFECYCLE_HTTP_ERROR`,
  `PRAXO_OTEL_LIFECYCLE_JSON_ERROR`,
  `PRAXO_OTEL_LIFECYCLE_INVALID_REQUEST`
- `PRAXO_OTEL_DEFAULT_TRACES_ENDPOINT`,
  `PRAXO_OTEL_DEFAULT_METRICS_ENDPOINT`

### Lifecycle Core types

- `PxLifecycleError`
- `PxLifecycleEvent`
- `PxLifecycleObserver`
- `PxAgentOptions.on_lifecycle`
- `PxAgentOptions.lifecycle_ctx`

### OTel lifecycle adapter

- `PxOtelTraceContext`
- `PxOtelHeader`
- `PxOtelSpanLink`
- `PxOtelLifecycle`
- `PxOtelLifecycleLinks`
- `PxOtelLifecycleOptions`
- `px_otel_lifecycle_options_init`
- `px_otel_lifecycle_new`
- `px_otel_lifecycle_free`
- `px_otel_lifecycle_observe`
- `px_otel_lifecycle_flush`
- `px_otel_lifecycle_span_name`
- `px_otel_lifecycle_last_error`
- `px_otel_lifecycle_last_status`
- `px_otel_lifecycle_active_count`

### W3C propagation

- `px_otel_traceparent_parse`
- `px_otel_traceparent_format`
- `px_otel_tracestate_parse`
- `px_otel_w3c_inject`
- `px_otel_w3c_extract`
