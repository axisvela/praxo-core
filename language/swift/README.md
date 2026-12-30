# PRAXO-CORE Swift Framework Implementation

Swift implementation of the PRAXO-CORE contract.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Swift, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Features

- A native Swift agent loop with tool registration and dispatch.
- Policy hooks, tool scope, HITL approve/edit/reject/respond decisions, events,
  memory, checkpoints, and context budgets.
- OpenAI-compatible, Anthropic, and Gemini adapters with streaming and an
  injectable transport.
- MCP, OpenTelemetry, Harmovela, KELIVELA sandbox, retriever, and governed
  delegation.
- SPEC 0.4.0 public governance on `CandidateRunner`: private approval snapshots,
  approval mutation integrity (`approved-original-once`), final target and
  argument reauthorization after middleware/HITL edits, and fail-closed policy
  backend errors.
- SPEC 0.4.0 portable configuration and MCP lifecycle (`Contract04Config`,
  `Contract04Bindings`, `Contract04McpPlan`, `Contract04ExtensionInstaller`,
  `Contract04AssemblyHandle`): strict bounded JSON, schema/semantics
  diagnostics, exact contract binding, host-bound MCP/extension preflight and
  reverse cleanup, frozen tool identities, and revision pinning.
- SPEC 0.4.0 governed delegation (`Contract04Delegation`, `Contract04Parent`,
  `Contract04Reservation`, `Contract04Task`): inherited policy, frozen scope,
  immutable depth, shared atomic budgets, reservation release before dispatch,
  cancellation semantics, real `CandidateRunner` child execution, and
  native-thread concurrent admission.
- Legacy `0.3.0` portable loader isolation: `PortableSharedConfig` accepts only
  `0.3.0` documents and rejects `0.4.0` documents.
- XCTest coverage, an API snapshot, and a conformance runner.
- Provider HTTP responses are incrementally bounded to 16 MiB (64 MiB for
  streaming requests); non-2xx bodies are capped at 64 KiB and URLSession
  redirection is refused. The concrete MCP HTTP transport uses the same bounded
  delegate with 64 MiB responses, 64 KiB errors and MCP_TRANSPORT failures.
- MIT-licensed and dependency-free.

## Package

- `SPEC_VERSION`: `0.4.0`
- Core version: `0.24.0`
- Tier: core
- License: MIT

## Examples

