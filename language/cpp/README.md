# PRAXO-CORE C++ Framework Implementation

**Native C++ Framework for PRAXO-CORE.** C++20 implementation of the governed agent contract. The normative contract
is [`spec/`](../../spec/README.md); Go remains the reference implementation.

- `SPEC_VERSION`: `0.5.0`
- Framework version: `0.26.0`
- Tier: core
- License: MIT
- Dependencies: C++20 standard library; the optional `ProcessPluginHost` links
  the C Core library

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for C++, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.


## Get started

With xmake:

```bash
xrepo install praxo-core-cpp
```

Or build from source with CMake as shown below.

## Quickstart

```cpp
#include "praxo/agent.hpp"

praxo::AgentOptions options(std::make_shared<praxo::StaticModel>("hello"));
auto result = praxo::run_agent(
    std::move(options),
    praxo::Session{"demo", {}},
    "hello",
);
std::cout << result.output << "\n";
```

Tools register on the options object:

```cpp
auto registry = std::make_shared<praxo::ToolRegistry>();
registry->register_tool(std::make_shared<praxo::FuncTool>(
    "echo", "Echo arguments",
    [](const praxo::Json& arguments) { return arguments; }));
options.tools = registry;
```

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for C++.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [bom-review](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/bom-review) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [construction-safety](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/construction-safety) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [container-yard](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/container-yard) | A bounded first slice of TL-02, not a terminal operating system. It replans fixed synthetic container jobs under resource constraints and drafts a review-only schedule. No crane... |
| [drone-fleet-plan](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/drone-fleet-plan) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [dubbing-plan](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/dubbing-plan) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [eda-placement](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/eda-placement) | A bounded first slice of OG-05, not a foundry-valid physical-design flow. It reads a fixed synthetic placement grid and drafts a review-only placement with stated PPA proxies. N... |
| [fleet-map](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/fleet-map) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [household-robot](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/household-robot) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [industrial-edge](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/industrial-edge) | A scoped industrial tutorial over the native MIT C++ Core. It reads one fixed `edge-100` snapshot through an application-owned `DeviceAdapter` interface and drafts an operator m... |
| [materials-design](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/materials-design) | A bounded first slice of SC-04, not a validated materials-discovery pipeline. It evaluates fixed synthetic candidate properties and drafts the next review-only simulation. No va... |
| [mesh-review](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/mesh-review) | A bounded first slice of MD-05, not a CAD kernel or manufacturing-certification flow. It compares fixed synthetic mesh descriptors against stated constraints and drafts a review... |
| [mining-slope](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/mining-slope) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [molecule-screen](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/molecule-screen) | A bounded first slice of SC-02, not drug discovery. It ranks fixed synthetic molecular descriptors under stated constraints and drafts a review-only assessment. No efficacy, tox... |
| [ocean-routing](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/ocean-routing) | A bounded first slice of TL-03, not a navigation or fuel-optimization system. It compares fixed synthetic route/weather costs and drafts a review-only route. No navigation comma... |
| [production-scheduling](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/production-scheduling) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [quant-risk](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/quant-risk) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [storyboard-previs](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/storyboard-previs) | A bounded tutorial slice over the native C++ Core. It reads one fixed fixture, enforces scope and drafts a review-only result. No production write or external system access. |
| [traffic-signal-plan](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial/traffic-signal-plan) | A bounded first slice of CT-01, not a traffic-control system. It reads fixed junction queues, drafts a review-only green-time plan and checks it against deterministic limits. No... |

Index: [language/cpp/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial).

### Reference Applications

