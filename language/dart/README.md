# PRAXO-CORE Dart Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native Dart Core: an agent loop with tool registration and dispatch, policy
hooks, typed events, memory, checkpoints, context budgets, middleware, OTel and Harmovela sinks, MCP, retriever and governed delegation, JSON
Schema validation, and plugin manifest parsing. It runs in-process and does not
require a hosted service.

The normative contract is [`spec/`](../../spec/README.md); Go remains the
reference implementation.

- `SPEC_VERSION`: `0.5.0`
- Core version: `0.23.1`
- Tier: core
- License: MIT
- Dependencies: Dart standard library only
- Published on pub.dev as `praxo_core`; published version `0.21.0`; source tag `dart/v0.23.1`
- Publishing setup: [PUBLISHING.md](PUBLISHING.md)

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Dart, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Install

```bash
dart pub add praxo_core
```

## Quickstart

```dart
import 'package:praxo_core/praxo_core.dart';

void main() {
  final agent = Agent(AgentOptions(StaticModel('hello')));
  final result = agent.run(const Session(id: 'demo'), 'hello');
  print(result.output);
}
```

Tools register on the options object:

```dart
final registry = Registry();
registry.register(FuncTool('echo', 'Echo arguments', (arguments) => arguments));

final options = AgentOptions(StaticModel('hello'))
  ..tools = registry
  ..maxSteps = 8;
```

## Examples

The pub package ships a minimal [`example/`](example) and links the full
repository examples. Fifteen runnable themes live under
[`language/dart/examples`](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples):

| Example | What it shows |
| --- | --- |
| [consumer](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/consumer) | Deterministic model, one tool, allow/deny |
| [live-model](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/live-model) | OpenAI-compatible endpoint and `get_time` |
| [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/structured-output) | Schema validation and rejection |
| [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/identity-policy) | Trusted principal and denial |
| [service](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/service) | Transport-neutral request handler |
| [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/checkpoint) | Allowlisted checkpoint round trip |
| [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/session-checkpoint) | Multi-turn continuation |
| [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/event-sink) | Sink fan-out and filtering |
| [retry](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/retry) | Bounded retry and exhausted failure |
| [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/provider-fallback) | Primary/fallback selection |
| [streaming](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/streaming) | Chunk accumulation |
| [mcp](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/mcp) | MCP transport example |
| [hitl](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/hitl) | Approval, edit, and reauthorization |
| [representative-chain](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/representative-chain) | MCP record, delegation, OTel/Harmovela, denied edit |
| [advanced-delegation](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples/advanced-delegation) | Governed delegation scope and six governance checks |

These are deterministic local checks, not live-provider or production evidence.

## PII and event redaction

`PiiRedactor` provides text and value redaction helpers. `PiiRedactedSink` wraps an event sink and redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system; content-block structured fields remain application-owned in this implementation.

## Scope

Source `0.22.0`, published tag `dart/v0.23.1`, adds governance, portable
configuration/MCP and governed delegation under contract `0.4.0`. The pub.dev
package is published at `0.21.0`.

Public native entries from `package:praxo_core/praxo_core.dart`:

- `Agent.run` / `AgentOptions.prepareTool`: snapshot preparation, approval
  integrity, final edited-call authorization, fail-closed policy errors and
  execution-consistent history. The historical raw constructor retains its
  permissive defaults; `CandidateRunner` remains the explicit governed
  `0.3.0` compatibility constructor with required policy and explicit
  none/named/all scope.
- `Contract04Config.assemble` / `load`: strict bounded UTF-8 JSON, exact contract,
  host-resolved policy/model/tool/MCP bindings, preflighted extension plans,
  frozen identities, skipped optional-absent MCP records, pinned revision handles,
  bounded rollback and idempotent release. Only a truly absent optional binding
  skips; a present mismatch rejects.
- `Contract04Delegation`: trusted opaque parent handles, inherited policy chains,
  host ceiling and narrowed tools, immutable depth and explicit root-owned
  `childRuns` / `modelCalls` / `toolCalls` limits. `launchAgent` runs real Agents
  through a bounded worker queue. Check-and-debit is synchronous and atomic
  within one Dart isolate; async launch tasks cannot oversubscribe. Cancellation
  is cooperative; started work is not refunded and remote rollback is not claimed.

