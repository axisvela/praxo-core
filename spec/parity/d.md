# D Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`d/v0.7.0` ships the core loop. The Core passes all eleven vector groups, its
tests, and its public API snapshot. `partial` marks a surface that covers the
vector behavior and common path but not every optional Go hook or provider
adapter.

| Go symbol | D symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.models.Message` | parity | P1 |
| `model.Request` | `praxo.models.Request` | parity | P1 |
| `model.Response` | `praxo.models.Response` | parity | P1 |
| `model.Usage` | `praxo.models.Usage` | parity | P1 |
| `tool.Tool` | `praxo.agent.Tool` | parity | P1 |
| `tool.Registry` | `praxo.agent.Registry` | parity | P1 |
| `event.Event` | `praxo.models.Event` | parity | P1 |
| `event.Sink` | `praxo.runtime.EventSink` | partial | P1 |
| `policy.Decision` | `praxo.models.Decision` | parity | P1 |
| `policy.PathChecker` | `praxo.runtime.PathChecker` | parity | P1 |
| `memory.Store` | `praxo.runtime.MemoryStore` | parity | P1 |
| `memory.Record` | `praxo.models.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.runtime.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.runtime.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.runtime.estimateTokens` | parity | P1 |
| `agent.Agent` | `praxo.agent.Agent` | parity | P1 |
| `agent.Options` | `praxo.agent.AgentOptions` | parity | P1 |
| `agent.New` | `praxo.agent.runAgent` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.models.streamKinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.toolcall.parseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.toolcall.stripMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.toolcall.parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.jsonschema.validate` | partial | P1 |
| `plugin.ParseManifest` | `praxo.plugin.parseManifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `ProcessHost` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.middleware.CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.middleware.fallbackModel` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.middleware.PiiRedactor` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.middleware.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.middleware.ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `praxo.hitl.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.hitl.INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.hitl.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.hitl.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo.agent.AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |

## Execution Candidate (Unreleased)

`language/d` adds an opt-in candidate toward execution contract 0.3.0 without
changing the shipped 0.2.0 binding, `SPEC_VERSION`, or the permissive default
path. `CANDIDATE_VERSION` and the separate API snapshot identify the candidate
surface. These rows are not an acceptance claim.

| Go symbol | D symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.Options.Scope` | `praxo.candidate.Options.toolScope`, `toolScopeProvided` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `praxo.candidate.Options.allowNoPolicy` (opt-in candidate only) | partial | P2 |
| `agent.Options.RequirePolicy` | `praxo.candidate.Options.requirePolicy` (opt-in candidate only) | partial | P2 |
| `agent.Options.RequireToolScope` | `praxo.candidate.Options.requireToolScope` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `praxo.candidate.Options.allRegisteredTools` (assembly-time name snapshot, opt-in candidate only) | partial | P2 |
| `agent.Agent.Run` | `praxo.candidate.Runner.run`, `praxo.candidate.CandidateError`, `classify`, `boundaryCall`, `projection` (opt-in candidate only) | partial | P2 |
| `agent.Options.OnDelta` | `praxo.candidate.Options.onDelta`, `MODEL_OPERATION_UNSUPPORTED` / `STREAM_DELIVERY_FAILED` (opt-in candidate only) | partial | P2 |

The candidate adds `praxo.candidate.Options` and `praxo.candidate.Runner` while
the released `praxo.agent.Agent` path remains unchanged. Run-entry validation
covers GOV-01 through GOV-05; `CandidateError` retains a native local cause and
exposes only the `{code, category, operation}` projection. Candidate
`run.failed` events use that projection. Unsupported streaming is distinct from
stream delivery failure. See `language/d/CANDIDATE.md` and
`language/d/CHANGELOG.md` for migration, evidence and remaining gaps.
