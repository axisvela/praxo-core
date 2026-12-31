# Erlang Core Release Notes

## Unreleased

- Add lifecycle-v1 observer hooks and OTLP lifecycle adapter with bounded queue and strict propagation; avoid duplicate attempts through candidate model wrappers. Add lifecycle tests to the normal gate.

## 0.26.0 - 2026-12-31

Source tag `erlang/v0.26.0`.

- Add native SPEC `0.5.0` execution-correlation profile support in
  `praxo_execution_correlation` with helper modules
  `praxo_correlation_model`, `praxo_correlation_transitions`,
  `praxo_correlation_observation`, `praxo_correlation_propagation`, and
  `praxo_correlation_mapping`: snapshot/ref/causal validation and untrusted
  handling, run/action/attempt/retry/resume/link/ref/context/project
  transitions, strict W3C observation headers, envelope/worker/MCP `_meta`
  codecs and adoption, product mappings, and
  `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors.
- Add native Erlang runner tests for all 56 hand vectors and COR-01..24 in
  `tests/praxo_correlation_profile_tests.erl` and
  `tests/praxo_correlation_cor_tests.erl`.
- Published API snapshot `api/0.25.0.txt` is intentionally left unchanged until
  the next version bump. Exported symbols added for that bump:
  - `praxo_execution_correlation`: `spec_version/0`, `invalid_code/0`,
    `conflict_code/0`, `propagation_kind/0`, `propagation_version/0`,
    `mcp_meta_key/0`, `ref_types/0`, `causal_edges/0`, `product_types/0`,
    `canonical_json/1`, `error_code/1`, `validate_id/1`, `validate_ref/1,2,3`,
    `project_ref/1`, `validate_link/1,2`, `validate_snapshot/1,2`,
    `validate_snapshot_untrusted/1`, `validate_traceparent/1`,
    `format_traceparent/2,3`, `validate_tracestate/1`,
    `encode_observation/1,5`, `decode_observation/1`, `encode_envelope/1`,
    `decode_envelope/1`, `encode_worker/1`, `decode_worker/1`,
    `encode_mcp_meta/1`, `decode_mcp_meta/1`, `adopt_context/2,3,4`,
    `adopt_worker_context/2,3,4`, `adopt_mcp_context/2,3,4`, `start_run/2,3,4`,
    `start_action/2`, `start_attempt/2`, `authorize_retry/1`, `resume_run/2,3,4,5`,
    `add_causal_link/2,3`, `add_domain_ref/2,3`, `resolve_context/2,3`,
    `project/1,2,3`, `map_ref/3,4`, `map_nomivela_evidence/1`,
    `map_eidovela_context/2`, `map_symbivela_record/1`, `map_rheovela_record/1`,
    `map_aegivela_record/1`, `map_harmovela_envelope/1`,
    `map_ontovela_assertion/1`, `map_ontovela_effect/1`,
    `map_kelivela_record/1`.
  - `praxo_correlation_model`: `spec_version/0`, `invalid_code/0`,
    `conflict_code/0`, `propagation_kind/0`, `propagation_version/0`,
    `mcp_meta_key/0`, `ref_types/0`, `causal_edges/0`, `ref_fields/0`,
    `snapshot_fields/0`, `snapshot_string_fields/0`, `max_snapshot_bytes/0`,
    `max_envelope_bytes/0`, `max_domain_refs/0`, `max_causal_links/0`,
    `max_worker_domain_refs/0`, `max_propagation_links/0`,
    `max_tracestate_bytes/0`, `max_tracestate_members/0`, `own_run_source/0`,
    `effect_certainties/0`, `world_state_kinds/0`, `world_basis_statuses/0`,
    `real_basis_kinds/0`, `invalid/1`, `conflict/1`, `has_control/1`,
    `trimmed/1`, `valid_id/1`, `valid_session_id/1`, `validate_ref/1,2,3`,
    `project_ref/1`, `validate_link/1,2`, `ref_key/1`, `link_key/1`,
    `validate_snapshot/1,2`, `deep_copy/1`, `canonical_json/1`, `byte_len/1`.
  - `praxo_correlation_transitions`: `start_run/4`, `start_action/2`,
    `start_attempt/2`, `authorize_retry/1`, `resume_run/5`,
    `add_causal_link/3`, `add_domain_ref/3`, `resolve_context/3`, `project/3`.
  - `praxo_correlation_observation`: `validate_traceparent/1`,
    `format_traceparent/3`, `validate_tracestate/1`, `encode_observation/5`,
    `decode_observation/1`.
  - `praxo_correlation_propagation`: `encode_envelope/1`, `decode_envelope/1`,
    `encode_worker/1`, `decode_worker/1`, `encode_mcp_meta/1`,
    `decode_mcp_meta/1`, `adopt_context/4`, `adopt_worker_context/4`,
    `adopt_mcp_context/4`.
  - `praxo_correlation_mapping`: `product_types/0`, `map_ref/4`,
    `map_nomivela_evidence/1`, `map_eidovela_context/2`,
    `map_symbivela_record/1`, `map_rheovela_record/1`, `map_aegivela_record/1`,
    `map_harmovela_envelope/1`, `map_ontovela_assertion/1`,
    `map_ontovela_effect/1`, `map_kelivela_record/1`.

## 0.25.0 - 2026-12-28

Source tag `erlang/v0.25.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and strictly validate policy decisions and final inherited policy.
- Wait for governed runner exit on cancellation; a cancellation request is not
  exit confirmation or proof that remote effects stopped.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.24.0 - 2026-12-25