| Application | Status |
| --- | --- |
| [AI industrial edge agent](https://github.com/axisvela/praxo-core/tree/main/language/cpp/application) | Source/static-library host; deterministic fixture and live-transport source; no executable or runtime acceptance |

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## PII and event redaction

`PiiRedactor` provides text and value redaction helpers. `PiiRedactedSink` wraps an event sink and redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system; content-block structured fields remain application-owned in this implementation.

## Scope

The Core implements all eleven vector groups: toolcall, JSON Schema, plugin,
memory, event, stream, checkpoint, policy, context, middleware, the agent loop,
and human-in-the-loop interrupt decisions. It includes a public API snapshot and
a dependency-free test runner.

### 0.4.0 contract

Source version `0.25.0`, pushed source tag `cpp/v0.26.0`, adds the public
`praxo/contract04.hpp` entry points. xmake upstream currently indexes `0.17.0`;
the `0.24.1` xmake recipe update is in open PR [xmake-io/xmake-repo#11589](https://github.com/xmake-io/xmake-repo/pull/11589).

- `contract04::governed_options(options, names, allow_no_policy)` requires a
  policy unless explicitly opted out and freezes tool names and instances;
  an explicit empty `names` vector grants no tools. Construct `Agent` from the
  returned options and call `Agent::run`.
- `contract04::assemble(text, bindings, options)` (or `load`) strictly parses a
  bounded UTF-8 `praxo.config/v1` document with exact contract `"0.4.0"`.
  Host callbacks supply models, policies, tools, MCP leases and extension plans.
  A successful `ConfigAssembly` runs against a stable revision; `release`/`close`
  blocks new runs, retains active-run leases and closes owned resources once
  in reverse order when the last run finishes. Borrowed resources are not closed.
- `contract04::DelegationManager` admits children before its bounded worker queue.
  Pass an explicit `DelegationLimits` (child runs, model calls, tool calls,
  maximum depth), host tools/ceiling and a mandatory policy for real Agent runs.
  Children use opaque parent handles, inherited policy chains and one mutex-held
  root ledger. Admission is cumulative; started calls never refund budget.
  `DelegationUsage::effects` counts started tool dispatches, not confirmed remote
  effects. Canceled remote work is not claimed to be rolled back.

Approval callbacks receive a private value copy; mutation cannot replace the
approved call. Explicit HITL edits remain reauthorized. Policy backend exceptions
fail closed with `AGENT_POLICY_FAILED`. The experimental legacy loader in
`src/portable_shared.hpp` remains contract `0.3.0` only, and
`candidate::kTargetSpecVersion` retains its version-specific historical value.
No legacy ungoverned `SubagentManager` public symbol is exposed. The synchronous
`subagent_run` helper seam remains as documented; governed delegation is
available through `contract04::DelegationManager`.

C++ MCP uses a caller-supplied transport, not bundled HTTP sockets or a process
transport. Tests exercise the real `McpClient` through a threaded JSON-RPC
NDJSON/HTTP framing loopback. They do not verify native sockets, stdio process
reaping or HTTP session DELETE. Host callbacks and model/tool implementations
must be thread-safe and own captured lifetimes. Timed-out cleanup continues on
an owning detached task; timeout reports do not claim confirmed remote cleanup.

Acceptance status: native baseline and component tests ran on Windows/MinGW
before the user's no-new-executable constraint. Subsequent changes have only
static validation. Final native reruns and isolated artifact/omission acceptance
are **blocked_by_user_no_exe**. The first artifact attempt failed its imported
library origin check; the script correction is not runtime-verified. Linux,
macOS, MSVC, Meson and xmake builds are unverified locally for this source version.

## Adapters and integrations

<details>
<summary>Adapter and integration details</summary>

### Harmovela Event Sink

```cpp
#include "praxo/harmovela.hpp"

praxo::HarmovelaSink sink(
    "http://127.0.0.1:8790/aep/api", "praxo-core", "0.2", transport, clock);
praxo::Event event;
event.type = "tool.call";
event.session_id = "s1";
event.run_id = "run-1";
event.data = praxo::Json::object();
event.data["name"] = "echo";
sink.emit(event);
```

`HarmovelaSink` posts to `{baseUrl}/events` with
`content-type: application/json` and the documented `spec_version`, `id`,
`type`, `source`, `created_at`, and merged `payload` envelope. The C++ Core
bundles no HTTP client, so callers provide a `HarmovelaTransport`; a
`HarmovelaClock` makes timestamps deterministic. A 2xx status is success; any
other status throws `HARMOVELA_HTTP` with the status and a bounded response
body.

The sink adds no authentication, retries, buffering, ordering, or
exactly-once-delivery guarantee. Apply caller-side filtering because event data
may contain sensitive content, and use HTTPS for remote endpoints.

### OpenAI-Compatible Adapter

`praxo/openai_compat.hpp` provides a `Model` with an injected transport. It maps
role/content messages, assistant tool calls, tool results, and tool specs to the
OpenAI request shape, and maps `message.content`, `message.tool_calls`
(arguments parsed from the provider JSON string), `usage`, and `finish_reason`
back to `praxo::Response`. Invalid tool arguments throw `PROVIDER_JSON`; a
missing base URL throws `PROVIDER_HTTP` before any transport call.

An optional `OpenAICompatibleStreamTransport` returning SSE text enables
`generate_stream`. Content, fragmented tool calls, usage, and `finish_reason`
are reassembled, and each text delta is forwarded to
`AgentOptions::on_delta`. `OpenAICompatibleChunkTransport` adds an interruptible
chunk seam: the transport receives an `OpenAICompatibleChunkCallback`, pushes
response bytes as they arrive for incremental delta delivery, and returns the
complete SSE body for final reassembly. `Model::generate_stream` defaults to
`generate` for models that do not stream.

No HTTP client is bundled. The transport callback is the only network seam, so
production use requires a caller-provided POST implementation. Adding one is a
separate dependency decision: a reviewed libcurl build (MIT-style license) or a
platform socket client (Winsock/POSIX, platform-specific) would each need its
own build, licensing, and error-mapping review. Tests inject a fake transport
and make no network calls. The Anthropic adapter supports SSE streaming via an
optional `AnthropicStreamTransport` and `GeminiStreamTransport`; both providers reassemble SSE.
`MODEL_STREAM` reports truncated or malformed SSE input.

```cpp
#include "praxo/openai_compat.hpp"

praxo::OpenAICompatibleOptions config;
config.base_url = "https://api.example/v1";
config.model = "provider-model";

praxo::OpenAICompatible adapter(config,
    [](const std::string& url, const praxo::Json& payload,
       const std::map<std::string, std::string>& headers) {
        return post_json(url, payload.dump(), headers);
    },
    [](const std::string& url, const praxo::Json& payload,
       const std::map<std::string, std::string>& headers) {
        return post_sse(url, payload.dump(), headers);
    });
auto response = adapter.generate(request);
```

Set `AgentOptions::on_delta` to have the agent call the streaming path.

### Anthropic and Gemini Adapters

`praxo/anthropic.hpp` and `praxo/gemini.hpp` provide the same transport-seam
contract for Anthropic Messages and Gemini generateContent.

```cpp
#include "praxo/anthropic.hpp"
#include "praxo/gemini.hpp"

praxo::AnthropicOptions claude_options;
claude_options.model = "claude-sonnet-4-5";
claude_options.api_key = "ak";
praxo::Anthropic claude(claude_options, transport);

praxo::GeminiOptions gemini_options;
gemini_options.model = "gemini-2.5-pro";
gemini_options.api_key = "gk";
praxo::Gemini gemini(gemini_options, transport);
```

Both adapters map tool calls, tools schemas, usage, finish reasons, and provider
errors. Callers provide the HTTP transport.

### KELIVELA Sandbox Adapter

`praxo/kelivela.hpp` maps a KELIVELA sandbox to the Core `Tool` interface with
`fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute`. The adapter uses
a caller-supplied `KelivelaTransport`; no HTTP client is bundled.

```cpp
#include "praxo/kelivela.hpp"

praxo::KelivelaConfig config(
    "https://kelivela.example.com", token, "reference", "1");
config.transport = transport;
praxo::KelivelaSession session = praxo::kelivela_open(config, "run-123");
auto tools = session.tools();
// Register tools with the agent, then close the session.
praxo::Json sandbox = session.close();
```

`KelivelaSession::attach` is exposed through `kelivela_attach`. Configure
`cleanup` as `destroy` (default) or `detach`; `close` waits for confirmed
destruction only for `destroy`. The adapter validates endpoint scheme, token,
template, TTL, and cleanup mode, and does not prove isolation or live-provider
compatibility.

</details>

## Development

<details>
<summary>Runtime options, build/test, layout, and release</summary>

### Runtime options

- `cancellation` is a predicate checked before model work and before and after
  each tool. Cancellation raises `AGENT_CANCELLED` after after-run cleanup.
- `on_stream` receives `StreamPart` values for `values` and `messages`. A
  callback error aborts the run instead of completing it.
- `max_parallel_tools` runs tool invocations with `std::async` within each batch
  and preserves result order. Tool implementations own their thread safety.
- `CallLimit::before_run` scopes counters by run ID so independent runs do not
  share limits.
- `parse_sse_stream` parses OpenAI-compatible server-sent-event text and throws
  `MODEL_STREAM` for truncation or malformed half packets.

### Build and test

With CMake and a C++20 compiler:

```bash
cd language/cpp
cmake -S . -B build
cmake --build build
ctest --test-dir build --output-on-failure
python api-snapshot.py --check
```

With Zig on Windows:

```powershell
cd language/cpp
zig c++ -std=c++20 -Iinclude src/agent.cpp src/jsonschema.cpp src/middleware.cpp `
  src/plugin.cpp src/runtime.cpp src/toolcall.cpp conformance/main.cpp `
  conformance/run.cpp -o build/praxo-cpp-conformance.exe
.\build\praxo-cpp-conformance.exe
```

### Layout

- `include/praxo/` public headers.
- `src/` implementation.
- `conformance/` vector runner.
- `tests/` core tests.
- `api-snapshot.py` and `api/` public API snapshot.

### Release

Tag shape: `cpp/v0.26.0`. The source tag targets `SPEC_VERSION` `0.5.0`. See
[CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

</details>

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/cpp/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/cpp/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/cpp/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/cpp/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/cpp/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/cpp/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/cpp/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [xmake](https://packages.xmake.io/packages/praxo-core-cpp)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-cpp) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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
