# PRAXO-CORE Swift Core

Swift implementation of the PRAXO-CORE contract.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Swift, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Features

- A native Swift agent loop with tool registration and dispatch.
- Policy hooks, tool scope, HITL approve/edit/reject/respond decisions, events,
  memory, checkpoints, and context budgets.
- OpenAI-compatible, Anthropic, and Gemini adapters with streaming and an
  injectable transport.
- MCP, OpenTelemetry, Harmovela, retriever, and synchronous delegation seams.
- XCTest coverage, an API snapshot, and a conformance runner.
- MIT-licensed and dependency-free.

## Limits

- Core is an execution framework, not a model provider, hosted agent service,
  crawler, workflow engine, or production sandbox.
- Checkpoints are recovery hints, not transactions. Core does not provide
  durable execution, exactly-once effects, or an effect ledger.
- Provider credentials, authentication, retries, and durable state remain
  application-owned.
- MCP uses caller-supplied transports; no remote MCP service is bundled.
- The split package `0.9.0` includes the streaming scope; use the versioned split repository for SPM consumption.
  streaming is available in source tag `swift/v0.10.0`, not in the split package.
- Go remains the reference implementation; full Go feature parity is not
  claimed.

## Package

- `SPEC_VERSION`: `0.2.0`
- Core version: `0.11.0`
- Tier: core
- License: MIT

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/swift/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/swift/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- Reference applications: no language-specific accepted end-to-end application recorded; see the [tutorial catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/).
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/swift/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/swift/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/swift/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Swift Package Index](https://swiftpackageindex.com/axisvela/praxo-core-swift)
- Community: [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Examples

Fifteen runnable examples ship under [`language/go/examples/`](examples):

| Example | What it shows |
| --- | --- |
| [consumer](language/go/examples/consumer) | Deterministic model, one tool, and allow/deny policy |
| [live-model](language/go/examples/live-model) | OpenAI-compatible endpoint and a `get_time` tool |
| [structured-output](language/go/examples/structured-output) | Final JSON answer validation and rejection |
| [identity-policy](language/go/examples/identity-policy) | Trusted principal, role/tenant denial |
| [service](language/go/examples/service) | Transport-neutral HTTP request handler |
| [checkpoint](language/go/examples/checkpoint) | Allowlisted checkpoint payload round trip |
| [session-checkpoint](language/go/examples/session-checkpoint) | Multi-turn history continuation |
| [event-sink](language/go/examples/event-sink) | Sink fan-out and tool-only filtering |
| [retry](language/go/examples/retry) | Bounded retry and exhausted failure |
| [provider-fallback](language/go/examples/provider-fallback) | Primary/fallback model selection |
| [streaming](language/go/examples/streaming) | Streamed chunk accumulation |
| [mcp](language/go/examples/mcp) | Caller-owned in-process MCP transport |
| [hitl](language/go/examples/hitl) | Approval, edit, and final-argument reauthorization |
| [representative-chain](language/go/examples/representative-chain) | MCP, policy, delegation, OTel/Harmovela, and denied-edit chain |
| [advanced-delegation](language/go/examples/advanced-delegation) | Six application-level delegation governance checks |

Each example has its own README with the exact `swift run` command. They are
deterministic local checks, not live-provider or production evidence.

## Scope

`0.8.0` implements all eleven conformance vector groups: tool-call parsing, JSON
Schema, plugin manifests, memory, events, stream kinds, checkpoint envelopes,
path policy, context budgets, middleware, HITL interrupt decisions, and the
agent loop. It also includes
streaming OpenAI-compatible and Anthropic plus streaming Gemini model adapters, MCP
transport seams, Harmovela, OpenTelemetry, retriever, and synchronous delegation
seams.

## Install

```swift
.package(url: "https://github.com/axisvela/praxo-core-swift.git", exact: "0.10.0")
```

## Build and test

```bash
swift test
swift run praxo-conformance
python api-snapshot.py --check
```

CI runs all three on macOS. The package has no external dependencies.

## OpenAI-Compatible Adapter

`OpenAICompatibleModel` maps Core requests to `POST {baseUrl}/chat/completions`,
including messages, tools, tool choice, assistant tool calls, token usage, and
provider HTTP errors (`PROVIDER_HTTP`). `generateStream` sets `stream: true`, parses SSE, reassembles content, fragmented tool calls, usage, and finish reason, and calls the delta callback. Set `AgentOptions.onDelta` to use it.

```swift
let config = OpenAICompatibleConfig(
    baseURL: "https://api.example.com/v1",
    model: "provider-model-id",
    apiKey: "secret"
)
let model = OpenAICompatibleModel(config)
let response = try model.generate(
    Request(messages: [Message.text(Roles.user, "hello")])
)
```

`URLSessionTransport` is the production transport. Inject a `ProviderTransport`
fake in tests to avoid network calls.

## Anthropic and Gemini Adapters

`AnthropicModel` posts to `{baseURL}/v1/messages` with `x-api-key` and
`anthropic-version`. `GeminiModel` posts to
`{baseURL}/v1beta/models/{model}:generateContent` with `x-goog-api-key`. Both
map system messages, tools, tool calls, tool results, usage, and provider HTTP
errors over the injected `ProviderTransport`. Streaming is not implemented.

```swift
let claude = AnthropicModel(
    AnthropicConfig(model: "claude-sonnet-4-5", apiKey: "secret")
)
let gemini = GeminiModel(
    GeminiConfig(model: "gemini-2.5-pro", apiKey: "secret")
)
```

## Harmovela Event Sink

`HarmovelaSink` posts Core events to `POST {baseURL}/events` with the documented
envelope (`spec_version`, `id`, `type`, `source`, `created_at`, `payload`). Its
throwing `emit` surfaces transport and HTTP failures; the non-throwing
`EventSink` callback can wrap it when errors are handled elsewhere.

```swift
let sink = HarmovelaSink(baseURL: "http://127.0.0.1:8790/aep/api")
try sink.emit(Event(type: "tool.call", sessionID: "s1", runID: "run-1",
                    data: ["name": "echo"]))
```

`HarmovelaTransport` accepts any 2xx response and rejects other statuses with
`HARMOVELA_HTTP` plus a 512-character body limit. Inject a fake transport and a
`HarmovelaTimestamp` clock in tests. The sink has no authentication, retries,
buffering, ordering, or exactly-once guarantee; filter sensitive event data
caller-side and use HTTPS for remote endpoints.

## OpenTelemetry, Retriever, and Delegation Seams

`OtelSink` maps Core events to OTLP/HTTP spans over an injected
`OtelTransport`. Event data is excluded unless its key is allowlisted in
`allowedDataKeys`; non-2xx responses raise `OTEL_HTTP`.

`FuncRetriever` and `retrieveDocuments` provide a document/query/limit seam.
`SubagentManager` runs a caller-supplied `SubagentRunner` synchronously and
returns a terminal `SubagentTask`; it does not provide an asynchronous manager,
durable queue, or cross-process worker.

## Process plugin host

`PluginProcessHost` speaks the framework JSON-Lines process plugin protocol with
token authentication, health handshake, invocation timeout, and typed errors.
## Layout

- `Sources/PraxoCore/` library.
- `Sources/PraxoConformance/` wire and core vector runner.
- `api-snapshot.py` and `api/` public API snapshot.
- `Tests/PraxoCoreTests/` XCTest coverage.

## Release

Tag shape: `swift/v0.8.0`. The tag targets `SPEC_VERSION` `0.2.0`. SPM and
Swift Package Index consumption require a split repository with root
`Package.swift` and plain semver tags; see [PUBLISHING.md](PUBLISHING.md).


## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Swift.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [audiobook-production](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/audiobook-production) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [cbt-exercise](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/cbt-exercise) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [chronic-care](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/chronic-care) | A bounded first slice of HC-02, not a clinical decision system. It summarizes fixed wearable trends, routes a review-only care alert and records no dosage or treatment change. N... |
| [digital-twin-memory](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/digital-twin-memory) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [dubbing-plan](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/dubbing-plan) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [meeting-coordination](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/meeting-coordination) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [onboarding-plan](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/onboarding-plan) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [sales-crm](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/sales-crm) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [travel-booking](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial/travel-booking) | A bounded tutorial slice over the native Swift Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |

Index: [language/swift/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial).

### Reference Applications

No accepted end-to-end reference application is recorded for this language yet. Candidate goals are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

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

