# Lua Core Release Notes

## Unreleased

## 0.24.1 - 2027-01-01

Source tag `lua/v0.24.1`.

- Verify LuaRocks publication against the hosted rockspec URL and manifest content instead of a non-existent hosted source-rock path, fixing registry smoke checks.

- Add optional lifecycle-v1 observation hooks and OTLP transport-seam adapter,
  bounded metrics/export queue, strict W3C propagation, links and identifier
  opt-in. Observation is independent of HTTP export.
- Cover real legacy/governed loops, physical model retries, admitted tool
  batches, policy denial with zero attempts/effects, HITL responses, bounded
  outcomes, privacy and explicit export failure/retry.
- Split tool preparation/dispatch from the main loop and include previously
  omitted correlation modules in the rockspec. Verify the isolated installed
  rock with lifecycle allow/deny tests.

## 0.24.0 - 2026-12-31

Source tag `lua/v0.24.0`.

- Add native SPEC `0.5.0` execution-correlation profile support in
  `praxo.correlation` (aliased by `praxo.execution_correlation`) with helpers
  `praxo.correlation.model`, `praxo.correlation.transitions`,
  `praxo.correlation.propagation`, and `praxo.correlation.mapping`:
  snapshot/ref/causal validation and untrusted handling, run/action/attempt/
  retry/resume/link/ref/context/project transitions, strict W3C observation
  codecs, envelope/worker/MCP `_meta` codecs and adoption, product mappings,
  and `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add native Lua runner tests consuming all 56 hand vectors and COR-01..24 in
  `tests/correlation_profile.lua` and `tests/correlation_cor.lua`.
- Published API snapshot `api/0.23.0.txt` is intentionally left unchanged until
  the next version bump; the future rockspec must package the new modules.
  Exported `praxo.correlation` symbols recorded for that bump: `SPEC_VERSION`,
  `INVALID_CODE`, `CONFLICT_CODE`, `PROPAGATION_KIND`, `PROPAGATION_VERSION`,
  `MCP_META_KEY`, `REF_TYPES`, `CAUSAL_EDGES`, `PRODUCT_TYPES`,
  `spec_version`, `invalid_code`, `conflict_code`, `propagation_kind`,
  `propagation_version`, `mcp_meta_key`, `ref_types`, `causal_edges`,
  `product_types`, `canonical_json`, `error_code`, `validate_id`,
  `validate_ref`, `project_ref`, `validate_link`, `validate_snapshot`,
  `validate_snapshot_untrusted`, `validate_traceparent`, `format_traceparent`,
  `validate_tracestate`, `encode_observation`, `decode_observation`,
  `encode_envelope`, `decode_envelope`, `encode_worker`, `decode_worker`,
  `encode_mcp_meta`, `decode_mcp_meta`, `adopt_context`,
  `adopt_worker_context`, `adopt_mcp_context`, `start_run`, `start_action`,
  `start_attempt`, `authorize_retry`, `resume_run`, `add_causal_link`,
  `add_domain_ref`, `resolve_context`, `project`, `map_ref`,
  `map_nomivela_evidence`, `map_eidovela_context`, `map_symbivela_record`,
  `map_rheovela_record`, `map_aegivela_record`, `map_harmovela_envelope`,
  `map_ontovela_assertion`, `map_ontovela_effect`, `map_kelivela_record`.
  Helper module exports recorded: model (`SPEC_VERSION`, `INVALID_CODE`,
  `CONFLICT_CODE`, `PROPAGATION_KIND`, `PROPAGATION_VERSION`, `MCP_META_KEY`,
  `OWN_RUN_SOURCE`, `REF_TYPES`, `REF_TYPE_SET`, `CAUSAL_EDGES`,
  `SNAPSHOT_FIELDS`, `STRING_FIELDS`, `REF_FIELDS`, `REF_FIELD_TYPES`,
  `MAX_SNAPSHOT_BYTES`, `MAX_ENVELOPE_BYTES`, `MAX_DOMAIN_REFS`,
  `MAX_CAUSAL_LINKS`, `MAX_WORKER_DOMAIN_REFS`, `MAX_PROPAGATION_LINKS`,
  `MAX_TRACESTATE_BYTES`, `MAX_TRACESTATE_MEMBERS`, `EFFECT_CERTAINTIES`,
  `WORLD_STATE_KINDS`, `WORLD_BASIS_STATUSES`, `REAL_BASIS_KINDS`, `invalid`,
  `conflict`, `has_control`, `trimmed`, `is_array`, `is_object`, `has`,
  `valid_id`, `valid_session_id`, `validate_ref`, `project_ref`,
  `validate_link`, `ref_key`, `link_key`, `validate_snapshot`,
  `validate_snapshot_untrusted`, `deep_copy`, `canonical_json`, `byte_len`),
  transitions (`start_run`, `start_action`, `start_attempt`, `authorize_retry`,
  `resume_run`, `add_causal_link`, `add_domain_ref`, `resolve_context`,
  `project`), propagation (`validate_traceparent`, `format_traceparent`,
  `validate_tracestate`, `encode_observation`, `decode_observation`,
  `encode_envelope`, `decode_envelope`, `encode_worker`, `decode_worker`,
  `encode_mcp_meta`, `decode_mcp_meta`, `adopt_context`,
  `adopt_worker_context`, `adopt_mcp_context`), mapping (`PRODUCT_TYPES`,
  `map_ref`, `map_nomivela_evidence`, `map_eidovela_context`,
  `map_symbivela_record`, `map_rheovela_record`, `map_aegivela_record`,
  `map_harmovela_envelope`, `map_ontovela_assertion`, `map_ontovela_effect`,
  `map_kelivela_record`).

## 0.23.0 - 2026-12-28

Source tag `lua/v0.23.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and reject malformed policy decisions.
- Align governed delegation cancellation and bounded close semantics; cancel
  does not confirm runner exit or rollback of external effects.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.22.0 - 2026-12-25

