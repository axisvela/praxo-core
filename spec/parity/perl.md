# Perl Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`perl/v0.3.0` ships the core loop. The Core passes all eleven vector groups, its
test suite, and its public API snapshot. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter.

| Go symbol | Perl symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo::Models::message` | parity | P1 |
| `model.Request` | `Praxo::Models::request` | parity | P1 |
| `model.Response` | `Praxo::Models::response` | parity | P1 |
| `model.Usage` | `Praxo::Models::usage` | parity | P1 |
| `tool.Tool` | `Praxo::Agent::FuncTool` | parity | P1 |
| `tool.Registry` | `Praxo::Agent::ToolRegistry` | parity | P1 |
| `tool.SpecProvider` | `Praxo::Agent::FuncTool` parameters/risk | partial | P1 |
| `event.Event` | `Praxo::Models::event` | parity | P1 |
| `event.Sink` | `Praxo::Runtime::MultiSink` | partial | P1 |
| `policy.Decision` | `Praxo::Models::decision` | parity | P1 |
| `policy.PathChecker` | `Praxo::Runtime::PathChecker` | parity | P1 |
| `memory.Store` | `Praxo::Runtime::MemoryStore` | parity | P1 |
| `memory.Record` | `Praxo::Models::memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `Praxo::Runtime::CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `Praxo::Runtime::ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `Praxo::Runtime::estimate_tokens` | parity | P1 |
| `agent.Agent` | `Praxo::Agent::Agent` | parity | P1 |
| `agent.Options` | `Praxo::Agent::AgentOptions` | parity | P1 |
| `agent.New` | `Praxo::Agent::Agent::new` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo::Models::stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `Praxo::Toolcall::parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo::Toolcall::strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo::Toolcall::parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo::JsonSchema::validate` | partial | P1 |
| `plugin.ParseManifest` | `Praxo::Plugin::parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo::Middleware::CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo::Middleware::fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo::Middleware::PiiRedactor` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo::Middleware::StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo::Middleware::ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo::Models::interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `Praxo::Models::INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo::Models::interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions.on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `Praxo::Candidate::Options` `allowed_tools` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo::Candidate::Options` `allow_no_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo::Candidate::Options::all_registered_tools` (assembly-time name snapshot) | partial | P2 |
| `agent.Agent.Run` | `Praxo::Candidate::Runner::run`, `Praxo::Candidate::Error`, `Praxo::Candidate::Boundary::classify`, `Praxo::Candidate::Boundary::project` limited candidate entry validation, configuration copy and boundary classification | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. The opt-in Perl candidate API
version is 0.11.0, entered through `use Praxo::Candidate`, with metadata in
`language/perl/CANDIDATE_VERSION`, `Praxo::Candidate::VERSION` and
`Praxo::Candidate::TARGET_SPEC_VERSION`. It is not a release or full acceptance.
Migration and remaining gaps: `language/perl/CANDIDATE.md`.

Candidate public symbol inventory beyond the rows above:

- `Praxo::Candidate::Options` inherits the legacy option surface, with omitted
  scope represented by `undef`, explicit empty scope by `[]`, and independent
  `allow_no_policy` and `allow_all_tools` boolean opt-outs.
  `all_registered_tools` snapshots registry names at assembly.
- `Praxo::Candidate::Runner::run` revalidates and copies the effective
  configuration at every entry, including direct construction. It snapshots the
  model, Policy and callback references, configuration containers, scoped tool
  bindings and advertised specs. Referenced service internals remain caller-owned.
- `Praxo::Candidate::Error` adds `category`, `operation`, `cause` and
  `projection` to the inherited `code` and native cause. Projection contains only
  the three bounded classification fields; candidate `run.failed` events use it.
- `Praxo::Candidate::Boundary::classify` preserves trusted framework identity
  and classifies otherwise unknown native failures at their owning boundary;
  `project` fails closed to `EXECUTION_INTERNAL`.
- `Praxo::Candidate::VERSION` and `Praxo::Candidate::TARGET_SPEC_VERSION`
  distinguish candidate API metadata and target contract from the unchanged
  released `SPEC_VERSION`.

Deterministic candidate protocol: `language/perl/tests/candidate.pl`, included by
`language/perl/tests/run.pl`, covers GOV-01 missing Policy before access; GOV-02
omitted versus empty scope; GOV-03 assembly-time name snapshot; GOV-04 per-entry
validation and configuration copying; GOV-05 independent opt-outs, configured
denial and retained safety checks. ERR-01/02 coverage exercises boundary identity
independent of message, native causes, framework identity propagation, untrusted
code properties, provider timeout handling, privacy projection, tool-result
serialization, reporting-failure precedence and completion-delivery safeguards.
This is implementation evidence only, not requirement acceptance or
final-artifact consumer evidence.

The default `api-snapshot.pl --check` still verifies the untouched released
`api/0.10.0.txt`; candidate modules live outside that snapshot. EXEC-01 through
EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy, execution deadline
integration, remote-code handling, secondary-error storage, and final-artifact
consumers remain incomplete or unverified. No 0.3.0 vector groups or release
bindings were added or changed.
