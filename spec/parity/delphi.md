# Delphi / Free Pascal Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `delphi/v0.24.0` (version `0.24.0`, source tag not created yet; staged in source metadata) binds `SPEC_VERSION` `0.4.0` for
governance, portable configuration/MCP and governed delegation; registry
publication is tracked separately. `delphi/v0.21.0` shipped the `0.3.0` governed
execution surface; legacy 0.3.0 loaders remain bound to 0.3.0 and reject 0.4.0
documents. It is verified with Free Pascal 3.2.2 on Windows i386: it passes all
eleven vector groups, native candidate, execution-contract and contract04 tests,
and the `api/0.24.0.txt` public API snapshot. The commercial Delphi compiler and
other targets are not independently verified. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter. Runtime and middleware helpers are provided; the callback-based agent
loop is synchronous and does not automatically apply every opt-in helper.

| Go symbol | Delphi/Free Pascal symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `PraxoMessageWire` | parity | P1 |
| `model.Request` | `PraxoRunAgent` | partial | P1 |
| `model.Response` | `PraxoRunAgent` | partial | P1 |
| `model.Usage` | `PraxoRunAgent` | partial | P1 |
| `tool.Tool` | `PraxoRunAgent` | partial | P1 |
| `tool.SpecProvider` | `PraxoAgentToolSpec` | parity | P1 |
| `tool.Registry` | `PraxoSelectTools` | partial | P1 |
| `event.Event` | `PraxoEventEmit` | parity | P1 |
| `event.Sink` | `PraxoEventNew` | parity | P1 |
| `policy.Decision` | `PraxoPathCheck` | parity | P1 |
| `policy.PathChecker` | `PraxoPathChecker` | parity | P1 |
| `memory.Store` | `PraxoMemoryNew` | parity | P1 |
| `memory.Record` | `PraxoMemoryPut` | parity | P1 |
| `checkpoint.Allowlist` | `PraxoCheckpointNew` | parity | P1 |
| `agent/context.ContextBudget` | `PraxoCompactContext` | parity | P1 |
| `agent/context.EstimateTokens` | `PraxoEstimateTokens` | parity | P1 |
| `agent.Agent` | `PraxoRunAgent` | parity | P1 |
| `agent.Options` | `PraxoRunAgent` | partial | P1 |
| `agent.New` | `PraxoRunAgent` | partial | P1 |
| `agent/stream.StreamPart` | `PraxoStreamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `PraxoParseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `PraxoStripToolCallMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `PraxoParseJSON` | partial | P1 |
| `tool/jsonschema.Schema` | `PraxoValidateSchema` | partial | P1 |
| `plugin.ParseManifest` | `PraxoValidateManifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `PraxoCallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `PraxoFallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PraxoPiiRedact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PraxoEventPiiRedacted` | parity | P1 |
| `agent/middleware.StructuredOutput` | `PraxoStructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `PraxoSelectTools` | parity | P1 |

- **`agent/hitl.InterruptAction`**: `PraxoRunAgentSession`: `PraxoAgentOptionsNew`; parity: parity; P2: P2
- **`agent/hitl.InterruptDecision`**: `PraxoRunAgentSession`: `PraxoRunAgentSession`; parity: parity; P2: P2
- **`agent/hitl.InterruptHandler`**: `PraxoRunAgentSession`: `PraxoAgentOptionsNew`; parity: parity; P2: P2
- **`agent.Options.OnInterrupt`**: `PraxoRunAgentSession`: `PraxoAgentOptionsNew`; parity: parity; P2: P2

## Execution Contract 0.3.0

Source version `0.25.0` releases the governed execution entry point and
execution-contract helpers in `praxo_candidate*.pas` and `praxo_execution.pas`,
bound to `SPEC_VERSION` 0.3.0. The legacy permissive `PraxoRunAgent` and
`PraxoRunAgentSession` compatibility path remains unchanged for callers that have
not adopted the governed surface.

Released requirement status (native Delphi/Free Pascal evidence):

- GOV-01 parity P1: missing Policy rejects unless independently opted out.
- GOV-02 parity P1: omitted scope rejects; explicit empty scope allows zero tools.
- GOV-03 parity P1: all-registered scope snapshots caller names at assembly.
- GOV-04 parity P1: governed entry revalidates and freezes effective configuration.
- GOV-05 parity P1: independent Policy/scope opt-outs do not disable each other.
- EXEC-01 parity P1: recorded authorized tool calls and result IDs match; proposals stay unmodified.
- EXEC-02 parity P2: streaming and non-streaming share the declared model middleware ordering.
- EXEC-03 parity P2: every started batch outcome is observed; the first failure stays primary.
- EXEC-04 parity P2: pre-commit cancellation prevents completion; committed completion is not overwritten; one terminal event.
- EXEC-05 parity P2: the first primary error survives secondary cleanup/reporting failures.
- EXEC-06 parity P2: a failed run.completed delivery reports separately without an opposite run.failed.
- ERR-01 parity P1: stable codes classify without message parsing.
- ERR-02 parity P2: native causes stay local; projections carry only code/category/operation.
- ERR-03 parity P2: state, reason and effect certainty are independent; retry needs verified effect and explicit safety.
- OBS-01 parity P2: metric labels are limited to code/category/operation.
- SPEC-01 partial P3: optional capability claims remain narrower than complete declared behavior.

New stable Delphi/Free Pascal symbols beyond the legacy table:

