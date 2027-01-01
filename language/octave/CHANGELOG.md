# Changelog

## Unreleased

## 0.24.0 - 2026-12-31

Source tag `octave/v0.24.0`.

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

Source tag `octave/v0.23.0`.

- Add shared read-only execution correlation, including candidate runs, and
  strictly validate policy decisions before tool effects.
- Report incomplete governed close while a runner is active; preserve native
  serial execution and do not equate cancellation with confirmed remote stop.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.
  GNU Octave verification does not establish native MATLAB runtime acceptance.

## 0.22.0 - 2026-12-25

Source tag `octave/v0.22.0`.

- Update `SPEC_VERSION` to `0.4.0` and the staged source version to `0.22.0`
  (Octave Packages publication still remains on the prior release).
- Add public governance/config/delegation entry points in the shared
  `language/matlab-octave-core/+praxo` Core: `contract04_governance`,
  `config04_validate`, `config04_validate_file`, `config04_load`,
  `delegation04_limits`, `delegation04_root`, `delegation04_manager`, and
  `delegation04_trace`.
- Governed Agent path enforces approval snapshot integrity or approved
  original-once on value-typed structs, final reauthorization after middleware
  and HITL edit, policy-backend fail-closed behavior, and complete
  `tool.interrupt`/`tool.call` event ordering. Native tests cover all 11 common
  governance vectors; the Go-only `on-tool-call` seam is explicitly skipped.
- Portable configuration adds strict UTF-8 JSON parsing, exact `0.4.0` contract
  binding, 40-case manifest validation/loading, 8 shared scenarios, MCP
  preflight, owned transport/extension lifecycle with reverse idempotent
  cleanup, and loopback transport-seam MCP framing tests. The experimental
  `0.3.0` loader remains `0.3.0`-only and rejects `0.4.0` documents.
- Governed delegation adds strict explicit limits, frozen scope, inherited
  parent policy, shared root ledger admission/reservation/dispatch/release/
  cancel semantics, real Agent child runs, 17 trace replays, and native serial
  admission boundary tests. No legacy ungoverned `SubagentManager` public symbol
  is exposed; the synchronous `praxo.subagent_run` helper seam remains as
  documented, and governed delegation is available through `delegation04_manager`.
- Intentional changes: present optional MCP mismatches reject; nested
  non-finite JSON numbers reject; delegation budgets are explicit non-negative
  integers and depth/ledger resets are denied. GNU Octave 11.3.0 verification
  covers source tests and isolated `pkg install -nodeps` consumers; native
  MATLAB remains unverified.

## 0.21.0 - 2026-12-23

Source tag `octave/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.20.0 - 2026-12-22

Source tag `octave/v0.20.0`.

- Bound the shared default HTTP transport during byte reads with enforced normal/SSE budgets, a 1 MiB single-line cap, connect/read timeouts, redirect refusal, and incremental SSE line callbacks; without a JVM the default fails before sending and requires an injected transport.

## 0.19.0 - 2026-12-21

Source tag `octave/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `octave/v0.18.0`.

- Add run-scoped execution deadlines, bounded outcome ledger recording, and
  secondary-error retention to the candidate runner.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema `pattern` profile in the
  shared MATLAB/Octave Core, rejecting unsupported syntax and nested or
  ambiguous backtracking structures, and align schema shape validation edge
  cases.
- Deliver OpenAI-compatible, Anthropic, and Gemini SSE delta callbacks
  incrementally on the default Java `HttpURLConnection` transport instead of
  waiting for the full response body, reading the response line by line through
  a UTF-8 Java reader with redirect rejection and bounded reads.

## 0.17.0 - 2026-12-20

Source tag `octave/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `octave/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.15.0 - 2026-12-18

Source tag `octave/v0.15.0`.

- Add bounded default HTTP transport, bound MCP pagination and redact candidate history; runtime tested under GNU Octave only.

## 0.14.0 - 2026-12-13

Source tag `octave/v0.14.0`.

- Resolve experimental portable-config extensions only after native binding in
  the shared MATLAB/Octave module. Octave executes the shared tests; MATLAB
  runtime remains separately unverified.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `octave/v0.13.0`. Releases `SPEC_VERSION` `0.3.0` execution contract.

- Add a shared internal portable-configuration validation test under
  `matlab-octave-core/tests/` and keep the full portable-config test
  (validation plus assembly) in the Octave suite.
- No stable public API or wire contract change.

## 0.12.0 - 2026-12-06

Source tag `octave/v0.12.0`. Releases `SPEC_VERSION` `0.3.0` execution contract
acceptance for the Octave layer. Octave Packages remains `0.9.0`.

- Promote the execution governance and candidate symbols from
  `language/octave/+praxo` into the released API. The local `sdk_version` and
  `spec_version` report `0.12.0` and `0.3.0` when the Octave layer is placed
  over the shared Core.
- Implement EXEC-01 through EXEC-06: effective tool-call history rewrite,
  shared stream/non-stream `modelMiddleware` ordering, complete batch outcome
  observation through `onToolResult`, atomic cancellation/terminal ordering,
  first-primary-error precedence, and completion-delivery failure without an
  opposite `run.failed`.
- Implement ERR-03 effect certainty (`committed`, `no-effect`, `unknown`) and
  OBS-01 bounded metric labels (`code`, `category`, `operation` only).
- Add named native tests in `language/octave/tests/test_candidate.m`, released
  API snapshot `api/0.12.0.txt`, and an isolated packaged consumer check in
  `language/octave/consumer-test.py`. See `CANDIDATE.md` for remaining gaps.

## 0.11.0 - 2026-12-04

Source tag `octave/v0.11.0`; Octave Packages remains `0.9.0`.

- Include the KELIVELA sandbox example. No shared wire change;
  `SPEC_VERSION` remains `0.2.0`.

## 0.10.0 - 2026-11-29

Source tag `octave/v0.10.0`; Octave Packages remains `0.9.0`. GNU Octave
verification does not establish native MATLAB compatibility.

### Compatibility

- Next minor for shared path-policy hardening. When upgrading from `0.9.0`,
  review grants involving junctions, symlinks, or missing descendants: paths
  escaping the allowed root are rejected after filesystem resolution.
  The shared wire contract remains `SPEC_VERSION` `0.2.0`.

### Security

- Resolve existing junctions and dangling links through their real locations
  before containment, including missing-target descendants.

- Resolve policy paths to their real filesystem location, including symlinks
  and dangling links, before containment checks.

## 0.9.0 - 2026-11-26

Source tag `octave/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `octave/v0.8.0`.

### Fixed

- Sort shared API filenames case-insensitively so the `PluginProcess` class
  has the same snapshot position on Windows and Linux. A regression test covers
  both MATLAB and Octave snapshot generators.

### Added

- Representative-chain and advanced-delegation wrappers for the shared
  MATLAB/Octave implementation.

## 0.7.0 - 2026-11-15

Source tag `octave/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `octave/v0.6.0`.

- Add opt-in `agent_options` fields `requirePolicy` and `requireToolScope` with
  `AGENT_INVALID_OPTIONS` guards for a missing `policy` hook or an empty
  `allowedTools` list. Both default to `false` and preserve existing behavior.

## 0.5.0 - 2026-11-13

- Add an OpenTelemetry OTLP/HTTP sink over a caller-supplied transport with an
  explicit data allowlist, deterministic trace and span IDs, and bounded
  `OTEL_HTTP` errors.
- Add a document and function-handle retriever seam with query and limit
  validation.
- Add a synchronous subagent request/result/task seam with terminal states and
  error-code preservation.