Runnable Swift examples live under [`language/swift/examples`](https://github.com/axisvela/praxo-core/tree/main/language/swift/examples).

Each example has its own README with the exact `swift run` command. They are
deterministic local checks, not live-provider or production evidence.

## PII and event redaction

`PiiRedactor` provides text and value redaction helpers. `PiiRedactedSink` wraps an event sink and redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system; content-block structured fields remain application-owned in this implementation.

## Scope

Current source `0.24.0` implements all eleven conformance vector groups at
`SPEC_VERSION` `0.4.0`: tool-call parsing, JSON Schema, plugin manifests, memory,
events, stream kinds, checkpoint envelopes, path policy, context budgets,
middleware, HITL interrupt decisions, and the agent loop. It also includes
streaming OpenAI-compatible and Anthropic plus streaming Gemini model adapters,
MCP transport seams, Harmovela, OpenTelemetry, retriever, and the shared
delegation DTOs, plus the public SPEC 0.4.0 governance, portable
configuration/MCP lifecycle, and governed delegation modules.

## Install

```swift
.package(url: "https://github.com/axisvela/praxo-core-swift.git", from: "0.23.0")
```

The snippet pins `0.23.0` on the split repository, which is also the current Latest Release indexed on Swift Package Index (verified 2026-12-26). Source tag `swift/v0.24.0` targets `SPEC_VERSION` `0.4.0`.

## Build and test

```bash
swift test
swift run praxo-conformance
python api-snapshot.py --check
```

CI runs all three on macOS. The package has no external dependencies.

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

| Application | Status |
| --- | --- |
| [iOS field service review](https://github.com/axisvela/praxo-core/tree/main/language/swift/application/field-service-review) | Source domain + SwiftUI host sketch; deterministic tests; no iOS runtime acceptance |

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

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

## KELIVELA Sandbox Adapter

`KelivelaConfig` and `KelivelaSession` map a KELIVELA sandbox session to the Core
`Tool` protocol. The adapter uses the existing `ProviderTransport` seam, so no
HTTP client or credentials are bundled. It provides `fs.read`, `fs.write`,
`fs.list`, `fs.delete`, and `fs.execute`, with open, attach, and close lifecycle
handling.

```swift
let config = KelivelaConfig(
    endpoint: "https://kelivela.example.com",
    token: "secret",
    templateID: "reference",
    templateVersion: "1"
)
let session = try KelivelaSession.open(config, idempotencyKey: "run-123")
let tools = session.tools()
// Register `tools` with AgentOptions, then close the session.
_ = try session.close()
```

`KelivelaSession.attach` connects to an existing sandbox. Configure `cleanup` as
`destroy` (default) or `detach`; `close` waits for confirmed destruction only
for `destroy`. The adapter validates endpoint scheme, token, template, TTL, and
cleanup mode, and does not prove isolation or live-provider compatibility.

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

## OpenTelemetry, Retriever, and Delegation

`OtelSink` maps Core events to OTLP/HTTP spans over an injected
`OtelTransport`. Event data is excluded unless its key is allowlisted in
`allowedDataKeys`; non-2xx responses raise `OTEL_HTTP`.

`FuncRetriever` and `retrieveDocuments` provide a document/query/limit seam.
`Contract04Delegation` governs child runs with inherited policy, frozen scope,
immutable depth and shared atomic budgets. Shared `SubagentRequest`,
`SubagentResult`, `SubagentTask` and `SubagentRunner` DTOs remain available.
The legacy ungoverned `SubagentManager` was removed; migrate callers to
`Contract04Delegation`.

## Process plugin host

`PluginProcessHost` speaks the framework JSON-Lines process plugin protocol with
token authentication, health handshake, invocation timeout, and typed errors.
## Execution Contract 0.4.0

The governed `CandidateRunner` path adds private approval snapshots, final
target/argument reauthorization and fail-closed policy errors. Portable
configuration is assembled through `Contract04Config` with hosted
`Contract04Bindings` and `Contract04McpPlan` resources; required bindings and
extension plans are resolved before transports open, borrowed host resources
are never closed by the assembly, candidate-owned resources close in reverse
order with bounded cleanup, and runs pin the effective revision and frozen tool
identities. `Contract04Delegation` governs child runs with inherited policy,
frozen scope, immutable root depth and a shared atomic budget ledger, using
real `CandidateRunner` runs for child models/tools.

Legacy `0.3.0` documents remain isolated in `PortableSharedConfig`; the new
0.4.0 assembler accepts exact `0.4.0` only. Native test entry points are in
`Tests/PraxoCoreTests/Spec04*.swift` (run by `swift test` in CI) and the local
Windows no-exe DLL+ctypes harness is
`Tests/run_spec04_local_noexe.py`; packaged-artifact acceptance is
`Tests/run_spec04_artifact_consumer.py` (native executable in CI,
`--no-exe` DLL+ctypes locally).

## Limits

- Core is an execution framework, not a model provider, hosted agent service,
  crawler, workflow engine, or production sandbox.
- Checkpoints are recovery hints, not transactions. Core does not provide
  durable execution, exactly-once effects, or an effect ledger.
- Provider credentials, authentication, retries, and durable state remain
  application-owned.
- MCP uses caller-supplied transports; no remote MCP service is bundled.
- The split package includes the streaming scope; use the versioned split repository for SPM consumption and check registry status for the recorded release.
- Go remains the reference implementation; full Go feature parity is not
  claimed.

## Layout

- `Sources/PraxoCore/` library.
- `Sources/PraxoConformance/` wire and core vector runner.
- `api-snapshot.py` and `api/` public API snapshot.
- `Tests/PraxoCoreTests/` XCTest coverage.

## Release

Planned source tag shape: `swift/v0.24.0`. The tag targets `SPEC_VERSION` `0.4.0`. SPM and
Swift Package Index consumption require a split repository with root
`Package.swift` and plain semver tags; see [PUBLISHING.md](PUBLISHING.md).


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/swift/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/swift/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/swift/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/swift/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/swift/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/swift/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/swift/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Swift Package Index](https://swiftpackageindex.com/axisvela/praxo-core-swift)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-swift) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

