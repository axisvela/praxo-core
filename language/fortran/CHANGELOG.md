# Fortran Core Release Notes

## Unreleased

- Add lifecycle-v1 observer hooks and OTLP lifecycle adapter with bounded queue, W3C propagation, metrics and lifecycle suite; remove unused correlation helper warnings.

## 0.25.0 - 2026-12-31

Source tag `fortran/v0.25.0`.

- Extract lexical path-grant containment into a dedicated `path_allowed`
  check and test allowed, root, and read/write grant boundaries.

## 0.24.0 - 2026-12-28

Source tag `fortran/v0.24.0`.

- Add read-only execution correlation and cover candidate runner visibility.
- Classify policy backend failures at `policy.authorize` before tool effects.
- Defer governed cancellation until runner exit and preserve native serial
  execution. Keep SPEC `0.4.0`; the proposed `0.5.0` profile is not activated.

## 0.23.0 - 2026-12-26

Source tag `fortran/v0.23.0` (pushed; source-only, not published to package registries).

- Declare primary `PRAXO_SPEC_VERSION` (`praxo_types`) as `0.4.0` and `PRAXO_SDK_VERSION` as `0.23.0`; conformance vectors resolve active catalog `0.4.0` (`spec/vectors`, 65 vectors in 11 groups).
- Add SPEC 0.4.0 governance on `run_agent`: re-authorize after `before_tool` middleware and HITL edit, enforce approval integrity, propagate policy reason/message including `POLICY_ERROR` fail-closed backend errors, and pass all 11 `governance.json` common vectors (Go-only `on-tool-call` seam skipped with recorded reason).
- Add SPEC 0.4.0 portable configuration and host-bound MCP assembly (`praxo_contract04_config*` modules): strict JSON/schema/semantic validation, preflight resolution, owned/borrowed lifecycle and bounded rollback preserving primary errors, revision pinning, 40-case `config-manifest.json` and 8 `configuration.json` scenarios, and `contract04_legacy_030_load` accepting `0.3.0` while rejecting `0.4.0`.
- Add SPEC 0.4.0 governed delegation (`praxo_contract04_delegation*` modules): 17 `delegation.json` traces, reservation boundaries, shared budgets, depth/scope immutability, mandatory inherited parent policies, frozen tool snapshots via new `registry%snapshot`/`registry_snapshot`, and real-Agent child/descendant runs with documented serial admission.
- Split contract04 runtime modules by responsibility (all under 500 lines), add `api/0.23.0.txt`, wire `spec04-tests` into `run-tests.py` and artifact consumer into `fortran-conformance` CI.
- Keep legacy candidate target `0.3.0` and legacy config loader `0.3.0` isolation intact.

## 0.22.0 - 2026-12-21

Source tag `fortran/v0.22.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.21.0 - 2026-12-21

Source tag `fortran/v0.21.0`.

- Add execution deadlines, bounded outcome ledgers, and local secondary-error retention for agent runs.

- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the praxo-re2-portable-v1 JSON Schema pattern profile before
  invoking RE2, rejecting unsupported syntax and pathological quantified
  structures explicitly, and tighten malformed schema shape rejection.

## 0.20.0 - 2026-12-20

Source tag `fortran/v0.20.0`.

- Add `openai_chunk_callback` and `openai_chunk_transport` with
  `openai_compatible%chunk_transport` for interruptible chunked SSE delivery
  and incremental delta callbacks while retaining final response reassembly.

## 0.19.0 - 2026-12-20

Source tag `fortran/v0.19.0`.

## 0.18.0 - 2026-12-19

Source tag `fortran/v0.18.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

## 0.17.0 - 2026-12-18

Source tag `fortran/v0.17.0`.

- Harden plugin-host cleanup, MCP input and response bounds, JSON/Schema handling, and path-policy authorization.

## 0.16.0 - 2026-12-12

