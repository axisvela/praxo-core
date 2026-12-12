# PRAXO-CORE Julia Framework

**Native Julia framework for the PRAXO-CORE governed agent contract.** This
standalone package contains the Julia implementation of the framework: an
embeddable, MIT-licensed agent runtime with tool calling, policy hooks,
human-in-the-loop approval, checkpoints, events, memory, adapters, and an
in-process agent loop.

- `SPEC_VERSION`: `0.3.0`
- Package version: `__VERSION__`
- Tier: Core
- License: MIT
- Runtime: Julia 1.13 or newer; JSON.jl 0.21
- Registry: Julia General publication is pending. Install this package from a
  reviewed tag or commit in `axisvela/PraxoCore.jl`.

PRAXO-CORE (also written praxocore) is an embeddable, MIT-licensed agent
framework. It is not a hosted agent service, model provider, vector database,
workflow engine, or production sandbox. Provider credentials, authentic
identity, durable state, and external effects remain application-owned.

## Installation

Julia General registration is pending. Install the standalone package from a
reviewed split tag or commit:

```julia
using Pkg
Pkg.add(url="https://github.com/axisvela/PraxoCore.jl.git", rev="__VERSION__")
```

For local development from the canonical monorepo:

```julia
using Pkg
Pkg.develop(path="language/julia")
```

Installation and dependency resolution may require network access. Do not
assume the package is available from the General registry until the registration
entry is accepted. Check the split repository tag before relying on a feature.

## Requirements

- Julia 1.13 or newer.
- JSON.jl 0.21.
- Network access for installation and any live provider adapter.
- No hosted service or provider SDK is required for the deterministic offline
  examples.

## Offline Quickstart

This example uses no network, credentials, or external tools:

```julia
using PraxoCore

options = AgentOptions(StaticModel("Hello from Julia"))
result = run_agent(Agent(options), Session("quickstart"), "Say hello")
@assert result.output == "Hello from Julia"
println(result.output)
```

The legacy `AgentOptions` defaults do not require policy or tool scope. This
example registers no tools and performs no external actions. For governed
execution, configure policy and an explicit tool scope; the candidate execution
API has separate fail-closed governance defaults. Policy hooks are not a
sandbox.

The smallest governed tool example is the
[consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/consumer).
It demonstrates an explicit tool scope, a policy denial, and zero effects for
the denied call.

## What You Get

- A native Julia agent loop with tool registration and dispatch.
- Explicit tool scope, policy hooks, final-argument reauthorization, and HITL
  approve/edit/reject/respond decisions.
- Typed events, memory, checkpoints, context budgets, middleware, JSON Schema
  subset validation, and plugin manifest parsing.
- OpenAI-compatible, Anthropic, and Gemini adapters with SSE streaming.
- Harmovela and OpenTelemetry event sinks, retriever seam, and synchronous
  subagent delegation.
- A process plugin host over newline-delimited JSON-RPC.
- The governed execution contract `0.3.0` through the opt-in candidate API,
  including cancellation ordering, effect certainty, and bounded metric labels.
- Deterministic tests, shared contract vectors, and an API snapshot.

## Examples

Runnable examples live under
[`language/julia/examples`](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples).
Each example README states its prerequisites and verification.

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/live-model) |
| Connect MCP-shaped tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/checkpoint) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/session-checkpoint) |
| Run behind an HTTP boundary | [service](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/service) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/hitl) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/event-sink) |
| Bound a multi-agent delegation | [advanced-delegation](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/advanced-delegation) |
| Run a representative governed chain | [representative-chain](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/representative-chain) |
| Review a JuMP/HiGHS allocation | [jump-optimization-agent](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/jump-optimization-agent) |
| Use the optional KELIVELA adapter | [kelivela](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/kelivela) |

## Tutorials and Reference Applications

Scenario tutorials are bounded teaching slices, not production integrations or
portfolio acceptance:

- [Scenario tutorials index](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial)
- [Mechanism examples index](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples)

| Application | Status |
| --- | --- |
| [AI scientific computing copilot](https://github.com/axisvela/praxo-core/tree/main/language/julia/application) | Source and deterministic tests; hosted live run recorded; General Registry pending; not portfolio acceptance |

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/),
[100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/),
and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/).

## Usage

Construct options with a model, run an agent against a session, and inspect the
terminal result:

```julia
using PraxoCore

model = StaticModel("done")
options = AgentOptions(model)
result = run_agent(Agent(options), Session("session-1"), "hello")
println(result.output)
```

