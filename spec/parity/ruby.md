# Ruby Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source `0.27.0` (source tag `ruby/v0.27.0`, source tag not created yet; staged in source metadata)
ships the core loop with middleware/lifecycle authorization,
cancellation, stream callbacks, a native SSE parser, bounded parallel tools,
run-scoped call limits, the released 0.4.0 governance path, and public native
0.4.0 portable configuration and governed delegation entry points under
`Praxo::Contract04`. The Core passes all eleven vector groups at
`SPEC_VERSION` 0.4.0, its core tests, the candidate, contract04 and
execution-contract tests, and its public API snapshot.
`partial` marks a surface that covers the vector behavior and common path but
not every optional Go hook or provider adapter.

| Go symbol | Ruby symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo::Models::Message` | parity | P1 |
| `model.Request` | `Praxo::Models::Request` | parity | P1 |
| `model.Response` | `Praxo::Models::Response` | parity | P1 |
| `model.Usage` | `Praxo::Models::Usage` | parity | P1 |
| `tool.Tool` | `Praxo::Agent::FuncTool` | parity | P1 |
| `tool.Registry` | `Praxo::Agent::ToolRegistry` | parity | P1 |
| `tool.SpecProvider` | `Praxo::Agent::SpecProvider` | parity | P1 |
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
| `agent/middleware.PIIRedactedSink` | `Praxo::Runtime::PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo::Middleware::StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo::Middleware::ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo::Models::Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `Praxo::Agent::INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo::Models::InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions#on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions#on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `Praxo::Candidate::Options#allowed_tools` (nil omitted, `[]` empty, names) | parity | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo::Candidate::Options#allow_no_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo::Candidate::Options#all_registered_tools!` (assembly-time name snapshot) | parity | P2 |
| `agent.Options.ModelMiddleware` | `Praxo::Agent::AgentOptions#model_middleware` | parity | P2 |
| `agent/types.ModelMiddleware` | `Praxo::Agent::AgentOptions#model_middleware` ordered wrappers | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `Praxo::Agent::AgentOptions#on_tool_result` | parity | P2 |

Core-local utility with no direct Go contract symbol: `Praxo::SSE.parse` parses
OpenAI-compatible server-sent-event text and raises `MODEL_STREAM` for truncated
streams or malformed half packets. Parallel tool execution uses Ruby threads
inside `Praxo::Agent::Runner`; tool implementations remain responsible for their
own thread safety.

## Lifecycle Observation 0.5.0

| Go symbol | Ruby symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `Praxo::Lifecycle::KINDS` | partial | P2 |
| `agent.LifecyclePhase` | `Praxo::Lifecycle::Event#phase` (`start` / `end`) | parity | P2 |
| `agent.LifecycleOutcome` | `Praxo::Lifecycle::OUTCOMES`, `.outcome` | partial | P2 |
| `agent.LifecycleError` | `Praxo::Lifecycle::ErrorClass`, `.classify` | partial | P2 |
| `agent.LifecycleEvent` | `Praxo::Lifecycle::Event` | partial | P2 |
| `agent.LifecycleObserver` | `#observe_lifecycle` / callable observer | partial | P2 |
| `agent.Options.Lifecycle` | `AgentOptions#lifecycle`, `Adapters::OtelLifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `Adapters::OtelW3CPropagator#extract`, `Adapters::OtelTraceContext` | partial | P2 |
| `correlation.FormatTraceParent` | `Adapters::OtelW3CPropagator#inject` | partial | P2 |
| `correlation.ParseTraceState` | `Adapters::OtelW3CPropagator` strict tracestate validation | partial | P2 |

`tests/lifecycle_otel_test.rb` runs standalone, from `tests/run.rb`, and in the
isolated built-gem consumer. Coverage includes legacy/governed Agent execution,
retry attempts under one model action, thread-propagated parallel tool identity,
authorization-denied prepared actions without attempts, HITL respond without
effects, cancellation/deadline outcomes, privacy, bounded metrics and queues,
explicit export failure/retry, W3C context and links, and a local OTLP/HTTP receiver.
The optional adapter-only `Adapters::OtelLegacyProjectionDedup` suppresses
covered/duplicate legacy events. This is local evidence, not external collector
acceptance or complete Go lifecycle feature parity.

## Execution Contract 0.4.0

