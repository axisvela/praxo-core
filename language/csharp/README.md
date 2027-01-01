# PRAXO-CORE C# Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native .NET Core: an agent loop with tool registration and dispatch, policy
hooks, typed events, memory, checkpoints, context budgets, middleware, JSON
Schema validation, and plugin manifest parsing. It runs in-process and does not
require a hosted service.

- `SPEC_VERSION`: `0.5.0` for current version `0.25.0`
- Source version: `0.26.1` (latest source tag `csharp/v0.26.1`)
- License: MIT
- Dependencies: none beyond the .NET base class library
- The NuGet package is `Praxo.Core`; the KELIVELA adapter is `Praxo.Core.Kelivela@0.1.0`.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for C#, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Upgrading from 0.14.0

0.15.x requires a Policy unless `AllowNoPolicy` is set and an explicit
`ToolScope`. A caller that previously used only `AllowedTools` must add
`Scope = ToolScope.Named(...)` or use `AgentOptions.Legacy` during migration.
Current `0.26.1` carries the `0.4.0` contract.

## Get started

Install the published package:

```bash
dotnet add package Praxo.Core
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [C# documentation](https://axisvela.github.io/praxo-core/languages/csharp/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Examples

Runnable examples live under [`language/csharp/examples`](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/service) with introspection, revocation, and OIDC/JWKS |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples/event-sink) |

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/csharp/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/csharp/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/csharp/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/csharp/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/csharp/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/csharp/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [NuGet](https://www.nuget.org/packages/Praxo.Core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-csharp) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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


## Install

```bash
dotnet add package Praxo.Core
```

## PII and event redaction

`PiiMiddleware` covers model content, content-block text, historical tool-call arguments, and tool results. By default content-block `ImageUrl`/`Data` fields and event-sink payloads remain unchanged; `PiiBlockPolicy` applies explicit keep/drop/reject decisions to structured fields, and `PiiRedactedSink` redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system.

## Scope

The Core implements all eleven vector groups: toolcall, jsonschema, plugin,
checkpoint, event, memory, policy, stream, context, middleware, and agent loop.
It also includes a synchronous `OpenAiCompatibleModel` and a streaming variant.
The agent loop supports `RunStream`, cooperative cancellation through
`AgentOptions.CancellationToken`, bounded parallel tool execution through
`AgentOptions.MaxParallelTools`, and human-in-the-loop interrupt decisions
through `AgentOptions.InterruptOn` and `OnInterruptDecision`. The public API is
idiomatic C#; wire shapes
keep the Go casing (`image_url`, `runId`, `plugin_id`).

Governed delegation is provided by `Praxo.Core.Delegation.GovernedDelegation04`
with the shared `SubagentRequest`, `SubagentResult`, `SubagentTask`, and runner
contracts. The legacy ungoverned `SubagentManager` was removed.

## Build and test

```bash
dotnet build language/csharp/Praxo.Core/Praxo.Core.csproj
dotnet run --project language/csharp/Praxo.Conformance
dotnet run --project language/csharp/Praxo.Tests
dotnet run --project language/csharp/Praxo.Conformance -- --check-api
dotnet run --project language/csharp/samples/VbSample
```

Local toolchain used by the repository maintainers lives at `D:\dev\dotnet`.
On CI, use the standard `actions/setup-dotnet` job.

## Quickstart

```csharp
using Praxo.Core;

var model = new StaticModel("hello");
var agent = new Agent(new AgentOptions(model));
var result = agent.Run(new Session("demo"), "hello");
Console.WriteLine(result.Output);
```

Tools are registered on `AgentOptions.Tools`:

```csharp
var registry = new ToolRegistry();
registry.Register(new FuncTool("echo", "Echo arguments", args => args.DeepClone()));

