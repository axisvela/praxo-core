# Delphi/Free Pascal Core Release Notes

## Unreleased

- Add native lifecycle-v1 observer hooks and bounded OTLP lifecycle adapter with topology, metrics, strict W3C/links and explicit flush tests.

- Add the native SPEC 0.5.0 execution-correlation profile: typed snapshot, reference, causal-link, and untrusted validation; run/action/attempt, retry, resume, context resolution and projection; strict W3C trace context and bounded observation/envelope/worker/MCP codecs; worker/MCP context adoption; and product reference mappings, with fixture-driven tests.

## 0.24.0 - 2026-12-30

Source tag `delphi/v0.24.0`.

- Remove legacy ungoverned `TPraxoSubagentManager`; migrate tests, examples and documentation to governed `TPraxoContract04Delegation`. Shared `TPraxoSubagentRequest`, `TPraxoSubagentResult`, `TPraxoSubagentTask` and `TPraxoSubagentRunner` DTOs remain.

## 0.23.0 - 2026-12-28

Source tag `delphi/v0.23.0`.

- Add read-only execution correlation, including candidate runner visibility,
  and classify policy hook backend failures before tool effects.
- Transition governed tasks atomically and defer cancellation terminal state
  until runner exit; use bounded waits and close.
- Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.22.0 - 2026-12-25

Source tag `delphi/v0.22.0` (pushed); OPM listing remains `0.15.0` (`0.22.0` OPM zip/json are GitHub release assets).

- Bind `SPEC_VERSION` `0.4.0` with public native governance, portable configuration/MCP and governed delegation entry points.
- Add `praxo_contract04_{json,schema,types,lifecycle,config,delegation}.pas` modules for strict JSON/SHA256, schema validation, config assembly/lifecycle, MCP/extension preflight and governed delegation with shared budgets, inherited policy, frozen scope, immutable depth, cancellation and concurrent admission.
- Update `praxo_runtime.lpk` unit inventory and OPM staging to include the contract04 and portable shared units.
- Fix stale portable-config fixture paths to spec/portable-config.
- Verification: governance common=11, config manifest=40, scenarios=8, delegation traces=17 (46 steps), lifecycle/strictness=8, real Agent delegation=12 incl. concurrent admission admitted=4 denied=20, isolated OPM staged-package artifact consumer with omission negative control, DLL local no-exe harness.

## 0.21.0 - 2026-12-23

Source tag `delphi/v0.21.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.
- Reject HITL approval handlers that mutate the proposed tool call or its arguments after approval; the call fails with `AGENT_APPROVAL_DENIED` and zero tool effects.

## 0.20.0 - 2026-12-22

Source tag `delphi/v0.20.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success.
- Bound default `fphttpclient` transports for model providers, MCP, KELIVELA, Harmovela and OpenTelemetry with 30-second connect/I/O timeouts.
- Add `TimeoutMs` options for provider adapters, Harmovela sink, and OpenTelemetry sink/metrics, map MCP transport timeouts to `MCP_TIMEOUT`, bound MCP cleanup DELETE timeouts, and add default HTTP loopback fixtures for providers, MCP, Harmovela, and OpenTelemetry.

## 0.19.0 - 2026-12-21

Source tag `delphi/v0.19.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.18.0 - 2026-12-21

Source tag `delphi/v0.18.0`.

- Add run-scoped execution deadlines, memory outcome ledger recording, and
  local secondary-error retention for governed runs.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and align malformed schema shape handling.

## 0.17.0 - 2026-12-20

Source tag `delphi/v0.17.0`.

## 0.16.0 - 2026-12-19

Source tag `delphi/v0.16.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.
- Add an optional PII-redacted event sink.

- Replace plugin/MCP exchange worker threads and unbounded joins with
  nonblocking pipe writes and deadline-polled, bounded response reads.
- Keep failed transports inactive, prevent reopening a timed-out MCP
  transport, and include the shared I/O unit in the Lazarus/OPM package.

## 0.15.0 - 2026-12-18

Source tag `delphi/v0.15.0`.

- Rename the Lazarus runtime package and descriptor to `praxo_runtime.lpk` so
  its generated entry no longer shadows the public `praxo_core` source unit.
  Declare `src` in the package compiler search paths and isolate compiled units
  under `lib/$(TargetCPU)-$(TargetOS)`. Pascal unit names and APIs are unchanged;
  Lazarus project package dependencies must use `praxo_runtime`.
- Validate package-name collisions and source search paths, and compile a
  package-style entry from a freshly extracted OPM archive in consumer tests.
  Add a separate actual `lazbuild` and compiled-consumer CI gate. The local FPC
  check does not establish Lazarus IDE installation acceptance.

## 0.14.0 - 2026-12-13

