# Zig Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`zig/v0.8.0` ships the core loop. The Core passes all eleven vector groups, its
tests, and its public API snapshot. `zig/v0.8.0` remains the wire tag.
`partial` marks a surface that covers the vector behavior and common path but
not every optional Go hook or provider adapter.

| Go symbol | Zig symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `models.Message` | parity | P1 |
| `model.Request` | `models.Request` | parity | P1 |
| `model.Response` | `models.Response` | parity | P1 |
| `model.Usage` | `models.Usage` | parity | P1 |
| `tool.Tool` | `agent.Tool` | parity | P1 |
| `tool.Registry` | `agent.Registry` | parity | P1 |
| `event.Event` | `models.Event` | parity | P1 |
| `event.Sink` | `runtime.EventSink` | partial | P1 |
| `policy.Decision` | `models.Decision` | parity | P1 |
| `policy.PathChecker` | `runtime.PathChecker` | parity | P1 |
| `memory.Store` | `runtime.MemoryStore` | parity | P1 |
| `memory.Record` | `models.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `runtime.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `runtime.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `runtime.estimateTokens` | parity | P1 |
| `agent.Agent` | `agent.Agent` | parity | P1 |
| `agent.Options` | `agent.AgentOptions` | parity | P1 |
| `agent.New` | `agent.Agent.init` | parity | P1 |
| `agent/stream.StreamPart` | `models.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `parseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `stripMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `validate` | partial | P1 |
| `plugin.ParseManifest` | `parseManifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `plugin_process.start` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `middleware.CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `middleware.Fallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `middleware.PiiRedactor` | parity | P1 |
| `agent/middleware.StructuredOutput` | `middleware.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `middleware.ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `agent.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `agent.InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `agent.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `agent.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |

## Execution Candidate (unreleased)

`language/zig/src/candidate.zig` is an opt-in candidate targeting execution
contract 0.3.0. It does not change `SPEC_VERSION` 0.2.0, the shipped `0.11.0` API
snapshot, or legacy `agent.Agent` defaults. Acceptance evidence remains
outstanding.

Candidate surface (opt-in, unreleased):

- GOV-01: `candidate.Options.allow_no_policy` / `require_policy`.
- GOV-02: `candidate.ToolScope` / `require_tool_scope`, explicit empty scope.
- GOV-03: `candidate.Candidate.init` registered-name snapshot.
- GOV-04: `candidate.Candidate.run` entry copy and revalidation.
- GOV-05: independent candidate opt-out flags.
- ERR-01: `candidate.Boundary` / `candidate.classify`.
- ERR-02: `candidate.Failure.cause` / `Projection` allowlist.
- ERR-03: `candidate.Outcome` execution failure only.
- EXEC-01 through EXEC-06 are not implemented in the candidate.
