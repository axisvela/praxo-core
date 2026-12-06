# Ruby Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`ruby/v0.6.0` ships the core loop with middleware/lifecycle authorization,
cancellation, stream callbacks, a native SSE parser, bounded parallel tools,
and run-scoped call limits. The Core passes all eleven vector groups, its core
tests, and its public API snapshot. `partial` marks a surface that covers the
vector behavior and common path but not every optional Go hook or provider
adapter.

| Go symbol | Ruby symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo::Models::Message` | parity | P1 |
| `model.Request` | `Praxo::Models::Request` | parity | P1 |
| `model.Response` | `Praxo::Models::Response` | parity | P1 |
| `model.Usage` | `Praxo::Models::Usage` | parity | P1 |
| `tool.Tool` | `Praxo::Agent::FuncTool` | parity | P1 |
| `tool.Registry` | `Praxo::Agent::ToolRegistry` | parity | P1 |
| `tool.SpecProvider` | tool `spec` or `parameters`/`risk` | parity | P1 |
| `event.Event` | `Praxo::Models::Event` | parity | P1 |
| `event.Sink` | `Praxo::Runtime::MultiSink` | partial | P1 |
| `policy.Decision` | `Praxo::Models::Decision` | parity | P1 |
| `policy.PathChecker` | `Praxo::Runtime::PathChecker` | parity | P1 |
| `memory.Store` | `Praxo::Runtime::MemoryStore` | parity | P1 |
| `memory.Record` | `Praxo::Models::MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `Praxo::Runtime::CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `Praxo::Runtime::ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `Praxo::Runtime.estimate_tokens` | parity | P1 |
| `agent.Agent` | `Praxo::Agent::Runner` | parity | P1 |
| `agent.Options` | `Praxo::Agent::AgentOptions` | parity | P1 |
| `agent.New` | `Praxo::Agent::Runner.new` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo::Models::StreamPart` | parity | P2 |
| `agent.StatusCancelled` | `Praxo::Agent::AgentOptions#cancellation`, `AGENT_CANCELLED` | partial | P2 |
| `agent.Options.OnStream` | `Praxo::Agent::AgentOptions#on_stream` | partial | P2 |
| `agent.Options.MaxParallelTools` | `Praxo::Agent::AgentOptions#max_parallel_tools` | partial | P2 |
| `toolcall.ParseToolCall` | `Praxo::Toolcall.parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo::Toolcall.strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo::Toolcall.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo::JsonSchema.validate` | partial | P1 |
| `plugin.ParseManifest` | `Praxo::Plugin.parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo::Middleware::CallLimit` (run-scoped) | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo::Middleware.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo::Middleware::PiiRedactor` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo::Middleware::StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo::Middleware::ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo::Models::Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `Praxo::Agent::INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo::Models::InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions#on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions#on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `Praxo::Candidate::Options#allowed_tools` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo::Candidate::Options#allow_no_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo::Candidate::Options#all_registered_tools!` (assembly-time name snapshot) | partial | P2 |

Core-local utility with no direct Go contract symbol: `Praxo::SSE.parse` parses
OpenAI-compatible server-sent-event text and raises `MODEL_STREAM` for truncated
streams or malformed half packets. Parallel tool execution uses Ruby threads
inside `Praxo::Agent::Runner`; tool implementations remain responsible for their
own thread safety.

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Ruby candidate API version
0.14.0 is opt-in through `require 'praxo/candidate'`, with coherent metadata in
`language/ruby/CANDIDATE_VERSION`, `Praxo::Candidate::VERSION`, and the additive
`language/ruby/api/0.14.0.txt` snapshot. It is not a release or full acceptance.
Migration and remaining gaps: `language/ruby/CHANGELOG.md`.

Candidate public symbol inventory beyond the rows above:

- `Praxo::Candidate::Options` inherits the legacy option surface, with omitted
  scope represented by `nil`, explicit empty scope by `[]`, and independent
  `allow_no_policy` and Ruby-local `allow_all_tools` boolean opt-outs.
- `Praxo::Candidate::Runner#run` revalidates and freezes the effective
  configuration at every entry, including direct construction. It snapshots
  model/Policy/callback references, configuration containers, scoped tool
  bindings, and advertised specs. Referenced service internals remain caller-owned.
- `Praxo::Candidate::Error#category`, `#operation`, and `#projection` supplement
  inherited `#code` and native `#cause`. Projection contains only the three
  bounded classification fields; candidate `run.failed` events use it.
- `Praxo::Candidate::VERSION` and `Praxo::Candidate::TARGET_SPEC_VERSION` distinguish candidate API
  metadata and target contract from the unchanged released `SPEC_VERSION`.

Deterministic candidate protocol: `language/ruby/tests/candidate_test.rb` covers
GOV-01 missing Policy before access; GOV-02 omitted versus empty scope; GOV-03
assembly-time name snapshot; GOV-04 per-entry validation and configuration
freezing; GOV-05 independent opt-outs, configured denial, and retained safety
checks. ERR-01/02 coverage exercises boundary identity independent of message,
native causes, framework identity propagation, untrusted code properties,
provider timeout handling, and privacy projection. This is implementation
evidence only, not requirement acceptance or final-artifact consumer evidence.

`language/ruby/tests/candidate_metadata_test.rb` checks candidate version, parity
symbol inventory, and mappings against the active error catalog using Ruby.
The established API generator supports `--candidate` for the additive snapshot;
default `--check` still verifies the untouched released snapshot. The established
Go `TestSplitParity/ruby` linter continues to validate this inventory.

EXEC-01 through EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy,
execution deadline integration, remote-code handling, secondary-error storage,
and final-artifact consumers remain incomplete or unverified. No 0.3.0 vector
groups or release bindings were added or changed.