`ruby/v0.27.0` binds to `SPEC_VERSION` 0.4.0. `Praxo::Contract04` provides the
public native 0.4.0 governance path (all 11 common `v1.json` vectors on the real
Agent path), portable configuration and host-bound MCP validation/preflight/
lifecycle (`ConfigLoader`, `ConfigAssembler`, `ConfigPreflight`), and governed
delegation with root-owned budgets (`DelegationNode`, `DelegationManager`).
Native tests cover 40 config-manifest cases, 8 MCP scenarios, 17 delegation
traces, lifecycle and real concurrent admission/cancellation, plus the packaged
gem consumer gate. The legacy candidate path stays bound to 0.3.0.

## Execution Contract 0.3.0

Ruby releases the governance and candidate symbols as part of the 0.16.0 API,
bound to `SPEC_VERSION` 0.3.0. `Praxo::Candidate::Options` and
`Praxo::Candidate::Runner` provide the released governed entry point; the
`Praxo::Agent` entry point remains the legacy permissive compatibility path.

Candidate public symbol inventory beyond the rows above:

- `Praxo::Candidate::Options` inherits the legacy option surface, with omitted
  scope represented by `nil`, explicit empty scope by `[]`, and independent
  `allow_no_policy` and Ruby-local `allow_all_tools` boolean opt-outs.
- `Praxo::Candidate::Runner#run` revalidates and freezes the effective
  configuration at every entry, including direct construction. It snapshots
  model/Policy/callback references, configuration containers, scoped tool
  bindings, advertised specs, model middleware wrappers, and tool-result
  observers. Referenced service internals remain caller-owned.
- `Praxo::Agent::AgentOptions#model_middleware` is the declared model middleware
  seam. Both streaming and non-streaming model calls compose the same ordered
  wrappers around one base handler.
- `Praxo::Agent::AgentOptions#on_tool_result` observes every started tool
  outcome, including outcomes that follow an earlier failure in the same batch.
- `Praxo::Candidate::Error#category`, `#operation`, and `#projection` supplement
  inherited `#code` and native `#cause`. Projection contains only the three
  bounded classification fields; candidate `run.failed` events use it.
- `Praxo::Candidate::Error#outcome` and `Praxo::Execution.outcome` expose
  execution state, reason code, effect certainty in `committed`, `no-effect` or
  `unknown`, and `retry_authorized`. Certainty defaults to `unknown`; a code
  never authorizes retry. Retry requires an explicitly verified effect and
  explicit retry safety.
- `Praxo::Candidate::Error#metric_labels` and `Praxo::Execution.metric_labels`
  allow only `code`, `category`, and `operation`. Run/session identifiers,
  messages, tool names, URLs, arguments, and causes are rejected.
- `Praxo::Candidate::VERSION` and `Praxo::Candidate::TARGET_SPEC_VERSION` track
  the 0.16.0 API and the 0.3.0 contract binding.

Deterministic native protocol: `language/ruby/tests/candidate_test.rb` covers
GOV-01 through GOV-05, ERR-01/02, and the named EXEC/ERR/OBS execution tests.
EXEC-01 rewrites the recorded assistant tool calls to the final authorized
name/id/arguments and pairs results by effective id. EXEC-02 exercises the same
model middleware ordering for streaming and non-streaming calls. EXEC-03
observes every started batch outcome while keeping the first error primary.
EXEC-04 distinguishes pre-commit cancellation from committed completion and
keeps exactly one terminal event. EXEC-05 preserves the first primary error over
secondary cleanup and reporting failures. EXEC-06 reports `SINK_DELIVERY_FAILED`
for a failed `run.completed` delivery without emitting `run.failed`. ERR-03 and
OBS-01 exercise the outcome/effect structure and bounded metric labels.

`language/ruby/tests/candidate_metadata_test.rb` checks candidate version, parity
symbol inventory, and mappings against the active error catalog using Ruby. The
API generator includes the released candidate and execution symbols in the
default `api/0.16.0.txt` snapshot; `--candidate` remains coherent at the same
version.

Packaged consumer: `language/ruby/examples/consumer` pins `praxo-core` 0.16.0.
`packaged_test.rb` builds the gem, installs it into an isolated gem home, and
runs allow and Policy-deny governance against the installed artifact with no
checkout load path.

Remaining gaps stay partial rather than claimed: full exporter privacy for
arbitrary application sinks, execution-deadline integration, remote framework
code handling, secondary-error storage, SPEC-01 capability claims, live provider
verification, and external registry publication. The Go reference tests remain
reference evidence; the native Ruby tests above establish the Ruby behavior.