Source tag `erlang/v0.24.0`.

- Staged source release, not published to Hex. The registry installation pins
  remain on published `0.23.0`; runtime version is `0.24.0`, `SPEC_VERSION` is
  `0.4.0`.
- Add public native `praxo_contract04_agent:new/1,2`, `run/3`,
  `praxo_contract04_config:load/2,3`, revision-pinned
  `praxo_contract04_assembly:run/3` and idempotent `release/1`, and
  `praxo_contract04_delegation:start/2`, opaque parent handles, admission
  reservations, cancellation, bounded worker queue and real governed Agent
  children.
- Governance: final prepared tool calls are reauthorized, including explicit
  HITL edits; approval callbacks keep immutable original snapshots; policy
  backend errors fail closed; final history calls and tool result IDs match
  execution.
- Configuration/MCP: bounded strict UTF-8 JSON parser rejects duplicate keys,
  unknown fields, nested non-finite/overflow numbers, boolean integers and
  invalid integer ranges; exact `0.4.0` contract binding; mandatory
  capability checks; frozen declared tool identities; preflight before
  activation; owned lease rollback in reverse order with bounded cleanup and
  preserved primary error; borrowed resources never closed; run pinning and
  idempotent teardown.
- Governed delegation: trusted root with immutable `maxDepth` and explicit
  nonnegative integer `childRuns`/`modelCalls`/`toolCalls`; inherited parent
  policy chain and narrowed frozen scope; atomic shared ledger across siblings
  and descendants; cumulative admission debited before queueing; reserve before
  dispatch; started, failed and canceled admissions are not refunded; queued
  cancellation never enters the runner; concurrent admission cannot
  oversubscribe.
- Migration: select `praxo_contract04_config` for exact `0.4.0` documents and
  compose governed delegation explicitly. Legacy `praxo_portable_config:load/2,3`
  accepts only `0.3.0` and rejects `0.4.0`; no legacy ungoverned
  `SubagentManager` public symbol is exposed, the synchronous
  `praxo_delegation:subagent_run/2` helper seam remains as documented, and
  governed delegation is available through `praxo_contract04_delegation`.
  Historical
  `praxo_candidate:target_spec_version/0` stays `0.3.0`, while
  `praxo_models:spec_version/0` and `praxo_candidate:released_spec_version/0`
  report `0.4.0`.
