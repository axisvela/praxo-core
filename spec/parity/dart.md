# Dart Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source `0.23.0` (source tag `dart/v0.23.0`, source tag not created yet; staged in source metadata)
provides the core loop and `0.4.0` execution contract.
The Core passes all eleven vector groups, its core and execution tests, its
public API snapshot, and an isolated packaged consumer. `partial` marks a
surface that covers the vector behavior and common path but not every optional
Go hook or provider adapter. `n/a` marks a Go surface with no Dart equivalent
claim.

| Go symbol | Dart symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
| `tool.SpecProvider` | `SpecProvider` | parity | P1 |
| `tool.Registry` | `Registry` | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.Sink` | `EventSink` | parity | P1 |
| `policy.Decision` | `Decision` | parity | P1 |
| `policy.PathChecker` | `PathChecker` | parity | P1 |
| `memory.Store` | `MemoryStore` | parity | P1 |
| `memory.Record` | `MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimateTokens` | parity | P1 |
| `agent.Agent` | `Agent` | parity | P1 |
| `agent.Options` | `AgentOptions` | parity | P1 |
| `agent.New` | `Agent` | parity | P1 |
| `agent/stream.StreamPart` | `streamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `ToolCallParser.parse` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `ToolCallParser.stripMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `ToolCallParser.parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `validate` | partial | P1 |
| `plugin.ParseManifest` | `parseManifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `fallbackModel` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PiiRedactor` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `interruptApprove` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `CandidateOptions.scope` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `CandidateOptions.allowWithoutPolicy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `CandidateOptions.allRegisteredTools()` / `Contract04Config.assemble` (assembly-time identity snapshot) | parity | P2 |
| `agent.Agent.Run` | `CandidateRunner.run` (revalidated, frozen effective configuration) | parity | P2 |

Released execution acceptance (not additional Go symbols):

- GOV4-01..03: `Agent.run`, `AgentOptions.prepareTool` and explicit HITL decisions
  preserve final authorization and approval integrity. Active 11 common vectors
  run against public Agents; the Go-only `on-tool-call` seam is skipped, not passed.
- CONFIG4-01..04 / MCP4-01..03: public `Contract04Config.assemble` / `load`,
  `Contract04Bindings`, `Contract04Diagnostic`, `Contract04ConfigException`,
  `Contract04ParseResult`, `Contract04ModelHints`, `Contract04McpServerBinding`,
  `Contract04McpPlan`, `Contract04McpAbsentException`, `Contract04ExtensionPlan`,
  `Contract04ExtensionInstaller`, `Contract04PartialResourceException`,
  `Contract04AssemblyHandle` and `Contract04AssemblyReport` cover strict native
  assembly, trusted binding preflight, frozen identities, revision ownership,
  absent-only optional skips, bounded rollback and release.
- DELEG4-01..06: `Contract04Delegation`, opaque `Contract04Parent`,
  `Contract04Admission`, `Contract04Reservation`, `Contract04ReservationResult`,
  `Contract04Task` and `Contract04TaskResult` implement native admission,
  reservation/dispatch/release/cancel, root ledger, depth, inherited policy,
  bounded queue and real Agent execution (`Contract04AgentExecution.runAgent`).
- Runtime `SPEC_VERSION` / `praxoCoreVersion` identify contract `0.4.0` and source
  `0.21.0`. `StdioMcpTransport.processId` exposes process ownership evidence;
  close waits boundedly for child termination.
- Evidence: `language/dart/test/spec04.dart` runs 11 common governance vectors,
  40 config manifest inputs, 8 config scenarios, 17 native delegation traces,
  real Agent and async admission tests, lifecycle and real stdio/HTTP MCP checks.
  `language/dart/test/run_spec04_artifact_consumer.py` installs an isolated source
  archive with fixtures and runs the same suite plus omission and restoration.
  Windows Dart 3.13.7 only; Linux/macOS and other Dart versions remain unverified.
- Legacy `tool/portable_config.dart` remains exact `0.3.0` and rejects `0.4.0`;
  the historical candidate entry retains its `0.3.0` binding and generic
  legacy `SubagentManager` was removed on 2026-12-30; governed `Contract04Delegation` remains. MCP tool initiation is synchronous
  with host-awaited asynchronous replies; no asynchronous Agent-loop claim.
  Root accounting is single-isolate, not cross-isolate or distributed.
- Artifact validation interprets source using the existing `dart.exe`, without
  generating executables. AOT and Go test-binary parity checks are
  `blocked_by_user_no_exe`; local static parity checks do not replace central
  Go parity validation.

- EXEC-01 effective call history: `CandidateRunner.run` rewrites recorded
  `toolCalls` to the final authorized ids, names and arguments and pairs results
  by final id. HITL and middleware edits do not mutate the original proposal.
- EXEC-02 model middleware ordering: `CandidateOptions.modelMiddleware` applies
  one declared chain to both streaming and non-streaming calls.
- EXEC-03 batch outcome observation: `CandidateOptions.onToolResult` plus
  `maxParallelTools` attempt every started entry and keep the first error primary.
- EXEC-04 cancellation/terminal ordering: `CandidateOptions.cancellation` is
  checked before terminal commit, pre-commit cancellation prevents completion,
  and exactly one terminal event is delivered.
- EXEC-05 primary error precedence: `CandidateRunner.run` keeps the first primary
  error through cleanup and sink reporting failures.
- EXEC-06 completion delivery: `CandidateRunner.run` reports
  `SINK_DELIVERY_FAILED` without emitting an opposite terminal event or claiming
  rollback.
- ERR-03 effect certainty: `effects` and `outcome` keep execution state, reason
  code and effect certainty independent. No code proves zero effects or
  authorizes retry without verified evidence and explicit retry safety.
- OBS-01 bounded metric labels: `metricLabels` accepts only `code`, `category`
  and `operation`; run/session ids, messages, tool names, URLs, arguments and
  causes are rejected.
- Exporter-specific metrics emission, durable effects, an effect ledger and
  secondary-error storage remain documented gaps, not accepted here.

## Execution 0.3.0 Release

Dart package `0.12.2` releases contract `SPEC_VERSION` `0.3.0`. The stable
governed entry is `package:praxo_core/candidate.dart`, with coherent metadata in
`language/dart/CANDIDATE_VERSION`, the `candidateVersion`, `targetSpecVersion`
and `releasedSpecVersion` constants, and the released
`language/dart/api/0.12.2.txt` snapshot. Migration and remaining boundaries:
`language/dart/CHANGELOG.md` and `language/dart/CANDIDATE.md`.

Released public symbol inventory beyond the rows above:

- `CandidateOptions` inherits the legacy option surface, with omitted scope
  represented by `null`, explicit empty scope by `const <String>[]`, and
  independent `allowWithoutPolicy` and `allowAllRegisteredTools` boolean
  opt-outs.
- `CandidateRunner.run` revalidates and freezes the effective configuration at
  every entry, including direct construction. It snapshots the model, Policy,
  sink, middleware, model middleware, cancellation callback and tool-result
  callback references, scoped tool bindings, advertised names, budgets and
  request configuration. Referenced service internals remain caller-owned.
- `CandidateOptions.middleware` supplies `beforeRun`, `afterRun` and `beforeTool`
  hooks. `afterRun` cleanup cannot replace a primary failure, and `beforeTool`
  edits feed the recorded effective history.
- `CandidateOptions.modelMiddleware` applies the same declared ordering to
  streaming and non-streaming model calls; each entry receives
  `(kind, request, onDelta, next)`.
- `CandidateOptions.cancellation`, `onToolResult` and `maxParallelTools` expose
  pre-commit cancellation, bounded batch outcome observation and a sequential
  batch observer. The Core does not create threads.
- `CandidateError.category`, `CandidateError.operation`, `CandidateError.cause`
  and `CandidateError.projection` supplement inherited `PraxoError.code`.
  Projection contains only the three bounded classification fields; candidate
  `run.failed` events use it.
- `Boundary.classify` and `Boundary.call` provide the finite boundary table and
  stable catalog codes without message parsing.
- `effects`, `outcome`, `EffectAssessment`, `ExecutionOutcome`,
  `effectCertaintyValues` and `executionStateValues` expose ERR-03 effect
  certainty. Effect certainty is `committed`, `no-effect` or `unknown`; retry
  requires verified evidence and explicit retry safety.
- `metricLabels` exposes OBS-01 bounded metric labels accepting only `code`,
  `category` and `operation`.

Deterministic protocol: `language/dart/test/candidate.dart` covers GOV-01
through GOV-05, ERR-01 and ERR-02. `language/dart/test/run.dart` adds named
native tests for EXEC-01 through EXEC-06, ERR-03 and OBS-01. The conformance
runner and the API generator now target `0.4.0`; default `python api-snapshot.py
--check` verifies staged `api/0.21.0.txt`. The isolated packaged consumer
in `language/dart/examples/consumer` stages the package through `dart pub` and
checks allow and deny governance.

Honest gaps: the Dart Core does not create threads and runs parallel tools as a
bounded batch observer. It does not implement an exporter-specific metrics
pipeline, durable effects, an effect ledger, exactly-once execution,
secondary-error storage, execution-deadline integration, native remote-code
handling, or full Go hook parity. These remain `partial` or `n/a` above rather
than accepted. `dart/v0.23.0` is source-prepared; pub.dev publication and the
shared release binding are separate steps.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `lifecycleSpanNames` | partial | P2 |
| `agent.LifecyclePhase` | `LifecycleRecord.phase` | partial | P2 |
| `agent.LifecycleOutcome` | `LifecycleRecord.outcome` | partial | P2 |
| `agent.LifecycleError` | `LifecycleRecord.code/category/operation` | partial | P2 |
| `agent.LifecycleEvent` | `LifecycleRecord` | partial | P2 |
| `agent.LifecycleObserver` | `LifecycleObserver`, `AgentOptions.lifecycleObserver`, `CandidateOptions.lifecycleObserver` | partial | P2 |
| `agent.Options.Lifecycle` | `AgentOptions.lifecycleObserver` | partial | P2 |
| `correlation.ParseTraceParent` | `OtelTraceContext.parse` | partial | P2 |
| `correlation.FormatTraceParent` | `OtelTraceContext.traceparent` | partial | P2 |
| `correlation.ParseTraceState` | `OtelTraceContext.validTracestate` | partial | P2 |

Lifecycle sources and tests run through `dart test` (`test/lifecycle.dart`, `test/lifecycle_otel.dart`). Local verification passed the full Dart test suite, conformance and API snapshot. OTLP uses an injected transport with bounded queue, monotonic clock and explicit flush; no external collector is claimed.