Source tag `lua/v0.22.0`.

- Bind `SPEC_VERSION` and `praxo.spec.version` to `0.4.0`; conformance vectors resolve `spec/vectors` through `spec/contract-versions.json`.
- Pass all 11 common `0.4.0` governance vectors (`spec/contract-0.4.0/governance.json`) on the native Agent loop through `praxo.contract04.governance`, explicitly skipping the unsupported Go-only `on-tool-call` seam.
- Add public native `0.4.0` portable configuration and host-bound MCP assembly (`praxo.contract04.config`) with strict duplicate-key, UTF-8, non-finite, and trailing-data JSON rejection, native `v1.schema.json` and semantic validation, preflight-before-open planning, owned-only lease cleanup with bounded timeouts and non-wire `CONFIG_CLEANUP_FAILED` / `CONFIG_CLEANUP_INCOMPLETE` diagnostics, and frozen revision digests and tool scope.
- Add public native `0.4.0` governed delegation (`praxo.contract04.delegation`) with a shared root budget ledger, reservation/dispatch boundaries, strict integer limits, and a bounded worker manager running real child Agent loops with inherited policy and frozen scope.
- Keep the legacy `tool.portable_config` loader bound to contract `0.3.0` (`SUPPORTED_CONTRACT = "0.3.0"`, rejecting `0.4.0` documents at load) and `praxo.candidate` legacy target/release spec constants at `0.3.0`.

## 0.21.0 - 2026-12-23

Source tag `lua/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.20.0 - 2026-12-22

Source tag `lua/v0.20.0`.

- Ignore user curl startup configuration in the default HTTP transport.

## 0.19.0 - 2026-12-21

Source tag `lua/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `lua/v0.18.0`.

- Add run-scoped execution deadlines, bounded outcome ledgers, and local
  secondary-error retention with native regression coverage.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally on the default `curl` transport instead of waiting for the full
  response body.

## 0.17.0 - 2026-12-20

Source tag `lua/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `lua/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.15.0 - 2026-12-18

Source tag `lua/v0.15.0`.

- Harden HTTP invocation, MCP pagination, JSON handling, path roots/Windows drives, and curl cleanup/timeouts.

## 0.14.0 - 2026-12-13

