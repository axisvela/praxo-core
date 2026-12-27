# PRAXO-CORE Julia Framework

**Native Julia framework for the PRAXO-CORE governed agent contract.** This
standalone package contains the Julia implementation of the framework: an
embeddable, MIT-licensed agent runtime with tool calling, policy hooks,
human-in-the-loop approval, checkpoints, events, memory, adapters, and an
in-process agent loop.

- `SPEC_VERSION`: `0.4.0`; public governed entries are `PraxoCore.Candidate.Options` / `Runner` and `PraxoCore.Contract04`; legacy `AgentOptions` defaults are separate.
- Package version: `__VERSION__`
- Tier: Core
- License: MIT
- Runtime: Julia 1.13 or newer; JSON.jl 0.21
- Registry: Julia General registration was withdrawn; the package is not registered. Install from a
  reviewed tag or commit in `axisvela/PraxoCore.jl`.

PRAXO-CORE (also written praxocore) is an embeddable, MIT-licensed agent
framework. It is not a hosted agent service, model provider, vector database,
workflow engine, or production sandbox. Provider credentials, authentic
identity, durable state, and external effects remain application-owned.

## Installation

Julia General registration was withdrawn. Install the standalone package from a
reviewed split tag or commit:

```julia
using Pkg
Pkg.add(url="https://github.com/axisvela/PraxoCore.jl.git", rev="__VERSION__")
```

For development from the package directory:

```julia
using Pkg
Pkg.develop(path=".")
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
- The governed execution contract `0.4.0` through the public native
  `PraxoCore.Contract04` and `PraxoCore.Candidate` entries, with legacy `0.3.0`
  loaders and candidate metadata retained, including cancellation ordering,
  effect certainty, and bounded metric labels.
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

Language-specific scenario tutorials and reference applications for Julia.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [airport-recovery](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/airport-recovery) | Simulate fixed gate, crew and connection constraints. No production write or external system access. |
| [churn-warning](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/churn-warning) | Compute fixed risk signals and draft a consent-aware retention offer. No production write or external system access. |
| [dispatch-review](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/dispatch-review) | A bounded energy-dispatch planning tutorial. It enumerates a small two-source integer dispatch, calculates cost and unmet demand, and lets Core choose a plan-review or shortfall... |
| [eda-placement](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/eda-placement) | Explore a fixed placement grid and report PPA proxies. No production write or external system access. |
| [emergency-route-plan](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/emergency-route-plan) | Simulate fixed closures and constrained relief routes. No production write or external system access. |
| [experiment-comparison](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/experiment-comparison) | A native Julia analytics tutorial. The Agent has one fixed tool, `compare_experiments`, which computes means and a delta over fixed baseline and candidate results. The determini... |
| [fire-spread](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/fire-spread) | Replay fixed weather and fuel cells and compare modeled spread. No production write or external system access. |
| [hedge-plan](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/hedge-plan) | Simulate fixed crop exposure and compare scenario costs. No production write or external system access. |
| [hvac-settings](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/hvac-settings) | Simulate fixed occupancy and thermal constraints. No production write or external system access. |
| [lab-loop](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/lab-loop) | Simulate a fixed cycle and draft review-only next parameters. No production write or external system access. |
| [materials-design](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/materials-design) | Evaluate fixed candidate properties and draft the next simulation. No production write or external system access. |
| [mesh-review](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/mesh-review) | Compare fixed mesh descriptors against stated constraints. No production write or external system access. |
| [molecule-screen](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/molecule-screen) | Rank fixed synthetic descriptors and draft a review. No production write or external system access. |
| [ocean-routing](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/ocean-routing) | Compare fixed route/weather costs and draft a route. No production write or external system access. |
| [policy-simulation](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/policy-simulation) | Simulate a small synthetic population and report sensitivity. No production write or external system access. |
| [traffic-signal-plan](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/traffic-signal-plan) | Simulate fixed junction queues and verify timing against limits. No production write or external system access. |
| [virtual-pi](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/virtual-pi) | Coordinate fixed literature, simulation and review tasks with provenance. No production write or external system access. |
| [waste-collection](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/waste-collection) | Replan a fixed collection queue under vehicle limits. No production write or external system access. |
| [wealth-analysis](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial/wealth-analysis) | Compute fixed statement ratios and cite assumptions. No production write or external system access. |

Index: [language/julia/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial).

### Reference Applications

| Application | Status |
| --- | --- |
| [AI scientific computing copilot](https://github.com/axisvela/praxo-core/tree/main/language/julia/application) | Source and deterministic tests; hosted live run recorded; General registration withdrawn, not registered; not portfolio acceptance |

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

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
| Contract 0.4.0 | `PraxoCore.Contract04` native governance, portable configuration/MCP assembly, and governed delegation; public `SPEC_VERSION` `0.4.0` |
| Candidate compatibility | historical `Candidate.TARGET_SPEC_VERSION` / `RELEASED_SPEC_VERSION` `0.3.0` metadata retained |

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
- Registry: [Julia General (not registered)](https://github.com/axisvela/PraxoCore.jl)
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
- The package is not registered on Julia General; verify the split tag/commit
  before installing.

## License

MIT. See [LICENSE](LICENSE).