- Intentional changes: present optional MCP identity/capability mismatches now
  reject while only absent optional bindings skip; nested non-finite numbers
  reject; MCP IDs use the schema grammar including `catalog.v1`; delegation
  requires explicit budgets and depth.
- Evidence: 11 common governance vectors (one Go-only seam explicitly skipped),
  40 config manifests, 8 MCP scenarios, 17 delegation traces, 8 real-Agent
  scenarios, one 24-request concurrent admission test, 9 invalid-root checks,
  6 lifecycle cases with real stdio/loopback HTTP fake MCP servers, and an
  isolated staged artifact consumer with omission negative control. Windows
  Erlang/OTP 29 verified; other operating systems are unverified. No new `.exe`
  is generated.

## 0.23.0 - 2026-12-23

Source tag `erlang/v0.23.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.22.0 - 2026-12-22

Source tag `erlang/v0.22.0`.

- Add loopback redirect-refusal fixtures for Harmovela and OpenTelemetry default `httpc` transports.
- Bound `httpc` connect timeouts for default model, MCP, Harmovela and OpenTelemetry transports.

## 0.21.0 - 2026-12-21

Source tag `erlang/v0.21.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.20.0 - 2026-12-21

Source tag `erlang/v0.20.0`.

- Add execution deadlines, outcome ledger recording, and local secondary-error retention to agent and candidate runs.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally from the default `httpc` stream path instead of waiting for the
  full response body.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.

## 0.19.0 - 2026-12-20

Source tag `erlang/v0.19.0`.

## 0.18.0 - 2026-12-19

Source tag `erlang/v0.18.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.17.0 - 2026-12-18

Source tag `erlang/v0.17.0`.

- Resolve path links, bound MCP/plugin deadlines and httpc chunked responses, reject automatic redirects, and terminate plugin process groups.

## 0.16.0 - 2026-12-13

Source tag `erlang/v0.16.0`.

- Resolve experimental portable-config extensions only after model, tool, and
  policy binding, so a missing binding has no extension side effect.
- File entry points bound reads before parsing.
- No stable API or active wire contract change.

## 0.15.1 - 2026-12-12

Source tag `erlang/v0.15.1`; Hex publication follows.

- Fix the candidate SDK version metadata so the release and candidate API
  snapshots agree; the 0.15.0 portable-config loader pilot is unchanged.

## 0.15.0 - 2026-12-12

Source tag `erlang/v0.15.0`; Hex publication follows.

- Add an internal experimental portable-configuration loader under
  `src/experimental/` with strict duplicate-key/UTF-8 scanning, schema and
  semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.14.0 - 2026-12-08

Source tag `erlang/v0.14.0`; Hex publication follows.

- Prepare the next minor source release after `0.13.0`.
- No public API or wire contract change; the contract remains
  `SPEC_VERSION` `0.3.0`.
- This is not a 1.0 or maturity promotion.


## 0.13.0 - 2026-12-06

Source release prepared as `erlang/v0.13.0`. The released contract binding is
`SPEC_VERSION` 0.3.0. Hex publication is a separate release step.

- Release the governed `praxo_candidate` entry and include its modules in the
  default `api/0.13.0.txt` snapshot. `praxo_agent` remains the permissive
  compatibility path.
- Add independent `allow_no_policy` and `allow_all_tools` opt-outs, explicit
  empty scope, assembly-time `all_registered_tools/1` name snapshots, and
  per-entry revalidation with effective configuration copying.
- Implement EXEC-01 effective tool-call history: recorded assistant calls and
  tool-result ids are rewritten to the final authorized name, id and arguments
  after middleware replacement or HITL edit/respond, without mutating the
  original proposal.
- Implement EXEC-02 shared stream/non-stream model middleware ordering through
  `model_middleware/2`, and EXEC-03 batch outcome observation through
  `on_tool_result/2` after an earlier failure.
- Implement EXEC-04 cancellation/terminal ordering with a single terminal event,
  EXEC-05 first-primary-error precedence over cleanup and reporting failures,
  and EXEC-06 `SINK_DELIVERY_FAILED` completion delivery failure without an
  opposite `run.failed`.
- Add ERR-03 `effects/1`, `outcome/1`, `effect_certainties/0` and
  `execution_states/0`; effect certainty defaults to `unknown` and is never
  inferred from a code. Add OBS-01 bounded `metric_labels/1`.
- Candidate error maps retain native causes locally and expose the finite
  boundary classifier plus the allowlisted `code`/`category`/`operation`
  projection used for `run.failed` events.
- Add the native execution test protocol in `tests/praxo_execution_tests.erl`
  and the isolated packaged consumer `packaged-consumer.py`. See `CANDIDATE.md`
  for scope and remaining boundaries.

## 0.12.0 - 2026-12-04

Source tag `erlang/v0.12.0`; Hex publication follows.

- Include the KELIVELA sandbox adapter in the Hex package. No shared wire
  change; `SPEC_VERSION` remains `0.2.0`.

## 0.11.0 - 2026-11-30

Source tag `erlang/v0.11.0`; Hex publication pending.

- Authorize `model.generate` before each step.

## 0.10.1 - 2026-11-27

Source tag `erlang/v0.10.1`.

### Changed

- Publish the README's scenario tutorials, reference-application status, and
  community links on the Hex page. No public API or wire change.

## 0.10.0 - 2026-11-26

Source tag `erlang/v0.10.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.9.0 - 2026-11-20

