# Swift Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`swift/v0.3.0` ships the core loop. The Core passes all eleven vector groups and
checks its public API snapshot. `partial` marks a surface that covers the vector
behavior and common path but not every optional Go hook or provider adapter.

| Go symbol | Swift symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `Model` | parity | P1 |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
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
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `CandidateOptions.allowedTools` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `CandidateOptions.allowNoPolicy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `CandidateOptions.allRegisteredTools()` (assembly-time name snapshot) | partial | P2 |
| `agent.Agent.Run` | `CandidateRunner.run`, `ExecutionFailure`, `ExecutionErrorClassifier` limited candidate boundary classification | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Swift candidate API version
0.13.0 is opt-in through `CandidateOptions` and `CandidateRunner`, with coherent
metadata in `Candidate.apiVersion`, `Candidate.targetSpecVersion`, and the
additive `language/swift/api/0.13.0.txt` snapshot. It is not a release or full
acceptance. Migration and remaining gaps: `language/swift/CANDIDATE.md`.

Candidate public symbol inventory beyond the rows above:

- `CandidateOptions` keeps an optional model, omitted scope as `nil`, explicit
  empty scope as `[]`, and independent `allowNoPolicy` and `allowAllTools`
  boolean opt-outs. `requirePolicy` and `requireToolScope` retain their legacy
  meaning in the opt-in path.
- `CandidateRunner.run` revalidates and freezes the effective configuration at
  every entry, including direct construction. It snapshots model, Policy,
  callback and sink references, configuration containers, scoped tool bindings
  and advertised specs. Referenced service internals remain caller-owned.
- `ExecutionFailure.code`, `.category`, `.operation`, `.cause` and `.projection`
  are candidate-only. `ExecutionErrorClassifier.classify`, `.call` and `.project`
  provide a finite boundary table, trusted identity preservation, local native
  causes, and an allowlisted `{code, category, operation}` projection used by
  candidate `run.failed` events.
- `Candidate.apiVersion` and `Candidate.targetSpecVersion` distinguish candidate
  API metadata and target contract from the unchanged released `SPEC_VERSION`.

Deterministic candidate protocol: `language/swift/Tests/PraxoCoreTests/CandidateTests.swift`
covers GOV-01 missing Policy before access; GOV-02 omitted versus explicit empty
scope; GOV-03 assembly-time name snapshot; GOV-04 per-entry validation and
configuration freezing; GOV-05 independent opt-outs, configured denial and
retained safety checks. ERR-01/02 coverage exercises boundary identity independent
of message, native causes, framework identity preservation, provider timeouts,
and privacy projection. This is implementation evidence only, not requirement
acceptance or final-artifact consumer evidence.

`language/swift/api-snapshot.py` keeps the released 0.12.0 snapshot unchanged,
excludes the candidate source directory by default, and supports `--candidate`
for the additive 0.13.0 snapshot. Default `--check` continues to verify the
untouched released snapshot.

EXEC-01 through EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy,
execution deadline integration, remote-code handling, secondary-error storage,
and final-artifact consumers remain incomplete or unverified. No 0.3.0 vector
groups or release bindings were added or changed. Local Windows full `swift test`
remains blocked by a pre-existing SwiftPM-generated test-runner limitation: its
`Testing` entry point cannot build against the assembled Windows SDK. The fifteen
candidate XCTest regressions execute through a native XCTest runner, the
candidate sources typecheck, and `swift run praxo-conformance` passes the eleven
shipped 0.2.0 groups.
