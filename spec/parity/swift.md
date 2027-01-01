# Swift Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source `0.25.0` (source tag `swift/v0.25.0`, source tag not created yet; staged in source metadata)
carries the core loop and execution contract 0.4.0. The
Core passes all eleven vector groups at `SPEC_VERSION` 0.4.0, its core and
execution-contract tests, the active SPEC 0.4.0 governance, configuration/MCP
lifecycle and governed-delegation suites, and its released public API snapshot
(`language/swift/api/0.25.0.txt`). `partial` marks a surface that
covers the vector behavior and common path but not every optional Go hook or
provider adapter. `n/a` marks a Go surface with no Swift equivalent claim.

| Go symbol | Swift symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `Model` | parity | P1 |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
| `tool.SpecProvider` | `SpecProvider` | parity | P1 |
| `tool.Registry` | `ToolRegistry` | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.Sink` | `EventSink` | parity | P1 |
| `policy.Hook` | `PolicyHook` | parity | P1 |
| `policy.Decision` | `Decision` | parity | P1 |
| `policy.PathChecker` | `PathChecker` | parity | P1 |
| `memory.Store` | `MemoryStore` | parity | P1 |
| `memory.Record` | `MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `ContextEstimator` | parity | P1 |
| `agent.Agent` | `Agent` | parity | P1 |
| `agent.Options` | `AgentOptions` | parity | P1 |
| `agent.New` | `Agent.init` | parity | P1 |
| `agent/stream.StreamPart` | `streamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `ToolCallParser.parse` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `ToolCallParser.stripMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `ToolCallParser.parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `JsonSchema.validate` | partial | P1 |
| `plugin.ParseManifest` | `Plugin.parseManifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `Fallback.wrap` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PiiRedactor` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `CandidateOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `CandidateOptions.allowedTools` (nil omitted, `[]` empty, names) | parity | P2 |
| `agent.Options.AllowNoPolicy` | `CandidateOptions.allowNoPolicy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `CandidateOptions.allRegisteredTools()` (assembly-time name snapshot) | parity | P2 |
| `agent.Options.ModelMiddleware` | `CandidateOptions.modelMiddleware` | parity | P2 |
| `agent/types.ModelMiddleware` | `CandidateOptions.modelMiddleware` ordered wrappers | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `CandidateOptions.onToolResult` | parity | P2 |
| `agent.StatusCancelled` | `CandidateOptions.cancellation`, `AGENT_CANCELLED` | partial | P2 |
| `agent.Options.MaxParallelTools` | `CandidateOptions.maxParallelTools` (bounded batch observer) | partial | P2 |
| `agent.Agent.Run` | `CandidateRunner.run` released governed entry with final effective-call history, shared stream model middleware, observed batch outcomes, cancellation ordering, primary-error precedence and completion delivery handling | parity | P2 |

## Lifecycle Observation 0.5.0

| Go symbol | Swift symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `LifecycleKind` | partial | P2 |
| `agent.LifecyclePhase` | `LifecyclePhase` | parity | P2 |
| `agent.LifecycleOutcome` | `LifecycleOutcome` | parity | P2 |
| `agent.LifecycleError` | `LifecycleError` | partial | P2 |
| `agent.LifecycleEvent` | `LifecycleEvent` | partial | P2 |
| `agent.LifecycleObserver` | `LifecycleObserver`, `LifecycleObserverFunc`, `AgentOptions.lifecycle`, `CandidateOptions.lifecycle` | partial | P2 |
| `agent.Options.Lifecycle` | `Lifecycle`, `OtelLifecycle`, `LifecycleOptions`, `LifecycleProfile` | partial | P2 |
| `correlation.ParseTraceParent` | `W3CPropagator`, `Propagator`, `newW3CPropagator`, `TraceContext`, `InvalidTraceParentError`, `parseTraceParent` | partial | P2 |
| `correlation.FormatTraceParent` | `formatTraceParent`, `currentTraceContext`, `withTraceContext` | partial | P2 |
| `correlation.ParseTraceState` | `parseTraceState` | partial | P2 |

`Tests/PraxoCoreTests/LifecycleOtelTests.swift` is included in SwiftPM discovery
and the Windows contract runner. Its injected-transport tests cover Agent
topology, policy-denied tools without attempts, duration/status mapping, bounded
metric keys, privacy defaults and opt-in, W3C propagation/links, and failed export
retention without changing execution results. Windows runner verification is
separate from full SwiftPM/macOS and live collector acceptance.

## Execution Contract 0.4.0

`0.23.0` claims the active `0.4.0` component contract:

- GOV4-01..03: `CandidateRunner` privately snapshots the final tool target and
  arguments before approval/middleware, enforces approval callback integrity on
  the `approved-original-once` adjudication, reauthorizes final target and
  arguments after middleware/HITL edits, and keeps final history/result IDs tied
  to the same effective call. `Tests/PraxoCoreTests/Spec04GovernanceTests.swift`
  runs all 11 `scope: common` vectors from
  `spec/contract-0.4.0/governance.json` on real public `CandidateRunner` paths
  and explicitly skips the single Go-only `scope: seam` `on-tool-call` vector
  (not counted as a pass). Governance reference trust negative
  `trust.memory-role-untrusted` is exercised through a denied real tool call
  with zero effects.
- CONFIG4-01..04 and MCP4-01..03: `Contract04Config`, `Contract04Bindings`,
  `Contract04McpPlan`, `Contract04McpServerBinding`,
  `Contract04ExtensionInstaller`, `Contract04AssemblyHandle`,
  `Contract04AssemblyReport`, `Contract04ResourceLifetime`,
  `Contract04ConfigSchema` and `Contract04Diagnostic` implement bounded strict
  UTF-8 JSON parsing (duplicate keys, unknown fields, invalid numeric ranges,
  non-finite nested values), schema/semantics diagnostics, exact `0.4.0`
  contract binding, host-bound MCP identity/capability preflight, required
  rejection vs optional explicit skip, extension plan/verify preflight before
  transport open, owned/borrowed resource ownership, reverse bounded cleanup
  (`CONFIG_CLEANUP_FAILED`/`CONFIG_CLEANUP_INCOMPLETE` without overwriting the
  primary error), frozen tool identity snapshots and pinned
  revision/definition digests. `Spec04ConfigurationTests.swift`,
  `Spec04LifecycleTests.swift` and `Spec04McpTests.swift` run the 8
  `configuration.json` scenarios, all 40 `config-manifest.json` cases,
  lifecycle/strictness checks and real stdio/loopback HTTP MCP allow/deny/
  approval/scope/rollback scenarios.
- DELEG4-01..06: `Contract04Delegation`, `Contract04Parent`,
  `Contract04Reservation`, `Contract04ReservationResult`, `Contract04Admission`,
  `Contract04Task` and `Contract04TaskResult` implement child scope subset of
  parent delegable scope and host ceiling, inherited mandatory parent policies
  with child narrowing only, immutable root depth/`maxDepth`, explicit root
  limits, shared atomic `childRuns`/`modelCalls`/`toolCalls` ledger across
  siblings/descendants, admission before queueing charged once, reservation
  release only before dispatch, no refund for started/failed calls, queued and
  in-flight cancellation, private reservation argument snapshots and rejection
  of depth/limit/ledger/policy resets, unknown or foreign parents. Real child
  execution uses `CandidateRunner` with shared budgets and inherited policy in
  `Spec04DelegationAgentTests.swift`; concurrency uses native Swift threads
  (no serial-admission fallback) for exact 4-admitted/20-denied capacity.
- Legacy isolation: `PortableSharedConfig` remains the public legacy `0.3.0`
  loader; it accepts `0.3.0` documents and rejects `0.4.0` documents before
  binding/model resolution. `Candidate.targetSpecVersion` remains `0.3.0`.
- Native test files: `Tests/PraxoCoreTests/Spec04Support.swift`,
  `Spec04GovernanceTests.swift`, `Spec04ConfigurationTests.swift`,
  `Spec04LifecycleTests.swift`, `Spec04McpTests.swift`,
  `Spec04DelegationTests.swift`, `Spec04DelegationAgentTests.swift`,
  `Spec04Runner.swift`; local no-exe runner
  `Tests/run_spec04_local_noexe.py` and artifact consumer
  `Tests/run_spec04_artifact_consumer.py` (native CI executable or local
  `--no-exe` DLL+ctypes with delegation-module omission negative control).
  All 17 `delegation.json` traces and 11 common governance vectors pass, and the
  eleven core conformance vector groups pass at `SPEC_VERSION` `0.4.0`.

## Execution Contract 0.3.0

The governed `CandidateOptions` plus `CandidateRunner` path is released against
`SPEC_VERSION` 0.3.0. `language/swift/api/0.14.0.txt` is the released API
snapshot; the default `python api-snapshot.py --check` includes the formerly
candidate-only symbols, and `--candidate` remains a compatibility alias. The
legacy `Agent(AgentOptions)` constructor remains the permissive compatibility
path and is not the governed 0.3.0 default.

Released execution acceptance (not additional Go symbols):

- EXEC-01 effective call history: `CandidateRunner` rewrites recorded assistant
  tool calls to the final authorized name/id/arguments and pairs results by the
  effective id; the original proposal is not mutated.
- EXEC-02 model middleware ordering: `CandidateOptions.modelMiddleware` applies
  the same declared order to streaming and non-streaming calls.
- EXEC-03 batch outcome observation: `CandidateOptions.onToolResult` observes
  every started outcome after an earlier failure, which stays primary.
- EXEC-04 cancellation and terminal ordering: `CandidateOptions.cancellation`
  prevents completion before commit and keeps exactly one terminal event; a
  committed completion is not overwritten.
- EXEC-05 primary error precedence: the first error survives secondary `afterRun`
  cleanup and `run.failed` reporting failures.
- EXEC-06 completion delivery failure: a failed `run.completed` delivery reports
  `SINK_DELIVERY_FAILED` and emits no opposite `run.failed`.
- ERR-03 effect certainty: `ExecutionFailure.outcome`, `ExecutionOutcome`,
  `EffectEvidence` and `EffectCertainty` keep execution state, reason and effect
  certainty independent; retry needs verified effects plus explicit safety.
- OBS-01 bounded metric labels: `ExecutionFailure.metricLabels` and
  `ExecutionMetricLabels` allow only `{code, category, operation}` and reject
  correlation ids, messages, tool names, URLs, arguments and causes.
- GOV-01 through GOV-05 and ERR-01/02 are covered by
  `Tests/PraxoCoreTests/CandidateTests.swift`.

Deterministic native protocol:
`Tests/PraxoCoreTests/CandidateTests.swift` and
`Tests/PraxoCoreTests/ExecutionContractTests.swift` contain named XCTest
regressions for GOV-01 through GOV-05, ERR-01/02, EXEC-01 through EXEC-06, ERR-03
and OBS-01. All twenty-three cases execute through a native XCTest runner in
this environment; `praxo-conformance` passes the eleven 0.3.0 vector groups.

Packaged consumer: `language/swift/examples/packaged-consumer` is an isolated SPM
package with governed allow and deny scenarios. The local Windows toolchain
cannot assemble SwiftPM package targets from the Windows SDK C module, so the SPM
consumer build is blocked locally; the consumer compiled against the built
module passes allow and deny with no checkout include path.

Remaining gaps stay `partial` or `n/a` rather than claimed: the legacy
constructor does not enforce governed defaults, tool batching is a bounded
observer without a thread scheduler, service objects remain caller-owned mutable
dependencies, full exporter privacy, execution-deadline integration,
remote-framework-code handling, secondary-error storage, SPEC-01 capability
claims, and live provider verification remain unverified. The Go reference tests
remain reference evidence; the native Swift tests above establish the Swift
behavior.
