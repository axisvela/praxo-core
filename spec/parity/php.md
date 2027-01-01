# PHP Parity

- Tier: core
- SPEC_VERSION: 0.5.0

The PHP core passes all eleven active 0.4.0 vectors, its dependency-free tests,
and its released API snapshot. `partial` marks a surface that covers the vector
behavior and common path, but not every optional Go hook or provider adapter.

| Go symbol | PHP symbol | Status | Phase |
| --- | --- | --- | --- |
| `tool.SpecProvider` | `SpecProvider` | parity | P1 |
| `toolcall.ParseToolCall` | `ToolCallParser::parse` | partial | P1 |
| `toolcall.StripToolCallMarkup` | `ToolCallParser::stripMarkup` | partial | P1 |
| `toolcall.ParseInputJSON` | `ToolCallParser::parseInputJson` | partial | P1 |
| `tool/jsonschema.Schema` | `JsonSchema::validate` | partial | P1 |
| `plugin.ParseManifest` | `Plugin::parseManifest` | partial | P1 |
| `policy.NewPathChecker` | `PathChecker::__construct` | parity | P1 |
| `memory.NewMemoryStore` | `InMemoryMemoryStore::__construct` | parity | P1 |
| `memory.MemoryStore` | `InMemoryMemoryStore` | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.MultiSink` | `MultiSink` | parity | P1 |
| `event.FilterSink` | `FilterSink` | parity | P1 |
| `agent.New` | `Agent::__construct`, released `ExecutionControls` governed path | partial | P2 |
| `agent.Result` | `RunResult` | partial | P1 |
| `agent.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent.EstimateTokens` | `ContextEstimator::estimateTokens` | parity | P1 |
| `agent.StructuredOutput` | `StructuredOutput` | partial | P1 |
| `agent.PIIRedactor` | `PiiRedactor` | parity | P1 |
| `agent.PIIRule` | `PiiRule` | parity | P1 |
| `agent/middleware.PIIFieldPolicy` | `PiiBlockPolicy::KEEP` | parity | P1 |
| `agent/middleware.PIIBlockPolicy` | `PiiBlockPolicy` | parity | P1 |
| `agent/middleware.DefaultPIIBlockPolicy` | `PiiBlockPolicy::defaults` | parity | P1 |
| `agent/middleware.PIIMiddlewareWithBlockPolicy` | `PiiMiddleware` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent.FallbackModel` | `ModelFallback::fallback` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions::$onInterruptDecision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions::$onInterrupt` | parity | P2 |
| `agent.Options` | `ExecutionControls::__construct`, `ExecutionControls::$toolScope`, `ExecutionControls::$allowWithoutPolicy`, `ExecutionControls::$allowAllRegisteredTools` | partial | P2 |
| `tool.Registry` | `ToolRegistry::names` | partial | P2 |
| `agent.Agent.Run` | `Agent::run`, `Agent::runStream` released governed entry validation, configuration copy, final effective-call history, shared stream model middleware, and observed batch outcomes | partial | P2 |

Released execution acceptance (not additional Go symbols):

- Error classification: `ExecutionFailure`, `ExecutionFailure::at`, `ExecutionFailure::jsonSerialize`, `ExecutionFailure::project`, `ExecutionFailure::$praxoCode`, `ExecutionFailure::$category`, `ExecutionFailure::$operation`.
- Outcome/effects (ERR-03): `ExecutionOutcome`, `EffectEvidence`, `EffectCertainty`.
- Bounded metric labels (OBS-01): `ExecutionMetricLabels::project`, `ExecutionMetricLabels::fromFailure`.

## Lifecycle Observation 0.5.0

| Go symbol | PHP symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `LifecycleKinds` | partial | P2 |
| `agent.LifecyclePhase` | `LifecyclePhases` | parity | P2 |
| `agent.LifecycleOutcome` | `LifecycleOutcomes` | parity | P2 |
| `agent.LifecycleError` | `LifecycleError`, `LifecycleClassifier` | partial | P2 |
| `agent.LifecycleEvent` | `LifecycleEvent` | partial | P2 |
| `agent.LifecycleObserver` | `LifecycleObserver`, `AgentOptions::$lifecycle` | partial | P2 |
| `agent.Options.Lifecycle` | `Adapters\OtelLifecycle`, `LifecycleModes` | partial | P2 |
| `correlation.ParseTraceParent` | `Adapters\OtelW3CPropagator`, `OtelTraceContext`, `OtelSpanLink` | partial | P2 |

Optional adapter-only `Adapters\OtelLegacyProjectionDedup` filters duplicate
legacy events; adapters are outside the Go Core API snapshot inventory.

`language/php/tests/lifecycle_otel.php` runs standalone and from `tests/run.php`.
Injected-transport checks cover Agent lifecycle pairs, span topology, duration,
bounded metrics, privacy defaults and opt-in, outcome mapping, strict propagation,
links, export/observer failure isolation, and legacy deduplication. Tool tests
include denied preparation, closing earlier prepared actions after a later
denial, and middleware-skipped calls without invented attempts. This is local
fixture evidence, not live collector or complete cross-language lifecycle parity.

## Execution Contract 0.4.0

`php/v0.28.0` binds to `SPEC_VERSION` 0.4.0. `Praxo\Core\Contract04\Governance`
provides the public native 0.4.0 governance path with all 11 common `v1.json`
vectors on the real Agent path. Public native 0.4.0 portable configuration and
host-bound MCP validation, preflight and lifecycle live in `ConfigLoader`,
`ConfigAssembler`, `ConfigValidator`, `ConfigPreflight` and `ConfigLifecycleOptions`.
Public native 0.4.0 governed delegation lives in `DelegationManager`,
`DelegationNode`, `DelegationInput` and `DelegationLedger`, with root-owned
budgets, inherited policies, frozen scopes and Fiber concurrency/cancellation.
Native tests cover 40 config-manifest cases, 8 MCP scenarios, 17 delegation
traces, lifecycle and real concurrent admission/cancellation, plus the packaged
consumer gate. `LegacyConfigLoader` and the one-argument `Agent` path stay bound
to 0.3.0.

## Execution Contract 0.3.0

The governed `new Agent($options, new ExecutionControls(...))` path is released
against `SPEC_VERSION` 0.3.0. `language/php/api/0.14.0.txt` is the released API
snapshot; the former candidate metadata is removed, so the default
`conformance/run.php --check-api` checks the released snapshot. The one-argument
`new Agent($options)` constructor remains the legacy permissive compatibility
path and is not the governed 0.3.0 default.

`language/php/tests/execution.php`, run by both `tests/run.php` and
`tests/candidate.php`, contains named native tests for the accepted behavior:

- `exec01_effective_call_history` (EXEC-01): middleware replacement, approval
  edit, and middleware skip rewrite the recorded assistant calls to the final
  authorized name/id/arguments; results pair by the effective id; the original
  proposal is not mutated.
- `exec02_stream_model_middleware` (EXEC-02): streaming and non-streaming calls
  use the same declared model middleware ordering.
- `exec03_batch_outcome_observation` (EXEC-03): both started tools execute and
  both outcomes are observed after the first error, which stays primary.
- Parallel tools: `AgentOptions::$batchToolInvoker` receives the prepared calls
  and `$maxParallelTools` and owns cooperative concurrency; without that callback
  the PHP Core executes tool calls sequentially.
- `exec04_cancellation_commit_ordering` (EXEC-04): pre-commit cancellation
  prevents completion with one terminal event; a committed completion is not
  overwritten.
- `exec05_primary_error_precedence` (EXEC-05): the first tool error survives
  failing cleanup and reporting callbacks.
- `exec06_completion_delivery_failure` (EXEC-06): a `run.completed` delivery
  failure is reported separately and emits no opposite `run.failed`.
- `err03_effect_certainty` (ERR-03): execution state, reason code, and effect
  certainty stay independent; retry requires verified effects plus explicit
  retry safety.
- `obs01_metric_labels` (OBS-01): metric labels are limited to
  `{code, category, operation}` and reject correlation ids, messages, tool
  names, URLs, arguments, and causes.

GOV-01 through GOV-05 continue to be covered by `tests/candidate.php`.
`tests/package_consumer.php` exercises the staged packaged artifact, and
`tests/package_governance_consumer.php` loads that artifact through its packaged
autoload and repeats governed allow plus deny scenarios with no checkout
fallback.

Honest gaps remain `partial` above: the legacy constructor does not enforce the
governed defaults, service objects remain caller-owned mutable dependencies,
legacy error classification preserves a finite reviewed subset and projects
unknown codes to `EXECUTION_INTERNAL`, and bounded metric labels are a projection
helper rather than an exporter. These do not claim full Go feature parity.
