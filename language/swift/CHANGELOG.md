# Swift Core Release Notes

## Unreleased

- Add lifecycle-v1 OTLP XCTest coverage to the Windows contract runner.
  Observe tool actions across authorization and execution, including denied
  tools without attempts.
- Add the native SPEC 0.5.0 execution-correlation profile: typed snapshot, reference, causal-link, and untrusted validation; run/action/attempt, retry, resume, context resolution and projection; strict W3C trace context and bounded observation/envelope/worker/MCP codecs; worker/MCP context adoption; and product reference mappings, with fixture-driven tests.

## 0.25.0 - 2026-12-30

Source tag `swift/v0.25.0`.

- Remove the legacy ungoverned `SubagentManager`; migrate tests, examples and documentation to governed `Contract04Delegation`. Shared `SubagentRequest`, `SubagentResult`, `SubagentTask` and `SubagentRunner` DTOs remain.

## 0.24.0 - 2026-12-28

Source tag `swift/v0.24.0`.

- Add read-only execution correlation, including candidate runner visibility.
- Align governed delegation cancellation lifecycle; cancel is not confirmation
  that entered work or remote effects stopped.
- Cover candidate policy failures with zero unauthorized tool effects.
  Keep SPEC `0.4.0`; the proposed `0.5.0` correlation profile is not activated.

## 0.23.0 - 2026-12-26

Source tag `swift/v0.23.0` (pushed; Swift Package Index records `0.23.0`).
Releases execution contract `SPEC_VERSION` `0.4.0`.

- Add public SPEC 0.4.0 governance on the governed `CandidateRunner` path:
  private approval-time target/argument snapshots, fail-closed approval
  mutation integrity, final tool/argument reauthorization after middleware and
  HITL edits, and fail-closed policy backend errors, with all 11 common
  `governance.json` vectors run on real public agent paths and the Go-only
  `on-tool-call` seam explicitly skipped.
- Add public portable configuration and MCP lifecycle modules:
  `Contract04Config`, `Contract04Bindings`, `Contract04McpPlan`,
  `Contract04McpServerBinding`, `Contract04ExtensionInstaller`,
  `Contract04AssemblyHandle`, and `Contract04ConfigSchema` provide bounded
  strict UTF-8 JSON, schema/semantics diagnostics, exact 0.4.0 contract matching,
  host-bound binding preflight, owned/borrowed MCP and extension lifecycle
  cleanup with timeout bounds, frozen tool identity snapshots and revision
  pinning across the 8 shared scenarios and 40 isolated manifest cases.
- Add public governed delegation modules: `Contract04Delegation`,
  `Contract04Parent`, `Contract04Reservation`, `Contract04Task` and
  `Contract04TaskResult` provide immutable root scope/depth/policy inheritance,
  one shared atomic budget ledger, reservation release before dispatch,
  no-refund after started/failed dispatch, queued and in-flight cancellation,
  real `CandidateRunner` child execution, and native-thread concurrent admission
  across the 17 `delegation.json` traces and Agent cases.
- Keep legacy `0.3.0` loader isolation: `PortableSharedConfig` still accepts
  `0.3.0` documents and rejects `0.4.0` documents before binding/model
  resolution; `Candidate.targetSpecVersion` remains `0.3.0`.
- Add `PraxoCoreVersion`/`PraxoSpecVersion`, update conformance to
  `SPEC_VERSION` `0.4.0`, and publish `api/0.23.0.txt`.

## 0.22.0 - 2026-12-23

Source tag `swift/v0.22.0`.

- Add optional `mcpServers` declaration validation and host-bound binding resolution to the experimental portable-configuration loader, including required/optional server skip behavior.

## 0.21.0 - 2026-12-22

Source tag `swift/v0.21.0`.

- Reject empty non-2xx MCP Streamable HTTP responses before returning success.
- Classify default URLSession transport failures with adapter error codes and cover redirect refusal, response limits, and timeouts with loopback tests.

## 0.20.0 - 2026-12-21

Source tag `swift/v0.20.0`.

- Bound redacted event sinks to fail closed on excessive nesting, visited values, or UTF-8 string size while preserving the original event.
- Omit OpenTelemetry session and run correlation identifiers by default and add explicit opt-in.
- Project OpenTelemetry execution failures with bounded `code`, `category`, and `operation` labels, validated before transport.

## 0.19.0 - 2026-12-21

Source tag `swift/v0.19.0`.

- Enforce the `praxo-re2-portable-v1` JSON Schema pattern profile with
  structural backtracking guards, rejecting unsupported syntax and pathological
  quantifier or nesting structures, and reject malformed schema shapes.
- Emit the typed `values` cancellation projection (`status: cancelled`,
  `reason: AGENT_CANCELLED`) before `run.failed`, preserving the cancellation
  error when stream delivery fails.
- Add execution deadlines with run-scoped propagation and outcome ledgers, and
  retain cleanup, ledger, and reporting failures as local secondary errors.

## 0.18.0 - 2026-12-20

Source tag `swift/v0.18.0`.

## 0.17.0 - 2026-12-19

Source tag `swift/v0.17.0`.

- Align JSON Schema subset validation beyond the shared vectors.
- Expose the tool SpecProvider contract and registry spec metadata.

## 0.16.0 - 2026-12-18

Source tag `swift/v0.16.0`.

- Reject redirects, synchronize plugin reads, run plugin/MCP process groups, and bound URLSession/MCP HTTP responses.
- Add PII redacted event sink and align default redaction rules.

