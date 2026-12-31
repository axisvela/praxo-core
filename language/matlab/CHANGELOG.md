# MATLAB Core Release Notes

## Unreleased

## 0.24.0 - 2026-12-31

Source tag `matlab/v0.24.0`.

- Add the shared `+praxo/+correlation` native SPEC `0.5.0` execution
  correlation profile in `language/matlab-octave-core`: snapshot/ref/link
  validation with untrusted handling, `start_run`, `start_action`,
  `start_attempt`, `authorize_retry`, `resume_run`, `add_causal_link`,
  `add_domain_ref`, `resolve_context`, `project`, strict W3C
  traceparent/tracestate validation, observation/envelope/worker/MCP `_meta`
  codecs, worker/MCP context adoption, product mappings, and
  `AGENT_CORRELATION_INVALID`/`AGENT_CORRELATION_CONFLICT` errors.
- Add native GNU Octave verification for all 56 `contract-0.5.0` hand vectors
  and all 24 `cor.json` scenarios; native MATLAB remains unverified. Published
  `0.23.0` API snapshots and `SPEC_VERSION` `0.4.0` bindings are unchanged.
- Exported symbols recorded for the next API bump: `praxo.correlation.`
  `spec_version`, `validate`, `validate_snapshot`, `validate_ref`,
  `validate_link`, `project_ref`, `project`, `canonical_json`, `node_to_value`,
  `error_code`, `invalid`, `conflict`, `internal`, `start_run`, `start_action`,
  `start_attempt`, `authorize_retry`, `resume_run`, `add_causal_link`,
  `add_domain_ref`, `resolve_context`, `validate_traceparent`,
  `format_traceparent`, `validate_tracestate`, `encode_observation`,
  `decode_observation`, `encode_envelope`, `decode_envelope`, `encode_worker`,
  `decode_worker`, `encode_mcp_meta`, `decode_mcp_meta`, `adopt_context`,
  `adopt_worker_context`, `adopt_mcp_context`, `map_ref`,
  `map_nomivela_evidence`, `map_eidovela_context`, `map_symbivela_record`,
  `map_rheovela_record`, `map_aegivela_record`, `map_harmovela_envelope`,
  `map_ontovela_assertion`, `map_ontovela_effect`, `map_kelivela_record`.

## 0.23.0 - 2026-12-28

Source tag `matlab/v0.23.0`.

- Add shared read-only execution correlation, including candidate runs, and
  strictly validate policy decisions before tool effects.
- Report incomplete governed close while a runner is active; preserve native
  serial execution and do not equate cancellation with confirmed remote stop.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.
  Shared runtime checks use GNU Octave; native MATLAB remains unverified.

## 0.22.0 - 2026-12-25

Source tag `matlab/v0.22.0`.

- Update `SPEC_VERSION` to `0.4.0` and the staged source version to `0.22.0`
  (registry and File Exchange publication still remain on the prior release).
- Add public governance/config/delegation entry points in the shared
  `language/matlab-octave-core/+praxo` Core: `contract04_governance`,
  `config04_validate`, `config04_validate_file`, `config04_load`,
  `delegation04_limits`, `delegation04_root`, `delegation04_manager`, and
  `delegation04_trace`.
- Governed Agent path now enforces approval snapshot integrity (or approved
  original-once on value-typed structs), final authorization after middleware
  and HITL edit, policy-backend fail-closed behavior, and consistent
  `tool.call` event/history identity. Native tests cover all 11 common
  governance vectors; the Go-only `on-tool-call` seam is reported unsupported.
- Portable configuration adds strict UTF-8 JSON parsing, active `0.4.0`
  contract binding, 40-case manifest coverage, 8 shared scenarios, MCP
  binding preflight, owned transport/extension lifecycle with reverse cleanup,
  and caller-supplied loopback MCP framing tests. The experimental `0.3.0`
  loader remains `0.3.0`-only and rejects `0.4.0` documents.
- Governed delegation adds strict explicit root limits, frozen delegable scope,
  inherited parent policy, shared root ledger reservations/dispatch/cancel,
  real Agent child runs, 17 trace replays, and native serial admission tests.
  No legacy ungoverned `SubagentManager` public symbol is exposed; the
  synchronous `praxo.subagent_run` helper seam remains as documented, and
  governed delegation is available through `delegation04_manager`.
- Intentional changes: present optional MCP binding mismatches reject rather
  than skip; nested non-finite JSON numbers reject; delegation limits are
  explicit integers and depth is immutable from trusted parent handles.
- Evidence: GNU Octave 11.3.0 native tests and isolated packaged consumers;
  native MATLAB runtime and `.mltbx` installation remain unverified.

## 0.21.0 - 2026-12-23

Source tag `matlab/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.20.0 - 2026-12-22

Source tag `matlab/v0.20.0`.

- Bound the shared default HTTP transport during byte reads with enforced normal/SSE budgets, a 1 MiB single-line cap, connect/read timeouts, redirect refusal, and incremental SSE line callbacks; without a JVM the default fails before sending and requires an injected transport. Native MATLAB runtime verification remains pending.

## 0.19.0 - 2026-12-21

Source tag `matlab/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `matlab/v0.18.0`.

- Add run-scoped execution deadlines, bounded outcome ledger recording, and
  secondary-error retention to the candidate runner.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema `pattern` profile in the
  shared MATLAB/Octave Core, rejecting unsupported syntax and nested or
  ambiguous backtracking structures, and align schema shape validation edge
  cases. Shared tests run under GNU Octave; MATLAB runtime remains unverified.
- Use the shared Java `HttpURLConnection` default transport when a JVM is
  available, providing redirect rejection, bounded interruptible reads, and
  incremental SSE delta callbacks; `webwrite` remains the no-JVM fallback.

