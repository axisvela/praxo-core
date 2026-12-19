# Julia Parity

- Tier: core
- SPEC_VERSION: 0.3.0

`julia/v0.18.0` ships the core loop and releases the execution contract
`SPEC_VERSION` 0.3.0. The Core passes all eleven active vector groups, its core
and named execution tests, its released public API snapshot, and an isolated
packaged consumer. `partial` marks a surface that covers the vector behavior and
common path but not every optional Go hook or provider adapter. `n/a` marks a Go
surface with no Julia equivalent claim.

| Go symbol | Julia symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `AbstractModel` | parity | P1 |
| `model.Message` | `Message` | parity | P1 |
| `model.Request` | `Request` | parity | P1 |
| `model.Response` | `Response` | parity | P1 |
| `model.Usage` | `Usage` | parity | P1 |
| `tool.Tool` | `AbstractTool` | parity | P1 |
| `tool.SpecProvider` | `tool_spec` | parity | P1 |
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
| `agent/middleware.PIIFieldPolicy` | `PII_FIELD_KEEP` | parity | P1 |
| `agent/middleware.PIIBlockPolicy` | `PiiBlockPolicy` | parity | P1 |
| `agent/middleware.DefaultPIIBlockPolicy` | `PiiBlockPolicy` | parity | P1 |
| `agent/middleware.PIIMiddlewareWithBlockPolicy` | `PiiMiddleware` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `ToolSelectionMiddleware` | parity | P1 |
| `agent/hitl.Interrupt` | `Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `PraxoCore.Candidate.Options.scope` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `PraxoCore.Candidate.Options.allow_no_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `PraxoCore.Candidate.all_registered_tools!` (assembly-time name snapshot) | parity | P2 |
| `agent.Options.ModelMiddleware` | `PraxoCore.AgentOptions.model_middleware` (shared stream/non-stream order) | parity | P2 |
Tool-result observation hook: `PraxoCore.Candidate.Options.on_tool_result` (bounded batch observer; EXEC-03).

Core-local utility with no direct Go contract symbol: `PraxoCore.AgentRuntime.generate_stream`
selects a provider's declared streaming method; candidate execution treats the
generic buffered fallback as unsupported streaming instead of delivery failure.

Released execution acceptance (not additional Go symbols):

- EXEC-01 effective call history: `PraxoCore.Candidate.run` records the final
  authorized name, id and arguments and pairs each result by the effective id;
  HITL edit and middleware replacement rewrite history without mutating the
  original proposal.
- EXEC-02 model middleware ordering: `PraxoCore.AgentOptions.model_middleware`
  applies the same declared ordering to streaming and non-streaming calls.
- EXEC-03 batch outcome observation: `PraxoCore.Candidate.Options.on_tool_result`
  observes every started batch outcome after an earlier failure.
- EXEC-04 cancellation/terminal ordering: `PraxoCore.Candidate.Cancellation` and
  the terminal-commit path produce one terminal event; accepted pre-commit
  cancellation is not lost.
- EXEC-05 primary error precedence: the first execution error survives cleanup
  and reporting callback failures.
- EXEC-06 completion delivery: a `run.completed` delivery failure is reported as
  `SINK_DELIVERY_FAILED` without an opposite `run.failed`.
- ERR-03 effect certainty: `PraxoCore.Candidate.effects`,
  `PraxoCore.Candidate.outcome`, `PraxoCore.Candidate.with_effect` and
  `PraxoCore.Candidate.effect_certainty`; `committed`, `no-effect` and `unknown`
  stay independent of the reason code and retry needs explicit safety.
- OBS-01 bounded metric labels: `PraxoCore.Candidate.metric_labels` accepts only
  `code`, `category` and `operation` and rejects correlation ids, messages, tool
  names, URLs, arguments and causes.
- Metrics exporter emission, durable effects, exactly-once execution,
  secondary-error storage, execution-deadline integration, remote-code handling
  and full Go hook parity remain documented gaps, not accepted here.

## Execution 0.3.0 Release

Julia package `0.14.0` releases contract `SPEC_VERSION` 0.3.0. The stable
governed entry is `PraxoCore.Candidate`, with coherent metadata in
`PraxoCore.Candidate.VERSION`, `PraxoCore.Candidate.RELEASED_SPEC_VERSION` and
`PraxoCore.Candidate.TARGET_SPEC_VERSION`, and the released
`language/julia/api/0.14.0.txt` snapshot. Migration and remaining boundaries:
`language/julia/CHANGELOG.md` and `language/julia/CANDIDATE.md`.

Released public symbol inventory beyond the rows above:

- `PraxoCore.Candidate.Options` wraps the legacy option surface, with omitted
  scope represented by `nothing`, explicit empty scope by `String[]`, independent
  `allow_no_policy` and `allow_all_tools` boolean opt-outs, a `cancellation`
  signal, and a bounded `on_tool_result` observer.
- `PraxoCore.Candidate.Runner` revalidates and copies the effective
  configuration at every `run` entry, including direct construction. It snapshots
  model, Policy and callback references, configuration containers, scoped tool
  bindings, and advertised specs. Referenced service internals remain
  caller-owned.
- `PraxoCore.Candidate.ExecutionFailure` exposes `code`, `category`, `operation`,
  a native `cause`, and independent `effect_certainty` / `retry_authorized`
  fields. `PraxoCore.Candidate.projection`, `classify`, `effects`, `outcome`,
  `with_effect` and `metric_labels` expose the finite boundary catalog,
  projection, effect certainty and bounded metric labels.
- `PraxoCore.Candidate.all_registered_tools!` snapshots registry names at
  assembly time.
- `PraxoCore.Candidate.Cancellation`, `request!` and `is_requested` provide the
  cancellation signal used by the terminal-commit ordering.

Deterministic protocol: `language/julia/test/candidate.jl` and
`language/julia/test/candidate_errors.jl` cover GOV-01 through GOV-05 and
ERR-01/02. `language/julia/test/execution.jl`, included by
`language/julia/test/runtests.jl`, adds named native tests for EXEC-01 through
EXEC-06, ERR-03, and OBS-01. `language/julia/conformance/run.jl` targets 0.3.0.
The isolated packaged consumer stages the package outside the checkout and
checks allow and deny governance.

The API generator's default `--check` verifies released `api/0.14.0.txt`, which
now includes the stable `Candidate.*` symbols. `--candidate` remains available
for the separate `api/candidate-0.14.0.txt` inventory.

Release binding note (BLOCKED by scope): the shared
`spec/implementation-bindings.json` and `spec/languages.md` still map Julia to
`julia/v0.12.0` under contract 0.2.0. Updating those shared files is a release
operator step outside this per-SDK change; the Julia conformance, parity and
runtime here target 0.3.0.

Honest gaps remain `partial` above: the legacy `Agent`/`AgentOptions` path stays
permissive, service objects remain caller-owned mutable dependencies, the
candidate does not own a parallel scheduler (batch outcomes are observed
sequentially), and there is no exporter pipeline, durable effect ledger or
exactly-once execution.
