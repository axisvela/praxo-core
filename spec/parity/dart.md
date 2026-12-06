# Dart Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`dart/v0.3.0` ships the core loop. The Core passes all eleven vector groups, its
core tests, and its public API snapshot. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter.

| Go symbol | Dart symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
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
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `interruptApprove` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `CandidateOptions.scope` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `CandidateOptions.allowWithoutPolicy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `CandidateOptions.allRegisteredTools()` (assembly-time name snapshot) | partial | P2 |
| `agent.Agent.Run` | `CandidateRunner.run` (candidate entry validation and configuration copy) | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Dart candidate API version
0.11.0 is opt-in through `package:praxo_core/candidate.dart`, with coherent
metadata in `language/dart/CANDIDATE_VERSION` and the additive
`language/dart/api/0.11.0.txt` snapshot. It is not a release or full acceptance.
Migration and remaining gaps: `language/dart/CANDIDATE.md`.

Candidate public symbol inventory beyond the rows above:

- `CandidateOptions` inherits the legacy option surface, with omitted scope
  represented by `null`, explicit empty scope by `const <String>[]`, and
  independent `allowWithoutPolicy` and `allowAllRegisteredTools` boolean
  opt-outs.
- `CandidateRunner.run` revalidates and freezes the effective configuration at
  every entry, including direct construction. It snapshots model, Policy, sink
  and callback references, scoped tool bindings, advertised names, budgets and
  request configuration. Referenced service internals remain caller-owned.
- `CandidateError.category`, `CandidateError.operation`, `CandidateError.cause`
  and `CandidateError.projection` supplement inherited `PraxoError.code`.
  Projection contains only the three bounded classification fields; candidate
  `run.failed` events use it.
- `Boundary.classify` and `Boundary.call` provide the finite boundary table and
  stable catalog codes without message parsing.

Deterministic candidate protocol: `language/dart/test/candidate.dart`, included
by `language/dart/test/run.dart`, covers GOV-01 missing Policy before access;
GOV-02 omitted versus explicit empty scope; GOV-03 assembly-time name snapshot;
GOV-04 per-entry validation and configuration freezing; GOV-05 independent
opt-outs, configured denial, and retained safety checks. ERR-01/02 coverage
exercises boundary identity independent of message, native causes, framework
identity propagation, untrusted code properties, provider timeout handling, and
privacy projection. This is implementation evidence only, not requirement
acceptance or final-artifact consumer evidence.

The API generator supports `--candidate` for the additive snapshot; default
`--check` still verifies the untouched released snapshot. EXEC-01 through
EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy, execution deadline
integration, remote-code handling, secondary-error storage, and final-artifact
consumers remain incomplete or unverified. No 0.3.0 vector groups or release
bindings were added or changed.
