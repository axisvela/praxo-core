# PRAXO-CORE Julia Framework Implementation

**Native Julia Framework for PRAXO-CORE.** Julia implementation of the governed agent contract.

- `SPEC_VERSION`: `0.5.0`; public governed entries are `PraxoCore.Candidate.Options` / `Runner` and `PraxoCore.Contract04`; legacy `AgentOptions` defaults are separate.
- Framework version: `0.25.0`; source tag `julia/v0.25.0`
- Standalone split package: General registration withdrawn after upstream policy review (split tag `0.24.0`); see [PUBLISHING.md](PUBLISHING.md)
- Tier: core
- License: MIT
- Dependency: JSON.jl

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Julia, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.


## Get started

General registration is not active: earlier General PRs were withdrawn after
upstream LLM package policy review. Install from the standalone split repository
(`axisvela/PraxoCore.jl`, tag `0.24.0`), not from General.
For development from the package directory:

```julia
using Pkg
Pkg.develop(path=".")
```

For an isolated standalone package, see the [package builder](../../scripts/languages/julia/README.md)
and `python -m scripts.languages.julia.build_julia_package --help`. Package generation
does not publish or overwrite the independent repository. Install that repository
by a verified tag or commit using `Pkg.add(url="https://github.com/axisvela/PraxoCore.jl.git", rev="<verified-tag>")`;
do not assume its version or contents match this checkout.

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

Provider HTTP responses are limited to 16 MiB and streams to 64 MiB.

## Requirements

- Julia 1.13 or newer.
- JSON.jl 0.21.
- Network access for installation and any live provider adapter. The
  deterministic examples run offline.
- No hosted service or provider SDK is required for the offline examples.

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

## PII and event redaction

`PiiMiddleware` covers model content, content-block text, historical tool-call arguments, and tool results. By default content-block `image_url`/`data` fields and event-sink payloads remain unchanged; `PiiBlockPolicy` applies explicit keep/drop/reject decisions to structured fields, and `PiiRedactedSink` redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system.

## Scope

Current source implements all eleven conformance vector groups: tool-call parsing, JSON
Schema, plugin manifests, memory, events, stream kinds, checkpoint envelopes,
path policy, context budgets, middleware, and the agent loop.
OpenAI-compatible and Anthropic and Gemini streaming model
adapters, an OpenTelemetry event sink, and the `PluginProcess` process host are
available under `src/adapters/` and `src/PluginProcess.jl`.

## Adapters and integrations

<details>
<summary>Adapter and integration details</summary>

### OpenAI-Compatible Adapter

`OpenAICompatibleModel` implements the native `AbstractModel` seam. It posts to
`{base_url}/chat/completions` and maps assistant content, tool calls, and token
usage. Supply `transport` to run without network access; it receives
`(path, payload)` and returns decoded JSON.

```julia
adapter = openai_compatible("https://api.example.com/v1", "model-id";
                            api_key = "token")
result = generate(adapter, Request([Message(Roles.USER, "hi")]))
```

Provider HTTP failures raise `PraxoError` with code `PROVIDER_HTTP`; invalid
tool-argument JSON raises `PROVIDER_JSON`. `generate_stream` sets `stream: true`,
parses SSE, reassembles content, fragmented tool calls, usage, and
`finish_reason`, and calls the delta callback. Inject `stream_transport`
returning raw SSE text; set `on_delta` in `AgentOptions` to use it.

### Anthropic and Gemini Adapters

`AnthropicModel` and `GeminiModel` implement the native `AbstractModel` seam for
the Messages and generateContent APIs. Both accept `transport` receiving
`(path, payload)` and return decoded JSON.

```julia
claude = anthropic("https://api.anthropic.com", "claude-sonnet-4-5"; api_key = "ak")
gemini_model = gemini("https://generativelanguage.googleapis.com", "gemini-2.5-pro"; api_key = "gk")
```

### Harmovela Event Sink

`harmovela_sink` implements the native `AbstractSink` seam. It posts each event
to `POST {base_url}/events` with the documented envelope. Supply `transport` to
run without network access; it receives `(path, body, headers)` and returns a
named tuple with `status` and `body`. Supply `clock` to return `(seconds,
nanos)` for deterministic ids and timestamps.

```julia
sink = harmovela_sink("http://127.0.0.1:8790/aep/api";
                      source = "praxo-core", spec_version = "0.2")
options = AgentOptions(model)
options.events = sink
```

A 2xx status is success. Other statuses raise `PraxoError` with code
`HARMOVELA_HTTP`; a missing base URL raises `HARMOVELA_URL`. The sink adds no
authentication, retries, buffering, ordering, or exactly-once delivery. Use
HTTPS and caller-side filtering for sensitive event data.

### OpenTelemetry Event Sink

`otel_sink` implements the native `AbstractSink` seam and posts OTLP/HTTP spans
to the caller-supplied endpoint. Supply `transport` to run without network
access; it receives `(endpoint, body, headers)` and returns a named tuple with
`status` and `body`. Supply `clock` to return `(seconds, nanos)` for
deterministic ids and timestamps.