Source tag `erlang/v0.9.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.8.2 - 2026-11-18

Source tag `erlang/v0.8.2`; Hex publication follows the release workflow.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.


## 0.8.1 - 2026-11-15

### Changed

- Expanded the registry README with a Get started section and a task-oriented example index.

## 0.8.0 - 2026-11-15

Source tag `erlang/v0.8.0`.

### Added

- Opt-in `require_policy` guard: `run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when a policy is required but no policy hook is
  configured.
- Opt-in `require_tool_scope` guard: `run_agent/3` returns
  `AGENT_INVALID_OPTIONS` when tool scope is required but `allowed_tools` is
  empty.

## 0.7.1 - 2026-11-12

Source tag `erlang/v0.7.1`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
- Native Anthropic Messages and Gemini generateContent model adapters.
- Minimal stdio MCP client with pagination, tool calls, timeouts, and cancellation notifications.

### Changed

- Adapter sources live under `src/adapters/`; public module names are
  unchanged.

## 0.4.0 - 2026-11-02

Source release tag `erlang/v0.4.0`. The Hex package
`praxo_core_erlang==0.4.0` is published from that tag via interactive 2FA OTP.

### Added

- Human-in-the-loop interrupt decisions through `interrupt_on`,
  `on_interrupt_decision`, and `on_interrupt`.
- Approve/edit/reject/respond decisions with `tool.interrupt` events and
  reauthorization of edited arguments.
- API snapshot `api/0.4.0.txt`.

## 0.3.1 - 2026-11-01

Source version `0.3.1`; tag creation is a release step.

### Fixed

- Align `src/praxo_core.app.src` `vsn`, `VERSION`, and `sdk_version()` with the
  published source version.

### Compatibility

- No runtime behavior change from `0.3.0`.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.3.0 - 2026-11-01

Source version `0.3.0`; tag creation is a release step.

### Added

- Cancellation option with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `praxo_sse:parse/1` parser rejecting truncated and half-packet streams.
- Bounded parallel tool execution through spawned processes and
  `max_parallel_tools`.
- API snapshot `api/0.3.0.txt`.

### Compatibility

- New agent option keys are additive.
- The Hex package remains `praxo_core_erlang@0.1.1` until publication.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.2.0 - 2026-11-01

Source release tag `erlang/v0.2.0`. The Hex package remains
`praxo_core_erlang@0.1.1` until publication.

### Added

- Policy hooks and middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.2.0.txt`.

### Compatibility

- New agent option keys are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
