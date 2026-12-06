# PHP Parity

- Tier: core
- SPEC_VERSION: 0.2.0

The PHP core passes all eleven vectors, its dependency-free tests, and its API
snapshot. `partial` marks a surface that covers the vector behavior and common
path, but not every optional Go hook or provider adapter.

| Go symbol | PHP symbol | Status | Phase |
| --- | --- | --- | --- |
| `tool.SpecProvider` | tool `spec()` or `parameters`/`risk` | parity | P1 |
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
| `agent.New` | `Agent::__construct`, optional `ExecutionControls` candidate path | partial | P1 |
| `agent.Result` | `RunResult` | partial | P1 |
| `agent.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent.EstimateTokens` | `ContextEstimator::estimateTokens` | parity | P1 |
| `agent.StructuredOutput` | `StructuredOutput` | partial | P1 |
| `agent.PIIRedactor` | `PiiRedactor` | parity | P1 |
| `agent.PIIRule` | `PiiRule` | parity | P1 |
| `agent.FallbackModel` | `ModelFallback::fallback` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions::$onInterruptDecision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions::$onInterrupt` | parity | P2 |
| `agent.Options` | `ExecutionControls::__construct`, `ExecutionControls::$toolScope`, `ExecutionControls::$allowWithoutPolicy`, `ExecutionControls::$allowAllRegisteredTools` | partial | P2 |
| `tool.Registry` | `ToolRegistry::names` | partial | P2 |
| `agent.Agent.Run` | `Agent::run`, `Agent::runStream` candidate entry validation/configuration copy; `ExecutionFailure`, `ExecutionFailure::at`, `ExecutionFailure::jsonSerialize`, `ExecutionFailure::project`, `ExecutionFailure::$praxoCode`, `ExecutionFailure::$category`, `ExecutionFailure::$operation` limited candidate boundary classification | partial | P2 |

## Unreleased Execution Candidate

The rows above for `ExecutionControls` and `ExecutionFailure` describe opt-in
candidate integration, not shipped spec 0.3.0 acceptance. The exact release
binding and `SPEC_VERSION` remain unchanged. Candidate API metadata is
`language/php/api/candidate.json` (unreleased 0.14.0, based on package 0.13.0);
the established reflection runner generates/checks a separate snapshot.

`language/php/tests/candidate.php`, also included by `tests/run.php`, exercises
GOV-01/02 missing controls and explicit empty scope, GOV-03 name snapshots,
GOV-04 run-entry revalidation and configuration copies, and GOV-05 independent
opt-outs with Policy, approval and cancellation checks. The one-argument Agent
constructor remains the explicit legacy-compatible default. Candidate scopes
are separate from legacy allowlists, which can only further restrict access.

Covered candidate boundary errors retain native causes locally. The native tests
exercise stable classification, trusted identity preservation, spoof rejection,
bounded JSON and actual failure-event projection, stream delivery/provider
distinction, tool-result serialization, reporting-failure precedence and
completion-delivery safeguards. These do not establish complete ERR-01/02/03,
OBS-01, or EXEC-01 through EXEC-06 acceptance. In particular, service objects
remain shared dependencies, not deeply frozen runtime state.

The eleven conformance groups remain the shipped 0.2.0 baseline. Complete 0.3.0
native protocols, final-artifact consumers and acceptance records are absent.
See `language/php/CANDIDATE.md` for migration, supported boundaries and remaining
behavior/evidence gaps. No shared wire or published release declaration changes.