## 0.15.0 - 2026-12-13

Source tag `swift/v0.15.0`.

- Preflight experimental portable-config extensions before installing them, and
  add optional failure cleanup for already activated values. Cleanup errors do
  not replace the primary diagnostic; final teardown remains host-owned.
- No stable API or active wire contract change.

## 0.14.0 - 2026-12-12

Source tag `swift/v0.14.0`. Releases execution contract `SPEC_VERSION` 0.3.0.

- Add an internal experimental portable-configuration loader under
  `Sources/PraxoCore/Experimental/` with strict duplicate-key scanning, schema
  and semantics validation, declarative extensions, and tool scope.
- No stable public API or wire contract change.

## 0.13.0 - 2026-12-06

Source tag `swift/v0.13.0`. Releases execution contract `SPEC_VERSION` 0.3.0.
The SPM mirror is tagged `0.13.0`.

- Release `CandidateOptions`, `CandidateRunner`, `ExecutionFailure`,
  `ExecutionErrorClassifier`, `ExecutionOutcome`, `EffectEvidence`,
  `EffectCertainty`, and `ExecutionMetricLabels` as part of the 0.13.0 API. The
  `agent.Agent` path remains the legacy permissive compatibility path.
- Rewrite recorded assistant tool calls to the final authorized name/id/arguments
  and pair tool results by the effective id (EXEC-01).
- Apply the declared `modelMiddleware` ordering to both streaming and
  non-streaming calls (EXEC-02).
- Execute and observe every started batch outcome, keeping the first error
  primary (EXEC-03).
- Add `cancellation` with pre-commit checks and a single terminal event; an
  accepted pre-commit cancellation cannot be lost and a committed completion is
  not overwritten (EXEC-04).
- Preserve the first primary error across secondary `afterRun` cleanup and
  reporting failures (EXEC-05).
- Report a `run.completed` delivery failure as `SINK_DELIVERY_FAILED` without
  emitting an opposite `run.failed` (EXEC-06).
- Add `ExecutionFailure.outcome`/`metricLabels`, `ExecutionOutcome`,
  `EffectEvidence`, `EffectCertainty`, and `ExecutionMetricLabels` so execution
  state, reason, and effect certainty stay independent (ERR-03) and metric
  labels are bounded to `code`, `category`, and `operation` (OBS-01).
- Add named `ExecutionContractTests` regressions and include the released API in
  the default `api/0.13.0.txt` snapshot.
- Add an isolated SPM packaged consumer at `examples/packaged-consumer` with
  governed allow and deny scenarios.

## 0.12.0 - 2026-12-03

Source tag `swift/v0.12.0`.

- Add the optional `KelivelaConfig`, `KelivelaSession`, and sandbox-backed
  `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute` tools over the
  caller-supplied `ProviderTransport` seam.
- Fix the `PluginProcessHost.maxFrameBytes` references that blocked Swift
  typechecking.

## 0.11.0 - 2026-11-30

Source tag `swift/v0.11.0`.

- Bound plugin-process writes by the invocation deadline and drain stderr
  continuously with a fixed retention cap.

## 0.10.0 - 2026-11-29

Source tag `swift/v0.10.0`.

### Security

- Fail closed when resolution budget is exhausted, keep parent segments until
  links are resolved, and reject empty grant roots.

- Resolve policy paths through symlinks and the nearest existing ancestor, and
  stop lowercasing paths on case-sensitive filesystems.
- Fail conformance when a required vector group is missing or empty, and when
  an unknown group is present without a runner.

## 0.9.0 - 2026-11-26

Source tag `swift/v0.9.0`.

- Minor release for AI-native reference applications, scenario tutorials, and the Go examples layout refresh.

## 0.8.0 - 2026-11-20

Source tag `swift/v0.8.0`.

### Added

- Process plugin host and provider streaming updates.

## 0.7.1 - 2026-11-18

Source tag `swift/v0.7.1`; the split repository publishes plain `0.7.1`.

### Added

- Representative-chain, advanced-delegation, and the expanded task-oriented
  example index, including MCP, OTel/Harmovela, and governance checks.
- Registry README links for the current example set.

### Compatibility

- No public API or wire change; `SPEC_VERSION` remains `0.2.0`.

## 0.7.0 - 2026-11-15

Source tag `swift/v0.7.0`.

### Added

- HITL interrupt decisions via `AgentOptions.interruptOn`,
  `onInterruptDecision`, and `onInterrupt`, with approve, edit, reject, and
  respond actions.
- `AgentOptions.middleware` provides tool middleware that runs before the
  interrupt check.

## 0.6.0 - 2026-11-15

Source tag `swift/v0.6.0`.

### Added

- `AgentOptions.requirePolicy` rejects `Agent` construction when no policy hook
  is configured.
- `AgentOptions.requireToolScope` rejects `Agent` construction when
  `allowedTools` is empty.
- Both guards are opt-in and default to `false`.

## 0.5.0 - 2026-11-13

Source tag `swift/v0.5.0`.

### Added

- OpenTelemetry OTLP/HTTP sink over an injected `OtelTransport`.
- Retriever document/query/limit seam with `FuncRetriever`.
- Synchronous subagent delegation seam with `SubagentManager`.

## 0.4.0 - 2026-11-12

Source tag `swift/v0.4.0`.

### Added

- MCP Streamable HTTP (2025-03-26) transport and client support.
