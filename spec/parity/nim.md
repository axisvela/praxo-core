# Nim Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `nim/v0.7.0` ships the core loop. The Core passes all eleven
vector groups, its tests, and its public API snapshot. The agent integrates
opt-in PII redaction, structured output, call limits, and tool selection.
`callbackModel` accepts a synchronous consumer closure from `Request` to
`Response`; catchable errors propagate and can trigger `fallbackModel`.
`partial` marks a surface that covers the vector behavior and common path but
not every optional Go hook or provider adapter. Built-in provider integrations,
streaming wire encodings, and plugin hosts are not provided.

| Go symbol | Nim symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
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
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `toolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `hitl.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `hitl.interruptApprove` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `hitl.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `hitl.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |

## Execution Candidate (unreleased, target 0.3.0)

`praxo/candidate` is an unreleased opt-in path targeting execution contract
0.3.0. The shipped `runAgent` path, the `SPEC_VERSION` binding, and the released
`0.11.0` API snapshot remain 0.2.0. Candidate rows are not acceptance claims.

Candidate surface (opt-in, unreleased):

- Controls and assembly: `CandidateOptions`, `newCandidateOptions` / `newCandidateAgent`.
- All-registered snapshot: `allRegisteredTools`.
- Governed run entry: `runCandidate`.
- Error identity and classification: `CandidateError`, `classify`, `boundary`.
- Projection allowlist: `projection` / `project`.