- `PraxoCandidateRun`, `PraxoCandidateOptionsNew`, `PraxoCandidateEffectiveOptions`
  and `PraxoCandidateAllRegisteredTools` provide the governed run entry, effective
  options and assembly-time scope snapshot.
- `EPraxoCandidateFailure`, `PraxoCandidateProject` and `PraxoCandidateClassify`
  expose the stable code/category/operation classification and local native cause.
- `TPraxoEffectiveCall`, `TPraxoMiddleware` and `TPraxoModelMiddlewareHook` are the
  shared final-call and model middleware seams.
- `PraxoExecutionOutcomeInit`, `PraxoExecutionOutcomeSet`,
  `PraxoMetricLabelAllowed` and `PraxoMetricLabels` expose execution outcome and
  bounded metric-label helpers.

Deterministic native protocol: `language/delphi/tests/candidate_tests.lpr` covers
GOV-01 through GOV-05 and ERR-01/ERR-02,
`language/delphi/tests/execution_behavior_tests.lpr` covers the named EXEC-01
through EXEC-06 behaviors, and
`language/delphi/tests/execution_outcome_tests.lpr` covers ERR-03 and OBS-01. All
are compiled and run by `python language/delphi/run-tests.py`. The default
`api/0.13.0.txt` snapshot includes the released execution surface.

## Staged 0.4.0 Components

Public native entry points: `PraxoContract04ConfigValidate`, `PraxoContract04Assemble`, `PraxoContract04AssembleBytes`, `PraxoContract04ParseStrictDocument`, `PraxoContract04Sha256Hex`, `PraxoContract04DelegationReject`, and the public `TPraxoContract04ConfigTypes`, `TPraxoContract04ResourceLifetime`, `TPraxoContract04Bindings`, `TPraxoContract04McpPlan`, `TPraxoContract04ExtensionInstaller`, `TPraxoContract04Delegation`, `TPraxoContract04Parent`, `TPraxoContract04Reservation` and `TPraxoContract04Task` types; governance through `PraxoRunCandidate` approval snapshot integrity, final reauthorization and policy backend error classification.

- **`GOV4-01`..`GOV4-03`**: Delphi status: `PraxoContract04Assemble`; Evidence: 11 common `governance.json` vectors on real candidate/agent paths; Go-only `on-tool-call` seam skipped with declared reason (`language/delphi/tests/spec04_governance_tests.pas`)
- **`CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`**: Delphi status: `PraxoContract04Assemble`; Evidence: 40 `config-manifest.json` cases + real Agent allow/deny, 8 `configuration.json` scenarios, strict JSON/nested non-finite rejection, preflight-before-open, owned/borrowed cleanup, revision pinning, frozen tool identities, lifecycle/strictness=8; legacy 0.3.0 loader rejects 0.4.0 before model resolution (`spec04_configuration_tests.pas`, `spec04_lifecycle_tests.pas`)
- **`DELEG4-01`..`DELEG4-06`**: Delphi status: `PraxoContract04Assemble`; Evidence: 17 `delegation.json` traces (46 steps) + root/reservation edges and 12 real-Agent tests with shared budgets, inherited policies, frozen scope, immutable depth, cancellation and concurrent admission admitted=4 denied=20 (`spec04_delegation_tests.pas`, `spec04_delegation_agent_tests.pas`)

Packaged-artifact acceptance (`language/delphi/tests/run_spec04_artifact_consumer.py`) stages the canonical OPM package source set, executes all 0.4.0 suites from the isolated package and performs omission negative control on the staged delegation module. Local no-exe harness: `language/delphi/tests/run_spec04_local_noexe.py` (32/64-bit FPC DLL + no executable creation). Source tag `delphi/v0.24.0` is not created yet (staged in source metadata).

Remaining gaps stay explicit: scope names are a caller-supplied snapshot rather
than a framework tool registry, service hooks remain caller-owned dependencies
rather than deeply frozen runtime state, and full exporter privacy, execution
deadlines, secondary-error storage, live provider verification and registry
publication remain outside this release. The repository release binding and
`spec/languages.md` matrix are updated by the release operator; they are not
changed by this per-SDK release preparation. No shared wire or Go package change.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `TPraxoLifecycleScope` kind names | partial | P2 |
| `agent.LifecyclePhase` | `TPraxoLifecycleRecord` phase fields | partial | P2 |
| `agent.LifecycleOutcome` | `TPraxoLifecycleRecord` outcome | partial | P2 |
| `agent.LifecycleError` | bounded lifecycle error classification | partial | P2 |
| `agent.LifecycleEvent` | `TPraxoLifecycleRecord` | partial | P2 |
| `agent.LifecycleObserver` | `TPraxoLifecycleObserver` | partial | P2 |
| `agent.Options.Lifecycle` | `praxo_lifecycle`, `praxo_otel_lifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `praxo_otel_lifecycle` strict W3C extraction | partial | P2 |
| `correlation.FormatTraceParent` | `praxo_otel_lifecycle` injection | partial | P2 |
| `correlation.ParseTraceState` | strict W3C tracestate validation | partial | P2 |

`tests/lifecycle_tests.lpr` runs in `run-tests.py`; local Free Pascal 3.2.2 verification passed the full gate including topology, denial, retries, batches, privacy, bounded export and propagation. Commercial Delphi remains unverified; only Free Pascal is claimed.