var agent = new Agent(new AgentOptions(model)
{
    Tools = registry,
    MaxSteps = 8,
});
```

## Tutorials and Reference Applications

Scenario tutorials are bounded teaching slices. Reference applications are
portfolio integrations whose end-to-end acceptance remains in the roadmap.

### Scenario Tutorials

| Scenario | Tutorial |
| --- | --- |
| TL-07 Airport recovery | [airport-recovery](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/airport-recovery) |
| Architecture graph | [architecture-graph](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/architecture-graph) |
| BOM review | [bom-review](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/bom-review) |
| Construction safety | [construction-safety](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/construction-safety) |
| Contract review | [contract-review](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/contract-review) |
| Due diligence | [due-diligence](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/due-diligence) |
| Healthcare scheduling | [healthcare-scheduling](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/healthcare-scheduling) |
| OP-01 Internal service desk | [internal-service-desk](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/internal-service-desk) |
| HC-04 Medical coding | [medical-coding](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/medical-coding) |
| Order review | [order-review](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/order-review) |
| Phishing awareness | [phishing-awareness](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/phishing-awareness) |
| CT-03 Public approval | [public-approval](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/public-approval) |
| OP-04 RPA reconciliation | [rpa-reconciliation](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/rpa-reconciliation) |
| Sales CRM | [sales-crm](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/sales-crm) |
| SE-04 Test generation | [test-generation](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/test-generation) |
| Trial screening | [trial-screening](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/trial-screening) |
| SE-05 Zero-trust review | [zero-trust-review](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial/zero-trust-review) |

Index: [language/csharp/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/csharp/Tutorial).

### Reference Applications

| Application | Status |
| --- | --- |
| [Industrial maintenance review](application/industrial-maintenance/README.md) | Source implementation; local self-tests and build pass; CI job added; acceptance pending |

See the [reference application portfolio](https://github.com/axisvela/praxo-core/blob/main/docs/project/planning/roadmap.md#reference-application-portfolio)
for acceptance criteria and current limits.

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Model adapters

- `OpenAiCompatibleModel` for OpenAI, DeepSeek, Kimi/Moonshot, OpenRouter,
  Groq, and Together endpoints.
- `AnthropicModel` for the Anthropic Messages API.
- `GeminiModel` for the Gemini generateContent API.

Each adapter accepts an injected `HttpClient` so tests can use a fake transport.
The supplied client and its handler are used unchanged. Caller-supplied clients
own redirect policy; disable automatic redirects
(`SocketsHttpHandler { AllowAutoRedirect = false }`) because .NET forwards
custom credential headers such as `x-api-key` and `x-goog-api-key` on
cross-origin redirects. Framework-created sink and MCP HTTP clients reject
redirects.

## Harmovela event sink

`HarmovelaSink` posts lifecycle events to `{BaseUrl}/events` as JSON envelopes
with `spec_version`, `id`, `type`, `source`, `created_at`, and a payload that
merges the event data with `session_id` and `run_id` when present.

```csharp
using Praxo.Core;

var options = new AgentOptions(model)
{
    Events = new HarmovelaSink(new HarmovelaSinkOptions
    {
        BaseUrl = "http://127.0.0.1:8790/aep/api",
    }),
};
var agent = new Agent(options);
```

Pass a `HarmovelaTransport` to inject a fake for tests. Limits: the sink adds no
authentication, retries, buffering, acknowledgements, ordering, or exactly-once
delivery. Filter sensitive event data at the caller, and use HTTPS for remote
endpoints. Provider and event-sink HTTP responses are limited to 16 MiB, error
diagnostics to 64 KiB, and SSE lines/messages to 8 MiB with 64 MiB cumulative
MCP stream input. Provider error bodies over the 64 KiB diagnostic limit are
replaced by a bounded size-limit diagnostic instead of being inlined.

## MCP stdio client

`McpClient` spawns a child process and speaks newline-delimited JSON-RPC 2.0.
It performs the `initialize` / `notifications/initialized` handshake, follows
`tools/list` cursors, rejects repeated cursors and duplicate names, preserves
`inputSchema`, and maps `tools/call` structured or text content.

```csharp
using System.Text.Json.Nodes;
using Praxo.Core;

using var client = new McpClient(new McpServerOptions
{
    Command = "my-mcp-server",
});
client.Connect();

var registry = new ToolRegistry();
client.RegisterTools(registry);

var result = client.CallTool("echo", new JsonObject { ["text"] = "hi" });
```

Registering MCP tools does not bypass policy: the agent still authorizes every
`tool.invoke` action and applies its allowlist and middleware. Limits: stdio
transport only, no remote transport or authentication, and MCP output remains
untrusted content. Operations are bounded by the client timeout (default 30
seconds), timeouts send `notifications/cancelled`, and `Close` terminates the
child process.

## Process plugin host

`PluginProcessHost` speaks the framework JSON-Lines process plugin protocol:
token authentication through `PRAXOVELA_PLUGIN_TOKEN`, health handshake,
invocation timeout, cooperative cancel, and typed call errors.
## Layout

- `Praxo.Core/` library.
- `Praxo.Conformance/` vector runner and API snapshot tool.
- `Praxo.Tests/` dependency-free core tests.
- `samples/VbSample/` VB.NET consumer sample.
- `api/<version>.txt` immutable per-version public API snapshots.

## Release

Latest source tag: `csharp/v0.26.1`. It targets `SPEC_VERSION` `0.5.0`. See
[CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