```julia
sink = otel_sink(
    "http://127.0.0.1:4318/v1/traces";
    service_name = "praxo-core",
    allowed_data_keys = ["name"],
)
options.events = sink
```

Event data is excluded unless its keys appear in `allowed_data_keys`. Trace and
span IDs are deterministic; a missing endpoint raises `OTEL_URL`. A 2xx status
is success. Other statuses raise `PraxoError` with code `OTEL_HTTP` and a
bounded response body. No OpenTelemetry SDK is required.

### Retriever

`Document`, `Retriever`, `FuncRetriever`, and `retrieve_documents` form the
retriever seam. A retriever is a function receiving `(query, limit)` and
returning documents.

```julia
retriever = func_retriever(
    (query, limit) -> [Document("doc-1", query, Dict("source" => "test"), 0.5)],
)
documents = retrieve_documents(retriever, "query", 5)
```

A negative limit raises `PraxoError` with code `RETRIEVER_INVALID`.

### Delegation

`subagent_run` invokes a `SubagentRunner` synchronously and returns a terminal
`SubagentTask` with `completed` or `failed` status. A `PraxoError` code is
preserved in `task.error`; other failures use `SUBAGENT_ERROR`.

```julia
request = subagent_request("parent", "child", "prompt")
task = subagent_run(
    request -> subagent_result(agent_id = request.agent_id, output = "done"),
    request,
)
```

An empty parent session or agent ID raises `PraxoError` with code
`SUBAGENT_INVALID`.

### Human-in-the-Loop Approval

`AgentOptions` accepts `interrupt_on`, `on_interrupt_decision`, and
`on_interrupt` to pause matching tool calls. The agent checks allowed tools,
runs the initial policy, applies before-tool middleware, and then applies the
interrupt before `tool.call` and `invoke`.

```julia
options = AgentOptions(model;
    interrupt_on = ["write_note"],
    on_interrupt_decision = interrupt -> InterruptDecision(
        INTERRUPT_EDIT;
        arguments = Dict{String,Any}("text" => "hello", "visibility" => "private"),
    ))
```

Decisions are `approve` (continue), `edit` (replace arguments and reauthorize),
`reject` (raise `AGENT_APPROVAL_DENIED` with the reason), and `respond` (skip
the tool and use the response). A matching call with no handler raises
`AGENT_INTERRUPT_UNHANDLED`; an unknown action or edit without arguments raises
`AGENT_INTERRUPT_DECISION_INVALID`. See [`language/go/examples/hitl`](language/go/examples/hitl/).

</details>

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
| Contract 0.4.0 | `Contract04` native portable configuration/MCP assembly and governed delegation; public `SPEC_VERSION` `0.5.0` |
| Candidate compatibility | historical `Candidate.TARGET_SPEC_VERSION` / `RELEASED_SPEC_VERSION` `0.3.0` metadata retained |

Wire codecs preserve the Go field names used by the shared contract. The public
API snapshot in `api/` is the release inventory for this package.

## Development

<details>
<summary>Build/test, layout, and release</summary>

### Build and test

```bash
julia --project=language/julia -e 'using Pkg; Pkg.instantiate()'
julia --project=language/julia language/julia/conformance/run.jl
julia --project=language/julia language/julia/api-snapshot.jl --check
julia --project=language/julia language/julia/test/runtests.jl
python language/julia/tests/run_spec04_artifact_consumer.py
```

Local toolchain used by the repository maintainers lives at `D:\dev\julia`.

### Layout

- `src/` package source.
- `conformance/run.jl` vector runner.
- `api-snapshot.jl` and `api/` public API snapshot.
- `test/runtests.jl` Julia test suite.

### Release

Monorepo source tag: `julia/v0.25.0`, targeting contract `0.4.0`; the source tag
is pushed. The standalone publication-source repository `axisvela/PraxoCore.jl`
has split tag `0.24.0`, but General registration was withdrawn after upstream
policy review. The package is not registered on General; see
[PUBLISHING.md](PUBLISHING.md). The legacy
`tool/portable_config.jl` loader accepts only `0.3.0` and rejects `0.4.0`
documents. No legacy ungoverned `SubagentManager` public symbol is exposed; the
synchronous `subagent_run` helper seam remains as documented, and governed
delegation is available through `PraxoCore.Contract04.DelegationManager`.
Governance, portable configuration/MCP and governed delegation are native in
`PraxoCore.Contract04`; live stdio and loopback HTTP lifecycle tests use the
existing caller-supplied MCP transport seam with native pipe/socket test
transports. Windows Julia 1.13.2 only was executed locally; other platforms and
runtimes remain unverified.

</details>

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/julia/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/julia/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/julia/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/julia/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/julia/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/julia/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/julia/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Julia General (not registered)](https://github.com/axisvela/PraxoCore.jl)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/PraxoCore.jl) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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
- The package is not registered on Julia General; verify the split tag or commit
  when using the documented source-install path.

## License

MIT. See [LICENSE](LICENSE).
