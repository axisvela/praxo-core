# V Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `v/v0.9.0` ships the core loop. The Core passes all eleven
vector groups, its tests, and its public API snapshot. The agent integrates
opt-in PII redaction, structured output, call limits, and tool selection.
`praxo.callback_model` accepts a synchronous consumer function from `Request` to
`!Response`; errors propagate and can trigger `praxo.fallback_model`.
`partial` marks a surface that covers the vector behavior and common path but
not every optional Go hook or provider adapter. Built-in provider integrations,
streaming wire encodings, and plugin hosts are not provided.

| Go symbol | V symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.Message` | parity | P1 |
| `model.Request` | `praxo.Request` | parity | P1 |
| `model.Response` | `praxo.Response` | parity | P1 |
| `model.Usage` | `praxo.Usage` | parity | P1 |
| `tool.Tool` | `praxo.Tool` | parity | P1 |
| `tool.Registry` | `praxo.AgentOptions` | partial | P1 |
| `event.Event` | `praxo.Event` | parity | P1 |
| `event.Sink` | `praxo.Sink` | parity | P1 |
| `policy.Decision` | `praxo.Decision` | parity | P1 |
| `policy.PathChecker` | `praxo.PathChecker` | parity | P1 |
| `memory.Store` | `praxo.MemoryStore` | parity | P1 |
| `memory.Record` | `praxo.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo.run_agent` | parity | P1 |
| `agent.Options` | `praxo.AgentOptions` | parity | P1 |
| `agent.New` | `praxo.agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.validate_schema` | partial | P1 |
| `plugin.ParseManifest` | `praxo.parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.pii_redact` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `praxo.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.interrupt_approve` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.on_interrupt` / `on_interrupt_decision` | parity | P2 |

## Candidate (unreleased, 0.3.0 target)

The `candidate` module is a separate, unpublished opt-in path. It does not change
the released `praxo` 0.10.0 API snapshot, `VERSION`, or the 0.2.0 conformance
binding. See `language/v/CANDIDATE.md`.

Candidate surface (opt-in, unreleased):

- Assembly and controls: `candidate.assemble_candidate`, `candidate.CandidateControls`, `candidate.candidate_controls`.
- Governed entry: `candidate.Candidate.run`.
- Classification: `candidate.CandidateError`, `candidate.candidate_failure`, `candidate.candidate_classify`.
- Projection: `candidate.candidate_project`.
- Target version: `candidate.candidate_target_spec_version`.
