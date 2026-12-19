# C++ Parity

- Tier: core
- SPEC_VERSION: 0.3.0

`cpp/v0.18.0` ships the core loop with middleware/lifecycle authorization,
cancellation, stream callbacks, a native SSE parser, bounded parallel tools,
run-scoped call limits, and the released `0.3.0` execution contract surface.
The Core passes all eleven vector groups, its core tests, its named execution
contract tests, and its released public API snapshot. `partial` marks a surface
that covers the vector behavior and common path but not every optional Go hook
or provider adapter.

| Go symbol | C++ symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `Tool` | parity | P1 |
| `tool.SpecProvider` | `Tool::spec` | parity | P1 |
| `tool.Registry` | `ToolRegistry` | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.Sink` | `EventSink` | parity | P1 |
| `policy.Decision` | `Decision` | parity | P1 |
| `policy.PathChecker` | `PathChecker` | parity | P1 |
| `memory.Store` | `MemoryStore` | parity | P1 |
| `memory.Record` | `MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimate_tokens` | parity | P1 |
| `agent.Agent` | `Agent` | parity | P1 |
| `agent.Options` | `AgentOptions` | parity | P1 |
| `agent.New` | `Agent::Agent` | parity | P1 |
| `agent/stream.StreamPart` | `StreamPart` | parity | P2 |
| `agent.StatusCancelled` | `AgentOptions::cancellation`, `AGENT_CANCELLED` | partial | P2 |
| `agent.Options.OnStream` | `AgentOptions::on_stream` | partial | P2 |
| `agent.Options.MaxParallelTools` | `AgentOptions::max_parallel_tools` | partial | P2 |
| `toolcall.ParseToolCall` | `parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `validate` | partial | P1 |
| `plugin.ParseManifest` | `parse_manifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `ProcessPluginHost` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `CallLimit` (run-scoped) | parity | P1 |
| `agent/middleware.FallbackModel` | `fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PiiRedactor` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions::on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions::on_interrupt` | parity | P2 |

Core-local utility with no direct Go contract symbol: `parse_sse_stream` parses
OpenAI-compatible server-sent-event text and throws `MODEL_STREAM` for truncated
streams or malformed half packets. Parallel tool execution uses `std::async`
inside `Agent`; tool implementations remain responsible for their own thread
safety.

## Execution Contract (released, SPEC_VERSION 0.3.0)

Shipped in `cpp/v0.18.0`. These are contract requirement rows, not Go API
symbols, so they are listed as bullets. Evidence is the named ctest targets
under `language/cpp/tests/execution_contract.cpp` and
`language/cpp/tests/candidate.cpp`.

- GOV-01: parity (P1) — missing Policy rejects unless independently and explicitly opted out.
- GOV-02: parity (P1) — omitted scope rejects; explicit empty scope allows zero tools.
- GOV-03: parity (P1) — all-registered scope snapshots names at Runner assembly.
- GOV-04: parity (P1) — every run entry revalidates and freezes the effective configuration.
- GOV-05: parity (P1) — Policy and tool-scope opt-outs are independent.
- ERR-01: parity (P1) — `candidate::Boundary` and `candidate::classify` expose stable code/category/operation without message parsing.
- ERR-02: parity (P1) — `ExecutionFailure::cause` is retained locally and excluded from `projection()`.
- ERR-03: parity (P2) — `ExecutionOutcome`, `ExecutionState`, and `EffectCertainty` keep state, reason, and effects distinct; code alone never proves zero effects or authorizes retry, and retry requires explicit verified no-effect evidence.
- EXEC-01: parity (P2) — final authorized tool calls and result IDs are reconciled into subsequent conversation history after middleware and approval edits.
- EXEC-02: parity (P2) — `AgentOptions::model_middleware` applies the same declared ordering to `generate` and `generate_stream`.
- EXEC-03: parity (P2) — every started tool outcome receives its declared stream and `AgentOptions::on_tool_result` observation even after an earlier failure.
- EXEC-04: parity (P2) — cancellation is rechecked before the terminal commit, so an accepted pre-commit cancellation emits one `run.failed` terminal event.
- EXEC-05: parity (P2) — the first primary error survives secondary after-run cleanup and reporting failures.
- EXEC-06: parity (P2) — completion delivery failure does not roll back or emit an opposite unqualified terminal event.
- OBS-01: parity (P3) — `metric_labels` and `bounded_metric_labels` allow only `code`, `category`, and `operation`; messages, causes, correlation IDs, tool names, URLs, and arguments are rejected.
- SPEC-01: partial (P4) — claimed execution capabilities satisfy their declared behavior; some optional provider and adapter surfaces remain `partial`.
