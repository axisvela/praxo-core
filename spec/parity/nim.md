# Nim Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `nim/v0.23.0` (version `0.23.0`, source tag not created yet (staged in source metadata)) binds execution contract 0.4.0 for governance,
portable configuration/MCP and governed delegation; registry acceptance is
tracked separately. `nim/v0.20.0` shipped the core loop with released
execution-contract 0.3.0 surface; the legacy 0.3.0 loader remains bound to 0.3.0
and rejects 0.4.0 documents. The Core passes all eleven vector groups at
`SPEC_VERSION` 0.4.0, its native tests, the 0.4.0 suites, and its public API
snapshot (`api/0.22.0.txt`). The agent integrates opt-in PII redaction,
structured output, call limits, and tool selection. `callbackModel` accepts a
synchronous consumer closure from `Request` to `Response`; catchable errors
propagate and can trigger `fallbackModel`. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter. Built-in provider integrations, streaming wire encodings, and plugin
hosts are not provided.

Local tests, conformance, and the API snapshot passed with Nim 2.2.12 and MinGW
`gcc 15.2.0`. Toolchain and check instructions are recorded in
`language/nim/SETUP.md`.

| Go symbol | Nim symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
| `tool.SpecProvider` | `Tool.parameters` / `Tool.risk` | parity | P1 |
| `tool.Registry` | `AgentOptions` | partial | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.Sink` | `Sink` | parity | P1 |
| `policy.Decision` | `Decision` | parity | P1 |
| `policy.PathChecker` | `PathChecker` | parity | P1 |
| `memory.Store` | `MemoryStore` | parity | P1 |
| `memory.Record` | `MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimateTokens` | parity | P1 |
| `agent.Agent` | `runAgent` | parity | P1 |
| `agent.Options` | `AgentOptions` | parity | P1 |
| `agent.New` | `newAgentOptions` | parity | P1 |
| `agent/stream.StreamPart` | `streamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `parseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `stripToolCallMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `validateSchema` | partial | P1 |
| `plugin.ParseManifest` | `parseManifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `plugin_process.start` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `callLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `fallbackModel` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `piiRedact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `piiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `toolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `hitl.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `hitl.interruptApprove` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `hitl.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `hitl.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |

## Execution Contract 0.3.0

Nim releases the governed execution symbols as part of the 0.13.0 API, bound to
`SPEC_VERSION` 0.3.0. `CandidateOptions` and `runCandidate` provide the released
governed entry point; the `runAgent` entry point remains the legacy permissive
compatibility path.

Released requirement status (native Nim evidence):

