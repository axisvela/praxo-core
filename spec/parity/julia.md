# Julia Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`julia/v0.8.0` ships the core loop. The Core passes all eleven vector groups and
checks its public API snapshot. `partial` marks a surface that covers the vector
behavior and common path but not every optional Go hook or provider adapter.

| Go symbol | Julia symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `AbstractModel` | parity | P1 |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `AbstractTool` | parity | P1 |
| `tool.Registry` | `ToolRegistry` | parity | P1 |
| `event.Event` | `Event` | parity | P1 |
| `event.Sink` | `AbstractSink` | parity | P1 |
| `policy.Hook` | `AbstractPolicy` | parity | P1 |
| `policy.Decision` | `Decision` | parity | P1 |
| `policy.PathChecker` | `PathChecker` | parity | P1 |
| `memory.Store` | `MemoryStore` | parity | P1 |
| `memory.Record` | `MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimate_tokens` | parity | P1 |
| `agent.Agent` | `Agent` | parity | P1 |
| `agent.Options` | `AgentOptions` | parity | P1 |
| `agent.New` | `Agent` | parity | P1 |
| `agent/stream.StreamPart` | `StreamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `ToolCallParser.parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `ToolCallParser.strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `ToolCallParser.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `JsonSchema.validate` | partial | P1 |
| `plugin.ParseManifest` | `Plugin.parse_manifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `ProcessHost` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `CallLimitMiddleware` | parity | P1 |
| `agent/middleware.FallbackModel` | `fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `PiiMiddleware` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelectionMiddleware` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `PraxoCore.Candidate.Options.scope` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `PraxoCore.Candidate.Options.allow_no_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `PraxoCore.Candidate.all_registered_tools!` (assembly-time name snapshot) | partial | P2 |

Core-local utility with no direct Go contract symbol: `PraxoCore.AgentRuntime.generate_stream`
selects a provider's declared streaming method; candidate execution treats the
generic buffered fallback as unsupported streaming instead of delivery failure.

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Julia candidate API version
0.13.0 is opt-in through `PraxoCore.Candidate`, with coherent metadata in
`PraxoCore.Candidate.VERSION` and `PraxoCore.Candidate.TARGET_SPEC_VERSION`. The
additive `language/julia/api/candidate-0.13.0.txt` snapshot is separate from the
released API snapshots. It is not a release or full acceptance. Migration and
remaining gaps: `language/julia/CANDIDATE.md` and `language/julia/CHANGELOG.md`.

Candidate public symbol inventory beyond the rows above:

- `PraxoCore.Candidate.Options` wraps the legacy option surface, with omitted
  scope represented by `nothing`, explicit empty scope by `String[]`, and
  independent boolean `allow_no_policy` and `allow_all_tools` opt-outs.
- `PraxoCore.Candidate.Runner` revalidates and copies the effective
  configuration at every `run` entry, including direct construction. It snapshots
  model, Policy and callback references, configuration containers, scoped tool
  bindings, and advertised specs. Referenced service internals remain
  caller-owned.
- `PraxoCore.Candidate.ExecutionFailure` exposes `code`, `category`, `operation`
  and native `cause`. `PraxoCore.Candidate.projection` and
  `PraxoCore.Candidate.classify` expose the finite boundary catalog projection.
  Candidate `run.failed` events use it.
- `PraxoCore.Candidate.all_registered_tools!` snapshots registry names at
  assembly time.
- `PraxoCore.Candidate.VERSION` and
  `PraxoCore.Candidate.TARGET_SPEC_VERSION` distinguish candidate API metadata
  and target contract from the unchanged released `SPEC_VERSION`.