Keep old definitions on `tool/portable_config.dart` (`0.3.0` only); it rejects
`0.4.0` rather than upgrading silently. Use `Contract04Config` for new documents.
The legacy ungoverned `SubagentManager` was removed; migrate to
`Contract04Delegation`. Shared `SubagentRequest`, `SubagentResult`,
`SubagentTask` and `SubagentRunner` DTOs remain.
Neither API provides cross-isolate/process/distributed ledger synchronization.

MCP tests use real stdio and loopback HTTP clients and shared fake servers,
including child reaping, HTTP session DELETE and extension-activation rollback.
The synchronous Agent tool seam initiates host-owned asynchronous MCP calls;
the test host explicitly awaits their replies. This is not an asynchronous
Agent loop or a promise of remote exactly-once effects.
Local verification: Windows Dart 3.13.7; Linux, macOS and other Dart runtimes
remain unverified. Artifact consumers interpret an isolated installed source
archive; they generate no executable. AOT executable checks are
`blocked_by_user_no_exe`.

The Core implements all eleven vector groups: toolcall, JSON Schema, plugin,
memory, event, stream, checkpoint, policy, context, middleware, and the agent
loop. It includes a public API snapshot and a dependency-free test runner.

## Build and test

```bash
dart run conformance/run.dart
python api-snapshot.py --check
dart run test/run.dart
dart run test/spec04.dart
python test/run_spec04_artifact_consumer.py
```