- GOV-01 parity P1: missing Policy rejects unless independently and explicitly opted out.
- GOV-02 parity P1: omitted scope rejects; explicit empty scope allows zero tools.
- GOV-03 parity P2: all-registered scope snapshots caller names at assembly; later registration does not add permission.
- GOV-04 parity P2: the governed entry revalidates and copies the effective configuration at every run.
- GOV-05 parity P1: independent Policy/scope opt-outs do not disable each other or other checks.
- EXEC-01 parity P2: recorded authorized tool calls and result IDs match the final edited name/id/arguments; proposals stay unmodified.
- EXEC-02 parity P2: streaming and non-streaming calls share the declared model middleware ordering.
- EXEC-03 parity P2: every started batch outcome is observed; the first failure stays primary.
- EXEC-04 parity P2: pre-commit cancellation prevents completion; committed completion is not overwritten; one terminal event.
- EXEC-05 parity P2: the first primary error survives secondary cleanup, observation and reporting failures.
- EXEC-06 parity P2: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` without an opposite `run.failed`.
- ERR-01 parity P1: stable codes classify without message parsing.
- ERR-02 parity P2: native causes stay local; projections carry only code/category/operation.
- ERR-03 parity P2: execution state, reason and effect certainty are independent; retry needs a verified effect and explicit safety.
- OBS-01 parity P2: metric labels are limited to code/category/operation.
- SPEC-01 partial P3: optional capability claims remain narrower than complete declared behavior.

Released execution symbols beyond the base table:

- `CandidateOptions` inherits the legacy option surface, with omitted scope
  represented by `none(seq[string])`, explicit empty scope by `some(@[])`, and
  independent `allowNoPolicy` and `allowAllTools` boolean opt-outs.
- `allRegisteredTools` snapshots the registry names at assembly; `runCandidate`
  revalidates and copies the effective configuration at every entry.
- `CandidateOptions.modelMiddleware` is the declared model middleware seam; both
  streaming and non-streaming calls compose the same ordered wrappers.
- `CandidateOptions.onToolResult` observes every started tool outcome, including
  outcomes after an earlier failure in the same batch.
- `CandidateOptions.cancellation` and `CandidateOptions.maxParallelTools` expose
  pre-commit cancellation checks and bounded tool batches. Nim executes each
  prepared batch sequentially; `maxParallelTools` bounds batch preparation and
  observation but does not create native workers.
- `CandidateError` exposes `code`, `category`, `operation`, local `cause` and
  `projection`/`project`. Projection contains only the three bounded
  classification fields; governed `run.failed` events use it.
- `errors.classify`, `errors.asCandidate`, `errors.boundary`, `errors.fail` and
  `errors.newCandidateError` provide the finite boundary table and stable catalog
  codes without message parsing.
- `ExecutionOutcome` and `outcome`/`newExecutionOutcome` expose execution state,
  reason, effect certainty in `committed`, `no-effect` or `unknown`, and
  `retryAuthorized`. Certainty defaults to `unknown`; a code never authorizes
  retry.
- `metricLabels` allows only `code`, `category` and `operation`; run/session
  identifiers, messages, tool names, URLs, arguments and causes are rejected.

Deterministic native protocol: `language/nim/tests/run_tests.nim` keeps the
candidate governance regressions and adds the named acceptance tests
`testExec01EffectiveCallHistory`, `testExec02ModelMiddlewareOrdering`,
`testExec03BatchOutcomeObservation`, `testExec04CancellationTerminalOrdering`,
`testExec05PrimaryErrorPrecedence`, `testExec06CompletionDeliveryNoOpposite`,
`testErr03EffectCertainty` and `testObs01BoundedMetricLabels`. EXEC-01 rewrites
the recorded assistant tool calls to the final authorized name/id/arguments and
pairs results by effective id. EXEC-02 exercises the same model middleware
ordering for streaming and non-streaming calls. EXEC-03 observes every started
batch outcome while keeping the first error primary. EXEC-04 distinguishes
pre-commit cancellation from committed completion and keeps exactly one terminal
event. EXEC-05 preserves the first primary error over secondary cleanup,
observation and reporting failures. EXEC-06 reports `SINK_DELIVERY_FAILED` for a
failed `run.completed` delivery without emitting `run.failed`. ERR-03 and OBS-01
exercise the outcome/effect structure and bounded metric labels.

`language/nim/conformance/run.nim` runs the eleven `SPEC_VERSION` 0.4.0 vector
groups. The API generator includes the contract04, candidate and execution
symbols in the default `api/0.21.0.txt` snapshot; `--candidate` remains coherent
at its candidate version.

## Staged 0.4.0 Components

Public native entry points: `praxo.contract04.config_types` (`Bindings04`,
`AssemblyHandle04`, `McpPlan04`, `ExtensionInstaller04`, `Policy`), `praxo.contract04.config_schema` (`Diagnostic04`, `validateConfig04`), `praxo.contract04.json_strict` (`parseStrictDoc04`, `deepCopy04`, `sha256Hex04`), `praxo.contract04.lifecycle` (`OwnedLifetime04`, `openOwned04`), `praxo.contract04.config_assembly` (`assembleConfig04`, `runConfig04`, `closeConfig04`, `releaseConfig04`), `praxo.contract04.delegation` / `delegation_types` / `delegation_agent` (`DelegationManager04`, `DelegationNode04`, `DelegationReservation04`, `DelegationTask04`, `launchAgent04`, `waitTask04`), and governance through `praxo.agent` approval snapshot integrity and final reauthorization.

- **`GOV4-01`..`GOV4-03`**: Nim status: parity; Evidence: 11 common `governance.json` vectors on real `praxo.agent.runAgent` paths; Go-only `on-tool-call` seam explicitly skipped with declared reason (`language/nim/tests/spec04_governance.nim`)
- **`CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`**: Nim status: parity; Evidence: 40 `config-manifest.json` cases + real Agent allow/deny, 8 `configuration.json` scenarios, strict JSON/nested non-finite rejection, preflight-before-open, owned/borrowed cleanup, revision pinning, frozen tool identities, lifecycle/strictness=8 (`language/nim/tests/spec04_configuration.nim`, `spec04_lifecycle.nim`); legacy 0.3.0 loader rejects 0.4.0 before model resolution
- **`DELEG4-01`..`DELEG4-06`**: Nim status: parity; Evidence: 17 `delegation.json` traces (46 steps) + root/reservation edges=17, 12 real-Agent tests with shared budgets, inherited policies, frozen scope, immutable depth, queued/in-flight cancellation and concurrent native-thread admission admitted=4 denied=20, plus worker lifecycle tests covering 50 launch/close cycles, 20 paused-queue close cycles with zero runner entry and post-close launch rejection, and close joining an in-flight worker while preserving its terminal result (`language/nim/tests/spec04_delegation.nim`, `spec04_delegation_agent.nim`, `spec04_worker_lifecycle.nim`)

Governed delegation workers require `--mm:atomicArc`: `language/nim/config.nims` selects it for Nim 2 projects built inside the package, and external consumers must pass it explicitly because default ORC/ARC non-atomic reference counting is unsafe for references shared across worker threads. Worker loops wait on `workCond`, task completion and close clear retained task parameters, and `closeDelegation04` cancels queued tasks, joins spawned workers, and is idempotent.

Packaged-artifact acceptance (`language/nim/tests/run_spec04_artifact_consumer.py`) stages the canonical split package, executes all 0.4.0 suites from the isolated package with `--mm:atomicArc` and performs omission negative control on the staged delegation module. Local no-exe harness: `language/nim/tests/run_spec04_local_noexe.py` (DLL + ctypes, zero executable creation). Source tag `nim/v0.23.0` is not created yet (staged in source metadata).

Remaining gaps stay partial rather than claimed: full exporter privacy for
arbitrary application sinks, remote framework code handling, live provider
verification and external registry publication. The Go reference tests remain
reference evidence; the native Nim tests above establish the Nim behavior. The
repository release binding and `spec/languages.md` matrix are updated by the
release operator.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `praxo/lifecycle.Kind` names | partial | P2 |
| `agent.LifecyclePhase` | `LifecycleRecord.phase` | partial | P2 |
| `agent.LifecycleOutcome` | `LifecycleRecord.outcome` | partial | P2 |
| `agent.LifecycleError` | `LifecycleRecord.code/category/operation` | partial | P2 |
| `agent.LifecycleEvent` | `LifecycleRecord` | partial | P2 |
| `agent.LifecycleObserver` | `LifecycleObserver`, `AgentOptions.lifecycleObserver` | partial | P2 |
| `agent.Options.Lifecycle` | `praxo/adapters/otel_lifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `praxo/correlation/propagation.decodeObservation` | partial | P2 |
| `correlation.FormatTraceParent` | `praxo/correlation/propagation.formatTraceParent` | partial | P2 |
| `correlation.ParseTraceState` | `praxo/correlation/propagation.validateTracestate` | partial | P2 |

`tests/lifecycle.nim` is imported by `tests/run_tests.nim` and covers real Agent/Candidate runs, denial, retries, privacy, W3C/links, bounded queues and transport failures. Local full Nim tests, conformance and both API snapshots passed. No external collector is claimed.