Source tag `delphi/v0.14.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.13.0 - 2026-12-12

Source tag `delphi/v0.13.0`; OPM asset publication follows.

- Add the internal portable-configuration loader with strict JSON parsing,
  schema/semantics validation, declarative extensions, and tool scope.
- No public API or wire contract change; `SPEC_VERSION` remains `0.3.0`.

## 0.12.2 - src Layout Packaging (this release)

Source tag `delphi/v0.12.2`; OPM assets for `0.12.2.0`. Packaging-only change:
the 21 Core units now live in `src/` for convention, with the `.lpk`
`Filename` entries, OPM sample unit path and packaging/consumer tooling updated
accordingly. `examples/` and `Tutorial/` are unchanged. The `.lpk` version is
`0.12.2.0` and declares all 21 units including `praxo_harmovela` and the
governed-execution units. Verified under FPC 3.2.2: native suite, API snapshot,
raw and declared-unit allow/deny consumers, and packaging regressions. OPM
listing and Lazarus IDE installation remain unverified.

## 0.12.1 - Packaging Correction (Source Tag and Release Published)

Prepared before tagging at the bump commit; source tag `delphi/v0.12.1` was
subsequently created on 2026-12-07 and pushed, with a published GitHub
Release. Registry/OPM listing status is separate.
`PraxoSpecVersion` remains `0.3.0`. This is a packaging-only correction;
the Pascal runtime behavior and public API are unchanged from `delphi/v0.12.0`.

- Align source, `VERSION`, API snapshot and `praxo_core.lpk` at `0.12.1`
  (OPM `0.12.1.0`) and declare
  all 21 units, including the seven `praxo_candidate*.pas` units and
  `praxo_execution.pas`, in dependency-consistent order.
- Reject source, `VERSION`, descriptor and generated OPM JSON version drift,
  missing/extra/duplicate units, wrong file counts, and dependency-order drift.
  Include `VERSION` in the ZIP for independent artifact verification.
- Verify packaged allow/deny behavior both from raw sources and from only the
  declared compiled units, without falling back to source discovery. Accept an
  existing artifact path without rebuilding it.
- Narrow generated compatibility metadata to tested FPC 3.2.2. Local evidence is
  Windows i386 only; Lazarus IDE/OPM installation, widgetsets, FPC 3.2.0, other
  targets and commercial Delphi remain unverified.
- Add packaging regression tests and both fresh-build and existing-artifact
  consumer gates to the direct Delphi CI workflow without expanding matrices.

The published `delphi/v0.12.0` ZIP contains all source units but its descriptor
reports `0.11.0` and declares only 13 units. Raw-source allow/deny passes while
declared-only compilation fails. Its tag and release assets must remain
immutable. This separately versioned `0.12.1` packaging patch does not advance
the verified published metadata baseline of `0.11.0` or establish OPM listing
or Lazarus IDE installation. OPM listing publication remains separate from the
published source tag and GitHub Release.

## 0.12.0 - 2026-12-06

Source tag `delphi/v0.12.0`. `PraxoSpecVersion` binds `0.3.0`.

- Release the governed execution surface in `praxo_candidate*.pas` and
  `praxo_execution.pas`: missing-Policy and omitted-scope rejection, explicit
  empty scope, all-registered name snapshots, run-entry revalidation and
  effective-config copies, independent opt-outs, and stable boundary
  classification.
- Add final authorized tool-call history reconciliation for edited or replaced
  ids, names and arguments, including matching tool result ids.
- Add shared model middleware ordering for streaming and non-streaming runs, and
  observe every started batch tool outcome despite an earlier failure.
- Add cancellation and terminal-event ordering, first-primary-failure precedence
  over secondary cleanup/reporting failures, and completion delivery failure
  reporting without an opposite `run.failed`.
- Add `TPraxoExecutionOutcome` state, reason and effect-certainty separation plus
  bounded `code`/`category`/`operation` metric labels.
- Add `tests/execution_behavior_tests.lpr` (EXEC-01 through EXEC-06) and
  `tests/execution_outcome_tests.lpr` (ERR-03 and OBS-01) to the native runner.
- Promote the released `api/0.12.0.txt` snapshot; the legacy permissive
  `PraxoRunAgent` and `PraxoRunAgentSession` path is unchanged.

## 0.11.0 - 2026-12-03

Source tag `delphi/v0.11.0`.

- Add the optional `TPraxoKelivela` sandbox adapter with `fs.read`, `fs.write`,
  `fs.list`, `fs.delete`, and `fs.execute`, a caller-supplied transport, base64
  helpers, and open/attach/close lifecycle handling.

## 0.10.0 - 2026-11-30

Source tag `delphi/v0.10.0`.

- Bound MCP and plugin reads by a maximum frame size.

## 0.9.0 - 2026-11-26

Source tag `delphi/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `delphi/v0.8.0`.

### Added

- `TPraxoPluginProcess` supervises a JSON-Lines plugin child with token
  authentication.
- Deterministic representative-chain example covering MCP, final-argument
  authorization, governed child delegation, OTel/Harmovela events, and an edited
  denial with zero effects.
- Advanced-delegation governance example with six application-level negative
  checks.

## 0.7.0 - 2026-11-15

Source tag `delphi/v0.7.0`.

### Added

- HITL interrupt decisions and session-checkpoint support.


## 0.6.0 - 2026-11-15

Source tag `delphi/v0.6.0`.

### Added

- `PraxoRunAgent` rejects a run with `RequirePolicy = True` when no policy hook
  is configured.
- `PraxoRunAgent` rejects a run with `RequireToolScope = True` when
  `AllowedTools` is empty.
- Both guards are opt-in and default to `False`.

## 0.5.0 - 2026-11-13

Source tag `delphi/v0.5.0`.

### Added

- OpenTelemetry OTLP/HTTP sink over an injected `TPraxoOtelTransport`.
- Retriever document/query/limit seam with `TPraxoDocument` and
  `PraxoRetrieveDocuments`.
- Synchronous subagent delegation seam with `TPraxoSubagentManager`.

## 0.4.0 - 2026-11-12

Source tag `delphi/v0.4.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