Run from the `dart/` directory, or use `dart language/dart/conformance/run.dart` from the
repository root.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Dart.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [audiobook-production](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/audiobook-production) | A bounded first slice of [MD-06](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an audio-production pipeline. It reads a fixed licensed book fixtur... |
| [cbt-exercise](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/cbt-exercise) | A bounded first slice of [HC-05](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a therapist or crisis service. It walks a fixed synthetic CBT exerc... |
| [chronic-care](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/chronic-care) | A bounded first slice of [HC-02](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a clinical decision system. It summarizes fixed synthetic wearable... |
| [digital-twin-memory](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/digital-twin-memory) | A bounded first slice of [OG-06](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a personal memory hub. It stores one consent-scoped synthetic memor... |
| [marketing-segments](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/marketing-segments) | Fixed customer spend produces two high-value customers and a review-only campaign draft. No customer records, sends or live model. |
| [meeting-coordination](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/meeting-coordination) | A bounded first slice of [OP-02](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not full multi-party scheduling or calendar control. It reads a fixed c... |
| [onboarding-plan](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/onboarding-plan) | A bounded first slice of [OP-06](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an HR or permissions system. It reads a fixed employee profile and... |
| [travel-booking](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/travel-booking) | Fixed trip inventory produces a review-only fare hold. No payment, ticketing or inventory write. |
| [waste-collection](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial/waste-collection) | A bounded first slice of [CT-06](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a fleet-dispatch system. It reads a fixed collection queue and draf... |

Index: [language/dart/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial).

### Reference Applications

| Application | Status |
| --- | --- |
| [Cross-platform field service review](https://github.com/axisvela/praxo-core/tree/main/language/dart/application/field-service-review) | Shared Dart domain + Flutter boundary sketch; deterministic tests; no mobile runtime acceptance |

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## OpenAI-Compatible Adapter

`OpenAICompatibleModel` maps Core requests to `POST {baseUrl}/chat/completions`,
including messages, tools, tool choice, assistant tool calls, token usage, and
provider HTTP errors (`PROVIDER_HTTP`). `generateStream` sets `stream: true`,
parses SSE, reassembles content, fragmented tool calls, usage, and
`finish_reason`, and invokes the delta callback. Inject `streamTransport`
returning SSE text. The built-in synchronous HTTP transport fails closed with
`PROVIDER_HTTP` because `RawSynchronousSocket` cannot enforce `timeout`;
use `generateAsync` or inject a bounded transport. `generateStreamAsync` is not
part of the synchronous Agent seam.

```dart
final model = OpenAICompatibleModel(
  baseUrl: 'https://api.example.com/v1',
  model: 'provider-model-id',
  apiKey: Platform.environment['API_KEY'],
);
final response = await model.generateAsync(const Request(messages: [
  Message.text(roleUser, 'hello'),
]));
```

`generate` is synchronous for the existing `Model` seam; inject a synchronous
`transport` for local or deterministic calls. Without an injected transport,
`generate` rejects with `PROVIDER_HTTP` rather than blocking indefinitely on an
unbounded synchronous socket. `generateAsync` uses `dart:io`'s HTTP client,
enforces `timeout`, and supports `https`. Pass `transport` or `asyncTransport`
in tests to avoid network calls. Async provider responses are limited to 16 MiB
and error bodies to 64 KiB; synchronous event-sink default transports fail
closed and require an injected transport; HTTP MCP responses are limited to
8 MiB.

## Anthropic and Gemini Adapters

`AnthropicModel` maps the native Messages API with `generateStream` SSE\nreassembly. `GeminiModel` maps generateContent
APIs. Both provide synchronous and asynchronous generation, injectable
transports, tool-call mapping, usage, and provider error handling.

```dart
final claude = AnthropicModel(
  model: 'claude-sonnet-4-5',
  apiKey: Platform.environment['ANTHROPIC_API_KEY'],
);
final gemini = GeminiModel(
  model: 'gemini-2.5-pro',
  apiKey: Platform.environment['GEMINI_API_KEY'],
);
```

## MCP Client

`McpClient` implements a stdio JSON-RPC MCP session with initialize, paginated
tool listing, tool calls, timeouts, cancellation notifications, and a
`StdioMcpTransport` backed by `Process.start`. Tests can implement
`McpTransport` directly.

## KELIVELA Sandbox Adapter

`KelivelaConfig`, `KelivelaSession`, and `kelivelaTools` map a KELIVELA sandbox
session to the Core `Tool` seam. The adapter is self-contained and uses a
caller-supplied synchronous `KelivelaTransport`; no HTTP client or credentials
are bundled. It provides `fs.read`, `fs.write`, `fs.list`, `fs.delete`, and
`fs.execute`, with open, attach, and close lifecycle handling.

```dart
KelivelaHttpResponse transport(String method, Uri url,
    Map<String, String> headers, String? body) {
  // Perform the request with your own HTTP client.
  return const KelivelaHttpResponse(status: 200, body: '{}');
}

final config = KelivelaConfig(
  endpoint: 'https://kelivela.example.com',
  token: Platform.environment['KELIVELA_TOKEN']!,
  templateId: 'reference',
  templateVersion: '1',
  transport: transport,
);
final session = kelivelaOpen(config, 'run-123');
final tools = session.tools();
// Register `tools` with AgentOptions, then close the session.
session.close();
```

`kelivelaAttach` connects to an existing sandbox. Configure `cleanup` as
`destroy` (default) or `detach`; `close` waits for confirmed destruction only
for `destroy`. The adapter validates endpoint scheme, token, template, TTL, and
cleanup mode, and does not prove isolation or live-provider compatibility.

## Harmovela Event Sink

`HarmovelaSink` implements the native `EventSink` seam. It posts each event to
`POST {baseUrl}/events` with the documented envelope. Supply `transport` to run
without network access; it receives `(baseUrl, path, body, headers)` and returns
a `HarmovelaResponse`. Supply `clock` to return `(seconds, nanos)` for
deterministic ids and timestamps.

```dart
final sink = HarmovelaSink(
  baseUrl: 'http://127.0.0.1:8790/aep/api',
  source: 'praxo-core',
  specVersion: '0.2',
  transport: boundedHarmovelaTransport,
);
final options = AgentOptions(StaticModel('hello'))..events = sink;
final result = Agent(options).run(const Session(id: 'demo'), 'hello');
```

A 2xx status is success. Any other status throws `PraxoError` with code
`HARMOVELA_HTTP`; a missing base URL throws `HARMOVELA_URL`. The synchronous
default transport fails closed with `HARMOVELA_HTTP` because
`RawSynchronousSocket` cannot enforce timeouts; inject a bounded transport.
`OtelSink` and `OtelMetrics` fail closed with `OTEL_HTTP` for the same reason.
The sink adds no authentication, retries, buffering, ordering, or exactly-once
delivery. Use HTTPS and caller-side filtering for sensitive event data.

## Process plugin host

`PluginProcessHost` speaks the framework JSON-Lines process plugin protocol with
token authentication, health handshake, invocation timeout, cooperative cancel,
and typed call errors.

## Layout

- `lib/` package source.
- `conformance/run.dart` vector runner.
- `api-snapshot.py` and `api/` public API snapshot.
- `test/run.dart` test suite.

## Release

Tag shape: `dart/v0.23.1`. The pushed source tag targets `SPEC_VERSION` `0.5.0`.

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/dart/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/dart/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/dart/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/dart/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/dart/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/dart/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/dart/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [pub.dev](https://pub.dev/packages/praxo_core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-dart) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