Source tag `fortran/v0.16.0`. Declares `SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration module in the test tree
  with strict duplicate-key detection, schema and semantics validation,
  declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.15.0 - 2026-12-06

Source tag `fortran/v0.15.0`. Declares `SPEC_VERSION` 0.3.0 and promotes the
execution surface into the released API snapshot `api/0.15.0.txt` (the opt-in
`praxo_candidate.f90` runner remains outside the released declaration inventory;
its classification module is now part of the released API).

- Add `praxo_execution` with bounded classification primitives: `execution_outcome`
  effect certainty (`committed`/`no-effect`/`unknown`, never inferred from a code),
  primary/secondary `execution_ledger`, atomic `execution_terminal`, bounded
  `execution_metric` labels, effective history rewrite, and scope name helpers.
- Add `praxo_execution_run` (`execution_run`) as the released 0.3.0 entry. It
  validates required Policy and scope, snapshots all-registered names, freezes the
  effective options, runs the model through one declared wrapper chain in both
  stream and non-stream modes (EXEC-02), rewrites conversation history to the final
  authorized calls (EXEC-01), observes every started batch outcome despite an
  earlier failure (EXEC-03), commits a single terminal event with pre-commit
  cancellation precedence (EXEC-04), keeps the first primary error over secondary
  cleanup/reporting failures (EXEC-05), and reports completion delivery separately
  without emitting an opposite terminal event after acceptance (EXEC-06).
- Add `praxo_execution` ERR-03 effect-certainty and OBS-01 bounded metric-label
  evidence: only `code`, `category` and `operation` are valid metric labels; run
  ids, messages, tool names, URLs and arguments are rejected.
- Add `tests/execution.f90` (`execution-tests`) with named EXEC-01 through EXEC-06,
  ERR-03 and OBS-01 checks. Bump `VERSION` to 0.15.0.
- BLOCKED (structural limits, not faked): the legacy `run_agent` loop keeps its
  0.2.0 permissive history and model dispatch, so EXEC-01 through EXEC-06 are
  proven only through the released `execution_run` entry, not the legacy loop.
  `sdk_error` still has no trusted native cause chain, event sinks and Policy
  callbacks have no error channel, and the registry exposes no tool getter, so
  provider-stream/sink/middleware failures remain classification-only and scope
  cannot filter the advertised spec list. Post-commit sink delivery failure cannot
  be observed because `event_sink%emit` cannot raise; EXEC-06 covers completion
  deliver hooks that can. No execution deadline mapping is added.
- Add `consumer_test.py` isolated packaged allow/deny consumer evidence (builds a
  static archive and module set outside the source tree, then compiles and runs
  allow and Policy-deny scenarios).

## Unreleased candidate - 0.15.0

Superseded by the 0.15.0 release above.

- Add an opt-in candidate entry (`praxo_candidate`, `praxo_candidate_errors`)
  toward execution contract 0.3.0 with required Policy and scope validation,
  independent explicit opt-outs, assembly-time all-registered name snapshots,
  run-entry revalidation and effective-configuration copying.
- Add a finite boundary classification table with stable code/category/operation
  projection, local cause retention, multi-operation context handling, and
  distinct unsupported-streaming, provider-stream and delivery failures.
- Add native regressions in `tests/candidate.f90`, `CANDIDATE.md`,
  `CANDIDATE_VERSION`, and the additive `api/candidate-0.15.0.txt` snapshot.

## 0.14.0 - 2026-12-03

Source tag `fortran/v0.14.0`.

- Add the optional KELIVELA sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport,
  base64 helpers, and open/attach/close lifecycle handling.

## 0.13.0 - 2026-11-30

Source tag `fortran/v0.13.0`.

- Bound plugin bridge buffer reads by the C-provided length and free error
  buffers; agent runtime fixes from the SDK audit.

## 0.12.0 - 2026-11-26

Source tag `fortran/v0.12.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.11.0 - 2026-11-20

Source tag `fortran/v0.11.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.10.0 - 2026-11-15

Source tag `fortran/v0.10.0`.

### Added

- Transport-seam Anthropic Messages and Gemini generateContent model adapters.
- Opt-in `agent_options` fields `require_policy` and `require_tool_scope` with
  `AGENT_INVALID_OPTIONS` guards for a missing policy hook or an empty allowed
  tool list. Both default to `.false.` and preserve existing behavior.

## 0.9.0 - 2026-11-13

Source release tag `fortran/v0.9.0`. This is not a package-registry release.

### Added

- OpenTelemetry OTLP/HTTP event sink over a caller-supplied transport.
- Document retriever seam (`document`, `retriever`, `retrieve_documents`).
- Synchronous subagent seam (`subagent_run`); no asynchronous manager.

## 0.8.0 - 2026-11-13

Source release tag `fortran/v0.8.0`. This is not a package-registry release.

### Added

- Transport-seam MCP client with initialize, paginated tool listing,
  duplicate-tool and repeated-cursor rejection, tool calls, and close.

## 0.6.0 - 2026-11-02

Source release tag `fortran/v0.6.0`. This is not a package-registry release.

### Added

- Human-in-the-loop interrupt decisions through `agent_options` interrupt
  fields and an `on_interrupt` procedure pointer.
- Approve/edit/reject/respond decisions with `tool.interrupt` events and
  reauthorization of edited arguments. HITL runs use the sequential tool path.
- API snapshot `api/0.6.0.txt`.

## 0.5.0 - 2026-11-01

Source version `0.5.0`; tag creation is a release step.

### Added

- Cancellation callback with model/tool cancellation cleanup.
- Stream parts and `on_stream` callbacks; stream errors fail closed.
- Native `praxo_sse` parser rejecting truncated and half-packet streams.
- Caller-provided `parallel` batch callback for bounded parallel tool dispatch.
- API snapshot `api/0.5.0.txt`.

### Compatibility

- New `agent_options` components are additive.
- Parallel tool execution is delegated to the caller's batch callback; the
  native test verifies batch size and ordered results.
- The Core contract remains `SPEC_VERSION` `0.2.0`.

## 0.4.0 - 2026-11-01

Source release tag `fortran/v0.4.0`.

### Added

- Middleware hooks for before-run, after-run, and before-tool.
- Final tool-name allowlist checks and reauthorization of middleware changes.
- Lifecycle cleanup for startup failures, after-run continuation, and fail-closed
  cleanup errors.
- API snapshot `api/0.4.0.txt`.

### Compatibility

- New `agent_options` components are additive.
- Cancellation, streaming, SSE, parallel tools, and run-state isolation remain
  unsupported.
- The Core contract remains `SPEC_VERSION` `0.2.0`.
