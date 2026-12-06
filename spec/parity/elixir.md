# Elixir Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `elixir/v0.12.0` ships the core loop with middleware/lifecycle
authorization, cancellation, stream callbacks, a native SSE parser, bounded
parallel tools, and run-scoped call limits. The Core passes all eleven vector
groups, its tests, and its public API snapshot. The agent integrates opt-in PII
redaction, structured output, call limits, and tool selection; fallback models
are supported. `partial` marks a surface that covers the vector behavior and
common path but not every optional Go hook or provider adapter. Built-in
provider configuration and plugin hosts are not provided. A synchronous function
can serve as a consumer-supplied model and participate in fallback; provider
state is managed externally and exceptions are not converted to model errors.
Erlang has its own native Core loop under `language/erlang`.

Local tests, conformance, and the API snapshot passed with Elixir 1.20.4 and
Erlang/OTP 29. The `elixir-conformance` remote job passed for the integrated
middleware commit. Toolchain and check instructions are recorded in
`language/elixir/SETUP.md`.

| Go symbol | Elixir symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo.Message` | parity | P1 |
| `model.Request` | `Praxo.Request` | parity | P1 |
| `model.Response` | `Praxo.Response` | parity | P1 |
| `model.Usage` | `Praxo.Usage` | parity | P1 |
| `tool.Tool` | `Praxo.Tool` | parity | P1 |
| `tool.Registry` | `Praxo.AgentOptions` | partial | P1 |
| `tool.SpecProvider` | tool `parameters` | parity | P1 |
| `event.Event` | `Praxo.Event` | parity | P1 |
| `event.Sink` | `Praxo.Sink` | parity | P1 |
| `policy.Decision` | `Praxo.Decision` | parity | P1 |
| `policy.PathChecker` | `Praxo.PathChecker` | parity | P1 |
| `memory.Store` | `Praxo.MemoryStore` | parity | P1 |
| `memory.Record` | `Praxo.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `Praxo.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `Praxo.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `Praxo.Runtime.estimate_tokens` | parity | P1 |
| `agent.Agent` | `Praxo.Agent.run_agent` | parity | P1 |
| `agent.Options` | `Praxo.AgentOptions` | parity | P1 |
| `agent.New` | `Praxo.Agent.new_agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo.StreamPart` | parity | P2 |
| `agent.StatusCancelled` | `Praxo.AgentOptions.cancellation`, `AGENT_CANCELLED` | partial | P2 |
| `agent.Options.OnStream` | `Praxo.AgentOptions.on_stream` | partial | P2 |
| `agent.Options.MaxParallelTools` | `Praxo.AgentOptions.max_parallel_tools` | partial | P2 |
| `toolcall.ParseToolCall` | `Praxo.ToolCallParser.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo.ToolCallParser.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo.ToolCallParser.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo.JsonSchema.validate` | partial | P1 |
| `plugin.ParseManifest` | `Praxo.Plugin.parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo.Middleware.call_limit` (run-scoped) | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo.Agent.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo.Middleware.pii_redact` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo.Middleware.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo.Interrupt` | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions.on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `Praxo.Candidate.Options.allowed_tools` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo.Candidate.Options.allow_no_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo.Candidate.Options.all_registered_tools/1` (assembly-time name snapshot) | partial | P2 |
| `agent.Agent.Run` | `Praxo.Candidate.Runner.run` (candidate entry validation and configuration copy) | partial | P2 |

Core-local utility with no direct Go contract symbol: `Praxo.SSE.parse` parses
OpenAI-compatible server-sent-event text and returns `MODEL_STREAM` for
truncation or malformed half packets. Parallel tool execution uses `Task.async`
inside `Praxo.Agent`; tool functions remain responsible for their own process
safety.

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Elixir candidate API version
0.14.0 is opt-in through `Praxo.Candidate`, with coherent metadata in
`language/elixir/CANDIDATE_VERSION`, `Praxo.Candidate.version/0`, and the
additive `language/elixir/api/0.14.0.txt` snapshot. It is not a release or full
acceptance. Migration and remaining gaps: `language/elixir/CANDIDATE.md`.

Candidate public symbol inventory beyond the rows above:

- `Praxo.Candidate.Options` mirrors the legacy option surface, with omitted
  scope represented by `nil`, explicit empty scope by `[]`, and independent
  `allow_no_policy` and `allow_all_tools` boolean opt-outs.
  `Praxo.Candidate.Options.all_registered_tools/1` snapshots current registry
  names at assembly.
- `Praxo.Candidate.Runner.run/3` revalidates and copies the effective
  configuration at every entry. It snapshots model/Policy/callback references,
  scoped tool bindings, advertised specs and budgets. Referenced service
  internals remain caller-owned.
- `Praxo.Candidate.Error` exposes `code`, `category`, `operation`, `cause` and
  `projection/1`. Projection contains only the three bounded classification
  fields; candidate `run.failed` events use it.
- `Praxo.Candidate.Boundary.classify/2`, `error_for_code/2` and `call/2` provide
  the finite boundary table and stable catalog codes without message parsing.
- `Praxo.Candidate.version/0` and `Praxo.Candidate.target_spec_version/0`
  distinguish candidate API metadata and target contract from the unchanged
  released `SPEC_VERSION`.

Deterministic candidate protocol: `language/elixir/tests/candidate_test.exs`,
included by `language/elixir/tests/run_tests.exs`, covers GOV-01 missing Policy
before access; GOV-02 omitted versus explicit empty scope; GOV-03 assembly-time
name snapshot; GOV-04 per-entry validation and configuration snapshot; GOV-05
independent opt-outs, configured denial, and retained selector, cancellation and
resource limits. ERR-01/02 coverage exercises boundary identity independent of
message, native causes, framework identity propagation, untrusted code
properties, provider failure handling, unsupported streaming versus delivery
failure, and privacy projection. This is implementation evidence only, not
requirement acceptance or final-artifact consumer evidence.

The established API generator supports `--candidate` for the additive snapshot;
default `--check` still verifies the untouched released snapshot. EXEC-01 through
EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy, execution deadline
integration, remote-code handling, secondary-error storage, and final-artifact
consumers remain incomplete or unverified. No 0.3.0 vector groups or release
bindings were added or changed.