## 0.17.0 - 2026-12-20

Source tag `matlab/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `matlab/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.15.0 - 2026-12-18

Source tag `matlab/v0.15.0`.

- Add bounded default HTTP transport and shared hardening aligned with GNU Octave; MATLAB runtime remains unverified.

## 0.14.0 - 2026-12-13

Source tag `matlab/v0.14.0`.

- Resolve experimental portable-config extensions only after native binding in
  the shared MATLAB/Octave module. Octave executes the shared tests; MATLAB
  runtime remains separately unverified.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `matlab/v0.13.0`; File Exchange remains `0.10.0`.

- Add a shared internal portable-configuration validation test under
  `matlab-octave-core/tests/`; the MATLAB runner exercises it through the Octave
  compatibility runtime. The Octave-only `load` assembly path and native MATLAB
  runtime remain unverified.
- No stable public API or wire contract change.

## 0.12.0 - 2026-12-06

Source tag `matlab/v0.12.0`; File Exchange remains `0.10.0`. Binds the released
execution contract `SPEC_VERSION` `0.3.0`; no shared wire change.

### Added

- Release the governed entry point as `praxo.candidate_options`,
  `praxo.candidate_all_registered_tools`, `praxo.candidate_run`,
  `praxo.candidate_runner`, `praxo.candidate_classify`, `praxo.candidate_project`
  and `praxo.candidate_error`. Missing Policy rejects with `AGENT_POLICY_REQUIRED`
  and an omitted tool scope rejects with `AGENT_TOOL_SCOPE_REQUIRED` unless the
  matching independent explicit opt-out is set; explicit empty scope allows zero
  tools. All-registered scope snapshots names at assembly and run entry
  revalidates and copies the effective configuration.
- Add tool middleware and final authorized call-history reconciliation (EXEC-01)
  and model middleware shared by streaming and non-streaming calls (EXEC-02).
- Observe every started batch outcome through `onToolResult` while keeping the
  first tool error primary (EXEC-03, EXEC-05).
- Add atomic cancellation and terminal ordering with exactly one terminal event
  (EXEC-04) and separate completion-delivery failure from the run outcome
  (EXEC-06).
- Add `praxo.candidate_outcome` with explicit effect certainty `committed`,
  `no-effect` or `unknown` and `retryAuthorized` that is never inferred from a
  code (ERR-03), plus `praxo.candidate_metric_labels` limited to `code`,
  `category` and `operation` (OBS-01).
- Add a finite error classifier with allowlisted `code`/`category`/`operation`
  projection for `run.failed`. Native causes stay local, trusted framework
  identities are preserved, and unsupported streaming is distinct from stream
  delivery failure.
- Promote `api/0.12.0.txt` to the released API snapshot including the governed
  symbols; `api/candidate-0.12.0.txt` remains coherent at the same source
  version. Named native tests cover EXEC-01 through EXEC-06, ERR-03 and OBS-01.
  `tests/package_consumer.py` builds and runs an isolated staged-package
  governance allow/deny consumer with no checkout load path. Runtime verification
  uses GNU Octave 11.3.0; native MATLAB and `.mltbx` verification remain pending.

### Compatibility

- Adopting the governed `praxo.candidate_*` entry is explicit and can introduce
  earlier rejections than the permissive `praxo.agent_run` path. The legacy path
  keeps its error identities and permissive defaults.

## 0.11.0 - 2026-12-04

Source tag `matlab/v0.11.0`; File Exchange remains `0.10.0`.

- Include the KELIVELA sandbox example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-29

Source tag `matlab/v0.10.0`; MATLAB File Exchange publishes `0.10.0`. Native
MATLAB execution remains unverified; shared-runtime verification uses GNU
Octave only.

### Compatibility

- Next minor for shared path-policy hardening. When upgrading from source
  `0.9.0`, review grants involving junctions, symlinks, or missing descendants:
  paths escaping the allowed root are rejected after filesystem resolution.
  The shared wire contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Resolve existing junctions and dangling links through their real locations
  before containment, including missing-target descendants.

- Resolve policy paths to their real filesystem location, including symlinks
  and dangling links, before containment checks.

## 0.9.0 - 2026-11-26

Source tag `matlab/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `matlab/v0.8.0`.

### Added

- Shared representative-chain and advanced-delegation examples, validated under
  GNU Octave; native MATLAB runtime remains unverified.

## 0.7.0 - 2026-11-15

Source tag `matlab/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `matlab/v0.6.0`.

### Added

- Opt-in `agent_options` fields `requirePolicy` and `requireToolScope` with
  `AGENT_INVALID_OPTIONS` guards for a missing `policy` hook or an empty
  `allowedTools` list. Both default to `false` and preserve existing behavior.

## 0.5.0 - 2026-11-13

Source tag `matlab/v0.5.0`.

### Added

- Transport-seam OpenTelemetry OTLP/HTTP sink `praxo.otel_sink` and
  `praxo.otel_emit` with allowlisted event data, deterministic trace and span
  IDs, and bounded `OTEL_HTTP` errors.
- Document retriever seam with `praxo.document` and
  `praxo.retrieve_documents`; negative limits raise `RETRIEVER_INVALID`.
- Synchronous subagent delegation seam with `praxo.subagent_request`,
  `praxo.subagent_result`, `praxo.subagent_task`, and `praxo.subagent_run`;
  invalid parent session or agent IDs raise `SUBAGENT_INVALID`.

## 0.4.0 - 2026-11-12

Source tag `matlab/v0.4.0`.

### Added

- Transport-seam MCP client with `praxo.mcp_client`, `praxo.mcp_list_tools`,
  `praxo.mcp_call_tool`, and `praxo.mcp_close`.
