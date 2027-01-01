# Perl Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source `perl/v0.23.1` (version `0.23.1`, source tag not created yet (staged in source metadata)) ships the core loop and execution contract 0.4.0
governance, native portable configuration/MCP, and governed delegation.
The Core passes all eleven vector groups at `SPEC_VERSION` 0.4.0,
its native test suite, and its public API snapshot, which
now includes the previously candidate-only symbols. `partial` marks a surface
that covers the vector behavior and common path but not every optional Go hook
or provider adapter.

| Go symbol | Perl symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo::Models::message` | parity | P1 |
| `model.Request` | `Praxo::Models::request` | parity | P1 |
| `model.Response` | `Praxo::Models::response` | parity | P1 |
| `model.Usage` | `Praxo::Models::usage` | parity | P1 |
| `tool.Tool` | `Praxo::Agent::FuncTool` | parity | P1 |
| `tool.Registry` | `Praxo::Agent::ToolRegistry` | parity | P1 |
| `tool.SpecProvider` | `Praxo::Agent::ToolRegistry` `spec` method | parity | P1 |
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
| `agent.New` | `Praxo::Agent::Agent::new`; governed `Praxo::Candidate::Runner::new`; native `Praxo::Contract04::Config::load`, `validate`, `Praxo::Contract04::Assembly::new` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo::Models::stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `Praxo::Toolcall::parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo::Toolcall::strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo::Toolcall::parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo::JsonSchema::validate` | partial | P1 |
| `plugin.ParseManifest` | `Praxo::Plugin::parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo::Middleware::CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo::Middleware::fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo::Middleware::PiiRedactor` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `Praxo::Runtime::PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo::Middleware::StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo::Middleware::ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo::Models::interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `Praxo::Models::INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo::Models::interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions.on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `Praxo::Candidate::Options` `allowed_tools` (`undef` omitted, `[]` empty, names) | parity | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo::Candidate::Options` `allow_no_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo::Candidate::Options::all_registered_tools` (assembly-time name snapshot) | parity | P2 |
| `agent.Options.ModelMiddleware` | `Praxo::Candidate::Options` `model_middleware` | parity | P2 |
| `agent/types.ModelMiddleware` | `Praxo::Candidate::Options` `model_middleware` ordered wrappers | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `Praxo::Candidate::Options` `on_tool_result` | parity | P2 |
| `agent.Agent.Run` | `Praxo::Candidate::Runner::run`, `Praxo::Candidate::Error`, `Praxo::Candidate::Boundary::classify`, `Praxo::Candidate::Boundary::project`; `Praxo::Contract04::Assembly::run`, `report`, `revision`, `release`, `cleanup_errors` with revision pinning and owned lease cleanup | parity | P2 |
| `agent/governeddelegation.Manager` | Explicit `Praxo::Contract04::Delegation::new`, `root`, `snapshot`, `reserve`, `dispatch`, `release`, `call`; trusted root ledger and opaque parent handles | partial | P2 |
| `agent/governeddelegation.Manager.Launch` | `Praxo::Contract04::Delegation::launch`, `run_agent`, `run_next`; frozen scope and parent policy chain, shared budgets, bounded queue | partial | P2 |
| `agent/governeddelegation.Manager.Cancel` | `Praxo::Contract04::Delegation::cancel`; cascading cancellation and pre-dispatch reservation release | parity | P2 |
| `agent/governeddelegation.Manager.Wait` | `Praxo::Contract04::Delegation::task`; copied task status and runner-entry count | partial | P2 |

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `Praxo::Lifecycle` kind names | partial | P2 |
| `agent.LifecyclePhase` | `Praxo::Lifecycle` event phase | partial | P2 |
| `agent.LifecycleOutcome` | `Praxo::Lifecycle::outcome` | partial | P2 |
| `agent.LifecycleError` | `Praxo::Lifecycle::classify` | partial | P2 |
| `agent.LifecycleEvent` | `Praxo::Lifecycle` observer event | partial | P2 |
| `agent.LifecycleObserver` | `lifecycle_observer` option / `observe_lifecycle` | partial | P2 |
| `agent.Options.Lifecycle` | `Praxo::Adapters::OtelLifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `Praxo::Adapters::OtelLifecycle::inject` / correlation validation | partial | P2 |
| `correlation.FormatTraceParent` | `Praxo::Adapters::OtelLifecycle::inject` | partial | P2 |
| `correlation.ParseTraceState` | `Praxo::Correlation::Propagation::validate_tracestate` | partial | P2 |

`tests/lifecycle.pl` runs from the regular suite and covers native and governed runs, provider retries, batch denial, cancellation, timeout, observer isolation and bounded OTLP export. Local verification passed 985 core assertions, conformance and the API snapshot. The shared MSVC-free Perl runtime was used; no live collector is claimed.

## Execution Contract 0.4.0

The native entry points above execute 11 common active governance vectors,
40 isolated config manifests, 8 MCP configuration scenarios and 17 delegation
traces. The Go-only `on-tool-call` seam is unsupported (one excluded, not pass).
`tests/spec04_governance.pl` exercises the public governed Runner including
approval mutation rejection, explicit edits, policy errors and final-call history.
`tests/spec04_config.pl` calls the real loader for every fixture and verifies
legacy 0.3 acceptance and 0.4 rejection, strict numeric parsing and allow/deny.
`tests/spec04_agent.pl` runs real child Agents with shared model/tool budgets,
inherited policy, frozen identities, queue cancellation and 12 concurrent Perl
ithreads competing for exactly three admissions; admitted tasks complete.
`tests/run_spec04_mcp.py` exercises real stdio framing/reaping and native
loopback HTTP MCP allow/deny/rollback with session DELETE cleanup.
`tests/run_spec04_artifact_consumer.py` builds a manifest-based archive, installs
through MakeMaker outside the checkout, checks origins and runs all native
suites, transport tests and a missing-runtime-file negative control.

The root host supplies all budgets, maxDepth, tool ceiling, policy chain and
registry. Child JSON cannot inject parent handles or reset budgets/depth/policy.
The ledger uses `threads::shared` locking; callback policies must be available
in the executing interpreter or fail closed. Queue workers run one Agent at a
time through `run_next`; thread-safe admission is not parallel tool execution.
Non-ithreads Perl and non-Windows operating systems have not been runtime tested.
CPAN publication is recorded separately from the staged source tag not created.

## Execution Contract 0.3.0

`Praxo::Candidate::Options` and `Praxo::Candidate::Runner` are the released
governed entry point; the `Praxo::Agent` entry point remains the legacy
permissive compatibility path. This section records the historical 0.3.0
governance foundation; current source version is 0.21.0 and contract is 0.4.0.

Candidate public symbol inventory beyond the rows above:

- `Praxo::Candidate::Options` inherits the legacy option surface, with omitted
  scope represented by `undef`, explicit empty scope by `[]`, and independent
  `allow_no_policy` and `allow_all_tools` boolean opt-outs.
- `Praxo::Candidate::Runner::run` revalidates and copies the effective
  configuration at every entry, including direct construction. It snapshots the
  model, Policy and callback references, configuration containers, scoped tool
  bindings, advertised specs, model middleware wrappers, middleware callbacks
  and tool-result observers. Referenced service internals remain caller-owned.
- `Praxo::Candidate::Options` `model_middleware` is the declared model
  middleware seam. Streaming and non-streaming calls compose the same ordered
  wrappers around one base handler.
- Perl partitions calls into batches of `max_parallel_tools`, but executes each
prepared tool in the batch sequentially; no native threads or workers are
created. `Praxo::Candidate::Options` `on_tool_result` observes every started tool
  outcome, including outcomes that follow an earlier failure in the same batch.
- `Praxo::Candidate::Error` adds `category`, `operation`, `cause` and
  `projection` to the inherited `code` and native cause. Projection contains
  only the three bounded classification fields; candidate `run.failed` events
  use it.
- `Praxo::Candidate::Error::outcome` and `Praxo::Execution::outcome` expose
  execution state, reason code, effect certainty in `committed`, `no-effect` or
  `unknown`, and `retry_authorized`. Certainty defaults to `unknown`; a code
  never authorizes retry. Retry requires explicitly verified effects plus
  explicit retry safety.
- `Praxo::Candidate::Error::metric_labels` and
  `Praxo::Execution::metric_labels` allow only `code`, `category` and
  `operation`. Run/session identifiers, messages, tool names, URLs, arguments
  and causes are rejected.
- `Praxo::Candidate::VERSION` tracks 0.21.0; its historical
  `TARGET_SPEC_VERSION` remains 0.3.0, as does the legacy portable loader.

Requirement acceptance:

- GOV-01 parity: missing Policy rejects with `AGENT_POLICY_REQUIRED` before any
  event, Policy, model access or tool access unless independently and explicitly
  opted out.
- GOV-02 parity: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; an
  explicit empty scope is valid and advertises and permits zero tools.
- GOV-03 parity: `all_registered_tools` snapshots registry names at assembly; a
  later registration cannot widen permission.
- GOV-04 parity: every governed `run` entry revalidates and copies effective
  configuration, including direct construction.
- GOV-05 parity: Policy and tool-scope opt-outs are independent and do not
  disable each other, Policy, approval, selector or resource checks.
- EXEC-01 parity: middleware replacement, in-place edits, approval edits and
  approval responses rewrite the recorded assistant tool calls to the final
  authorized id/name/arguments, pair results by the effective id, and leave the
  original proposal unmutated.
- EXEC-02 parity: streaming and non-streaming model calls use the same declared
  model middleware ordering.
- EXEC-03 parity: every started batch outcome is observed, including a later
  success after an earlier failure, while the first tool error stays primary.
- EXEC-04 parity: accepted pre-commit cancellation prevents completion and emits
  exactly one terminal event; a committed completion is not overwritten.
- EXEC-05 parity: the first primary execution error survives failing cleanup and
  reporting callbacks.
- EXEC-06 parity: a failed `run.completed` delivery reports
  `SINK_DELIVERY_FAILED` at `sink.emit` without emitting an opposite
  `run.failed`.
- ERR-01/ERR-02 parity: covered boundaries expose a stable code without parsing
  messages; native causes remain local and the default projection contains only
  `code`, `category` and `operation`.
- ERR-03 parity: execution state, reason and effect certainty stay independent;
  cancellation, deadline and generic timeout leave certainty `unknown`; no code
  infers an effect or authorizes retry.
- OBS-01 parity: metric labels are limited to `code`, `category` and
  `operation`; correlation ids, messages, tool names, URLs, arguments and causes
  are rejected.
- SPEC-01: no optional capability is reported as supported beyond the behavior
  exercised here.

Deterministic native protocol: `language/perl/tests/execution.pl`, included by
`language/perl/tests/run.pl`, contains named native tests
`_exec01_effective_call_history`, `_exec02_model_middleware_ordering`,
`_exec03_batch_outcome_observation`, `_exec04_cancellation_commit_ordering`,
`_exec05_primary_error_precedence`, `_exec06_completion_delivery_failure`,
`_err03_effect_certainty` and `_obs01_metric_labels`. GOV-01 through GOV-05 and
ERR-01/ERR-02 remain covered by `language/perl/tests/candidate.pl`.

The current API snapshot is `language/perl/api/0.21.0.txt`; the default
`api-snapshot.pl --check` verifies it, including the promoted candidate and
execution symbols. The conformance runner selects the active 0.4.0 vector
directory through the bound `SPEC_VERSION`.

Remaining gaps stay partial rather than claimed: full exporter privacy for
arbitrary application sinks, distributed ledgers, and live provider verification.
Source tags and CPAN publication remain separate from those gaps. The Go reference tests remain
reference evidence; the native Perl tests above establish the Perl behavior.