For tool registration, policy, explicit tool scope, checkpoints, events, and
HITL decisions, start from the
[consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples/consumer)
and the
[implementation documentation](https://axisvela.github.io/praxo-core/languages/julia/).

## Adapters and Integrations

- **OpenAI-compatible**: `OpenAICompatibleModel` posts to
  `{base_url}/chat/completions`, maps content/tool calls/usage, and supports SSE
  streaming through an injected transport. Provider HTTP failures use
  `PROVIDER_HTTP`; invalid tool-argument JSON uses `PROVIDER_JSON`.
- **Anthropic and Gemini**: `AnthropicModel` and `GeminiModel` implement the
  native `AbstractModel` seam for the Messages and generateContent APIs,
  including streaming and injected transports.
- **Harmovela**: `harmovela_sink` posts lifecycle events to `{base_url}/events`.
  It adds no authentication, retries, buffering, ordering, or exactly-once
  delivery.
- **OpenTelemetry**: `otel_sink` posts OTLP/HTTP JSON spans. Event data is
  excluded unless its keys appear in `allowed_data_keys`.
- **Retriever**: `Document`, `Retriever`, `FuncRetriever`, and
  `retrieve_documents` define the query-and-limit retrieval seam.
- **Delegation**: `subagent_run` invokes a `SubagentRunner` synchronously and
  returns a terminal `SubagentTask`.
- **HITL**: `AgentOptions` supports `interrupt_on`, `on_interrupt_decision`, and
  `on_interrupt` for approve/edit/reject/respond decisions.
- **Process plugins**: `PluginProcess` implements the framework JSON-Lines
  process plugin protocol with token authentication, health handshake,
  invocation timeout, cooperative cancel, and typed call errors.

Detailed adapter and integration documentation is maintained in the canonical
[`language/julia` README](https://github.com/axisvela/praxo-core/tree/main/language/julia#adapters-and-integrations).

## Contract Surface

The package exposes the framework seams used by the examples and adapters:

| Area | Modules and seams |
| --- | --- |
| Agent loop | `Agent`, `AgentOptions`, `Session`, `run_agent`, `AbstractModel`, `StaticModel` |
| Tools and policy | tool registration and dispatch, explicit scope, `policy` hooks, final-argument reauthorization |
| HITL | interrupts, `InterruptDecision`, approve/edit/reject/respond |
| State | memory, checkpoints, context budgets, middleware |
| Events | typed events, `AbstractSink`, Harmovela and OTel sinks |
| Protocol | JSON Schema subset, plugin manifests, process plugin host |
| Providers | OpenAI-compatible, Anthropic, Gemini, SSE streaming |
| Composition | retriever and synchronous delegation seams |
| Candidate contract | opt-in execution contract `0.3.0` |

Wire codecs preserve the Go field names used by the shared contract. The public
API snapshot in `api/` is the release inventory for this package.

## Conformance and Verification

From the standalone package directory:

```bash
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=. -e 'using Pkg; Pkg.test()'
julia --project=. conformance/run.jl
julia --project=. api-snapshot.jl --check
```

The tests include public dispatch, offline loopback HTTP regressions, shared
contract vectors, and the candidate execution tests. The optional KELIVELA
integration test requires its separately installed SDK and is not part of
`Pkg.test`.

Package tests and conformance establish the stated package and fixture behavior,
not live-provider quality, authentic identity, isolation, durable effects, or
production safety. Checkpoints are recovery hints, not transactions and not
exactly-once effects. Policy hooks do not constitute a sandbox.

## Registry and Coding-Agent Entry

- Get started and language documentation:
  [Julia language documentation](https://axisvela.github.io/praxo-core/languages/julia/)
- Examples: [language/julia/examples](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples)
- Scenario tutorials: [language/julia/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial)
- Reference application: [language/julia/application](https://github.com/axisvela/praxo-core/tree/main/language/julia/application)
- Registry introduction: [REGISTRY.md](REGISTRY.md)
- Machine-readable entry: [llms.txt](llms.txt) and [llms.md](llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Julia General (pending)](https://github.com/axisvela/PraxoCore.jl)
- Source tag: `julia/v__VERSION__`; split tag: `__VERSION__`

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

## Limits

- Core is an execution framework, not a model provider, hosted agent service,
  crawler, workflow engine, or production sandbox.
- Provider credentials, authentication, retries, rate limits, and durable state
  remain application-owned.
- Checkpoints are recovery hints, not transactions. Core does not provide
  durable execution, exactly-once effects, or an effect ledger.
- Policy hooks and path checks are authorization seams, not OS confinement.
- Plugin execution is caller-controlled and remains an application security
  boundary.
- Go remains the reference implementation. Language contracts and vectors are
  shared, but a package listing does not establish full Go feature parity,
  production readiness, or General Registry acceptance.
- The Julia General registry listing is pending; verify the split tag/commit
  before installing.

## License

MIT. See [LICENSE](LICENSE).
