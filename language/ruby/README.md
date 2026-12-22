# PRAXO-CORE Ruby Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This gem is its
native Ruby Core: an agent loop with tool registration and dispatch, policy
hooks, typed events, memory, checkpoints, context budgets, middleware, JSON
Schema validation, and plugin manifest parsing.

Use it when an existing Ruby application needs a governed model/tool loop
without adding a sidecar in another language. It is not an HTTP user agent,
crawler, hosted agent service, or model provider.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Ruby, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Features

The [execution-contract 0.3.0 governance path](CHANGELOG.md) is released through
`require 'praxo/candidate'`. The `Praxo::Agent` entry point remains the legacy
permissive compatibility path; `Praxo::Candidate` enforces the released
governance and execution semantics under `SPEC_VERSION` `0.3.0`.

- A native, dependency-free Ruby agent loop with tool registration and dispatch.
- Explicit tool scope, policy hooks, final-argument reauthorization, and HITL
  approve, edit, reject, and respond decisions.
- Typed events, memory, context budgets, middleware, checkpoints, and a JSON
  Schema subset.
- OpenAI-compatible, Anthropic, and Gemini adapters with SSE streaming; stdio
  MCP, OpenTelemetry, Harmovela, retriever, and synchronous delegation seams.
- Streaming callbacks, cancellation, bounded parallel tools, and run-scoped call
  limits.
- An MIT-licensed embedding boundary with no hosted service or provider SDK.

The normative contract is [`spec/`](../../spec/README.md); Go remains the
reference implementation.

## Get started

Install the published package:

```bash
gem install praxo-core
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.
- [AI commerce copilot](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application): Rails-hosted catalog, quote, and review-only draft workflow with denied payment/refund effects.

See the [Ruby documentation](https://axisvela.github.io/praxo-core/languages/ruby/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Examples

Runnable examples live under [`language/ruby/examples`](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/service) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples/event-sink) |

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/ruby/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/ruby/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/ruby/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/ruby/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/ruby/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [RubyGems](https://rubygems.org/gems/praxo-core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-ruby) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Community

- X: <https://x.com/axisvela>
- Weibo: <https://weibo.com/u/1936025761>
- LinkedIn: <https://www.linkedin.com/company/axisvela/>
- Facebook: <https://www.facebook.com/profile.php?id=61596905732406>
- YouTube: <https://www.youtube.com/@axisvela>
- Discord: <https://discord.com/channels/1575163993767809064/1575164343148875977>
- GitHub Discussions: <https://github.com/axisvela/praxo-core/discussions>
- GitHub Issues: <https://github.com/axisvela/praxo-core/issues>
- Documentation: <https://axisvela.github.io/praxo-core/>
- Architect: <https://axisvela.architect.pub>


## Package

- `SPEC_VERSION`: `0.3.0`
- Core version: `0.23.0`
- Tier: core
- License: MIT
- Dependencies: Ruby standard library only
- Ruby source repository: https://github.com/axisvela/praxo-core-ruby
- Current source version: `0.18.0`; RubyGems package: `praxo-core`.
  Publication of the source tag is not implied.
- `0.9.2` refreshes the RubyGems README and gem description; `0.9.1` fixed
  Ruby 3.4 Bundler loading by removing the undeclared `base64` dependency

## Install

```bash
gem install praxo-core
```

## PII and event redaction

`PiiRedactor` provides text and value redaction helpers. `PiiRedactedSink` wraps an event sink and redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system; content-block structured fields remain application-owned in this implementation.

## Scope

The Core implements all eleven vector groups: toolcall, JSON Schema, plugin,
memory, event, stream, checkpoint, policy, context, middleware, and the agent
loop. It also implements human-in-the-loop interrupt decisions, and includes a
public API snapshot and a dependency-free test runner.

## Limits

- Core is an execution framework, not a model provider, hosted agent service,
  crawler, workflow engine, or production sandbox.
- Checkpoints are recovery hints, not transactions. Core does not provide
  durable execution, exactly-once effects, or an effect ledger.
- Provider credentials, authentication, retries, rate limits, and durable state
  remain application-owned. Provider and event-sink HTTP responses are limited
  to 16 MiB, streams and HTTP MCP responses to 64 MiB, and error bodies to
  64 KiB.
- The process plugin host uses JSON-Lines over stdio; it is not WASM, container,
  or OS-level isolation.
- Go remains the reference implementation; full Go feature parity is not
  claimed.

## Build and test

```bash
ruby language/ruby/conformance/run.rb
ruby language/ruby/api-snapshot.rb --check
ruby language/ruby/tests/run.rb
```

## Quickstart

```ruby
$LOAD_PATH.unshift('language/ruby/lib')
require 'praxo'

model = Praxo::Agent::StaticModel.new('hello')
options = Praxo::Agent::AgentOptions.new(model)
result = Praxo::Agent.run_agent(
  options,
  Praxo::Models.session(id: 'demo'),
  'hello'
)
puts result.output
```

Tools register on the options object:

```ruby
registry = Praxo::Agent::ToolRegistry.new
registry.register(Praxo::Agent::FuncTool.new('echo', 'Echo arguments',
                                             ->(arguments) { arguments }))