Source tag `lua/v0.14.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- File entry points bound reads before parsing.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `lua/v0.13.0`; rockspec `0.13.0-1`; LuaRocks publication follows.

- Add the internal experimental portable-configuration loader under `tool/` with
  strict duplicate-key detection, schema and semantics validation, declarative
  extensions, and tool scope.
- No stable public API or wire contract change.

## 0.11.0 - 2026-12-04

Source tag `lua/v0.11.0`; LuaRocks publication follows.

- Package `praxo.adapters.kelivela` in the rock and add its example. No shared
  wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-30

Source tag `lua/v0.10.0`.

- Keep API keys out of process arguments and use redirect-safe transport.

## 0.12.0 - 2026-12-06

Source tag `lua/v0.12.0`; rockspec `0.12.0-1`; LuaRocks publication follows.

### Added

- Release execution contract `SPEC_VERSION` `0.3.0`. The former opt-in
  `require('praxo.candidate')` path is now part of the released API and keeps
  required Policy, explicit scope, assembly-time name snapshots, per-entry
  validation, frozen effective configuration, boundary classification, native
  cause retention, and bounded `run.failed` projection.
- Native execution acceptance in `tests/execution.lua`, required by
  `tests/run.lua`: EXEC-01 records final authorized names/ids/arguments and
  pairs results by id without stale proposal history; EXEC-02 applies the same
  declared `model_middleware` ordering to streaming and non-streaming calls;
  EXEC-03 observes every started parallel batch outcome after an earlier
  failure; EXEC-04 linearizes cancellation against the terminal commit;
  EXEC-05 preserves the first primary error through cleanup and reporting
  failures; EXEC-06 reports `run.completed` delivery failure without emitting
  an opposite `run.failed`.
- `candidate.effects`, `candidate.outcome`, and `candidate.metric_labels` for
  ERR-03 effect certainty (`committed`, `no-effect`, `unknown`) and OBS-01
  bounded `code`/`category`/`operation` metric labels. Effect certainty and
  retry authorization require explicit evidence, never a reason code alone.
- Isolated packaged consumer `examples/consumer/candidate_starter.lua` with
  allow and deny governance checks.

### Changed

- `VERSION` and `CANDIDATE_VERSION` are `0.12.0`; `praxo.spec.version` and
  `candidate.RELEASED_SPEC_VERSION` are `0.3.0`. `api/0.12.0.txt` is the
  released public API snapshot and includes the execution APIs. The rockspec
  packages `praxo.candidate` and its `errors`, `outcome`, and `runner` modules.

### Compatibility

- The legacy `agent.run_agent` path keeps its permissive defaults and remains
  available. Use `candidate.options` and `candidate.run` for required Policy,
  explicit scope, execution classification, and effect/metric reporting.
- The conformance runner now targets the active `0.3.0` vectors. No shared wire
  schema or other SDK changed.
- Migration and remaining boundaries: `language/lua/CANDIDATE.md`.

### Security

- Take a deep argument snapshot, compare arguments structurally, re-check the
  final allowlist after approval rewrites, and project only bounded error and
  metric fields.

## 0.9.1 - 2026-11-27

Source tag `lua/v0.9.1`.

### Changed

- Expand the LuaRocks rockspec description with the README's features,
  examples, scenario tutorials, reference-application status, install command,
  limits, and links. No public API or wire change.

## 0.9.0 - 2026-11-26

Source tag `lua/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.1 - 2026-11-21

Source tag `lua/v0.8.1`.

### Changed

- Expanded the LuaRocks rockspec description and README with Features, examples,
  and Limits. No public API or wire change.

## 0.8.0 - 2026-11-20

Source tag `lua/v0.8.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.7.2 - 2026-11-18

Source tag `lua/v0.7.2`; LuaRocks publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.7.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.7.0 - 2026-11-15

Source tag `lua/v0.7.0`. Rockspec `0.7.0-1`.

### Added

- Opt-in `require_policy` guard: `run_agent` raises `AGENT_INVALID_OPTIONS`
  when a policy is required but no policy hook is configured.
- Opt-in `require_tool_scope` guard: `run_agent` raises
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.
- Native Anthropic Messages and Gemini generateContent model adapters.
- Transport-seam MCP client with pagination and tool calls.

### Changed

- Adapters live under `praxo/adapters/`. The old
  `praxo.openai_compatible` and `praxo.harmovela_sink` paths remain as
  compatibility wrappers.

## 0.6.0 - 2026-11-13

Source tag `lua/v0.6.0`. Rockspec `0.6.0-1`.

### Added

- OpenTelemetry event sink (`adapters.otel_sink`) over a caller-supplied
  OTLP/HTTP transport.
- Retriever seam (`document`, `func_retriever`, `retriever_retrieve`).
- Synchronous delegation seam (`subagent_request`, `subagent_result`,
  `subagent_run`); no asynchronous manager.

## 0.4.1 - 2026-11-09

Source release tag `lua/v0.4.1`. LuaRocks publishes rock revision `0.4.1-1`
through the `lua-release` workflow.

### Added

- Optional `praxo.openai_compatible` adapter, included by the new rockspec.
- API snapshot `api/0.4.1.txt` and rockspec `0.4.1-1`.

## 0.4.0 - 2026-11-02

Source release tag `lua/v0.4.0`. LuaRocks publishes rock revision `0.4.0-1`
through the `lua-release` workflow.

### Added

- Human-in-the-loop interrupt decisions through `interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- `models.interrupt`, `models.interrupt_decision`, and `INTERRUPT_*` actions.
  Interrupted calls emit `tool.interrupt` and edited arguments are reauthorized.
- API snapshot `api/0.4.0.txt` and rockspec `0.4.0-1`.
- `lua-release` workflow with source-rock build, clean-tree install smoke, and
  LuaRocks publication.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `praxo.sse.parse` parser rejecting truncated and half-packet streams.
- Caller-provided `batch_invoke` for bounded cooperative parallel tools.
- API snapshot `api/0.3.0.txt`.
- Source rockspec `0.3.0-1`.

### Compatibility

- New `agent_options` fields are additive.
- Parallel tool concurrency is provided by the caller's `batch_invoke`; the
  native test uses a cooperative coroutine scheduler.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `lua/v0.2.0`.

### Added

- Middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.
- Source rockspec `0.2.0-1`.

### Compatibility

- New `agent_options` fields are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