options.tools = registry
options.max_steps = 8
```

## Tutorials and Reference Applications

Scenario tutorials are bounded teaching slices. Reference applications are
portfolio integrations whose end-to-end acceptance remains in the roadmap.

### Scenario Tutorials

| Scenario | Tutorial |
| --- | --- |
| OG-04 Community governance | [community-governance](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/community-governance) |
| LJ-03 Due diligence | [due-diligence](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/due-diligence) |
| SE-07 FinOps review | [finops-review](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/finops-review) |
| CS-02 Lead nurture | [lead-nurture](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/lead-nurture) |
| OP-05 Recruiting match | [recruiting-match](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/recruiting-match) |
| Retail replenishment | [retail-replenishment](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/retail-replenishment) |
| CY-07 Supply-chain review | [supply-chain-review](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/supply-chain-review) |
| Supply disruption | [supply-disruption](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial/supply-disruption) |

Index: [language/ruby/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/ruby/Tutorial).

### Reference Applications

| Application | Status |
| --- | --- |
| [Rails commerce copilot](https://github.com/axisvela/praxo-core/tree/main/language/ruby/application) | Source implementation; acceptance pending |

See the [reference application portfolio](https://github.com/axisvela/praxo-core/blob/main/docs/project/planning/roadmap.md#reference-application-portfolio)
for acceptance criteria and current limits.

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Agent options

`AgentOptions` supports cancellation, stream callbacks, bounded parallel tool
execution, and run-scoped call limits:

- `cancellation` accepts a proc or an object responding to `cancelled?`. The
  runner checks it before model work and before and after each tool.
- `on_stream` receives `Models::StreamPart` values for `values` and `messages`.
  A callback error aborts the run and runs after-run cleanup.
- `max_parallel_tools` starts tool invocations in threads within each batch while
  preserving result order. Tool implementations remain responsible for their own
  thread safety.
- `Middleware::CallLimit` keeps counters per run ID, so independent runs do not
  share limits.
- `deadline` accepts a numeric duration in seconds. Expired deadlines map to
  `AGENT_DEADLINE_EXCEEDED`, while `Praxo::Execution.deadline_scope`,
  `remaining_time`, `deadline_expired?`, and `deadline_owned?` expose the
  run-scoped monotonic context.
- `outcome_ledger` accepts an `OutcomeLedger` object or a callable receiving one
  `OutcomeRecord` per terminal run outcome. `MemoryOutcomeLedger` provides
  validated in-memory `load_outcome` and `all_records` access, and secondary
  cleanup or ledger failures remain attached to the primary error or result.

`Praxo::SSE.parse` parses OpenAI-compatible server-sent-event text and raises
`MODEL_STREAM` for truncated streams or malformed half packets.
`Praxo::SSE.parse_response` additionally reassembles fragmented tool calls,
usage, and `finish_reason`; `OpenAICompatible#generate_stream` uses it with an
injected `stream_transport` or the built-in HTTP path. Set `on_delta` on the
agent options to use streaming.

## Model Adapters

- `Praxo::Adapters::OpenAICompatible` for OpenAI, DeepSeek, Kimi/Moonshot, and
  other OpenAI-compatible endpoints.
- `Praxo::Adapters::Anthropic` for the Anthropic Messages API, including `generate_stream` SSE reassembly.
- `Praxo::Adapters::Gemini` for the Gemini generateContent API.

Each adapter accepts a `transport` lambda for deterministic tests.

## MCP Client

`Praxo::Adapters::MCPClient` implements a stdio JSON-RPC MCP session with
initialize, paginated tool listing, tool calls, timeouts, and cancellation
notifications. Pass `reader`/`writer` to inject a deterministic transport, or
provide `command:` to start a child process with `Open3`.

## Harmovela Event Sink

`Praxo::Adapters::HarmovelaSink` posts each event to `{base_url}/events` with an
`application/json` envelope. Inject `transport` and `clock` for deterministic
tests.

```ruby
sink = Praxo::Adapters::HarmovelaSink.new(
  base_url: 'http://127.0.0.1:8790/aep/api',
  source: 'praxo-core'
)
options.events = sink
```

A 2xx response is success; any other status raises `HARMOVELA_HTTP` with the
status and a bounded body. The sink adds no authentication, retries, buffering,
ordering, or exactly-once delivery. Use HTTPS and filter sensitive event data
before emitting.

## Process plugin host

`Praxo::PluginProcessHost` speaks the framework JSON-Lines process plugin
protocol with token authentication, health handshake, invocation timeout,
cooperative cancel, and typed call errors.
## Layout

- `lib/praxo/` package source.
- `conformance/run.rb` vector runner.
- `api-snapshot.rb` and `api/` public API snapshot.
- `tests/run.rb` test suite.

## Release

Tag shape: `ruby/v0.23.0`. The tag targets `SPEC_VERSION` `0.3.0`. See
[CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

