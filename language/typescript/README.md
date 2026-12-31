# PRAXO-CORE TypeScript Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed TypeScript runtime for governed AI
agents. It provides the agent loop, policy and approval seams, tool execution,
events, checkpoints and model adapters, while your application keeps ownership
of identity, storage and business effects.

- Typed models, tools, events and sessions.
- Policy hooks, explicit tool scope, approvals, PII redaction and call limits.
- Context budgets, checkpoints, middleware and fallback models.
- Streaming, `AbortSignal` cancellation, and OpenAI-compatible, Anthropic and
  Gemini adapters.
- No runtime dependencies; Node.js 20 or newer.

Current source is `0.29.0`, bound to `SPEC_VERSION` `0.5.0` with governed
defaults; the `0.21.1` patch maps deadline aborts deterministically to the
dedicated deadline error. The npm package is `@axisvela/praxo-core` and includes
portable configuration. See
[release status](https://axisvela.github.io/praxo-core/languages/registry-status/)
and [governance migration](https://axisvela.github.io/praxo-core/project/release/migration-governance/).

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for TypeScript, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Install and quickstart

```bash
npm install @axisvela/praxo-core
```

The smallest deterministic run registers one tool, allows only that tool, and
returns a final answer:

```ts
import {
  Agent,
  FuncTool,
  Registry,
  ROLE_ASSISTANT,
} from "@axisvela/praxo-core";

class EchoModel {
  async generate() {
    return {
      message: { role: ROLE_ASSISTANT, content: "hello" },
    };
  }
}

const tools = new Registry();
tools.register(new FuncTool("echo", "Echo", (args) => args));

const agent = new Agent({
  model: new EchoModel(),
  tools,
  allowedTools: ["echo"],
  policy: { authorize: () => ({ allowed: true }) },
});

const result = await agent.run({ id: "session-1" }, "hi");
console.log(result.output, result.steps, result.usage);
```

For a complete application with governed checks and a deny path, use the
[independent consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/consumer).
The source also accepts explicit `scope`; governed construction rejects a
missing policy or omitted tool scope.

## What you get

| Area | Included |
| --- | --- |
| Agent loop | Tool calls, multi-step runs, parallel tools, structured output |
| Governance | Policy hooks, explicit tool scope, approvals, PII middleware, call limits, path checks |
| Runtime | Context budgets, checkpoints, events, streaming, cancellation |
| Integration | OpenAI-compatible (OpenAI, DeepSeek, Kimi), Anthropic, Gemini, MCP, OTel |

## Governance and safety defaults

- A policy is required unless the application explicitly opts out.
- Tool scope is explicit: `none`, named tools, or a snapshot of all registered
  tools. Empty scope is valid and exposes zero tools.
- Final tool arguments are authorized again before invocation.
- HITL supports approve, edit, reject and respond; edited calls are
  reauthorized.
- Calls outside policy or scope fail closed with zero tool effects.
- PII middleware, path checks and call limits are available; they are not a
  complete security sandbox. PII redaction covers model content strings,
  content-block text, historical tool-call arguments, and tool results. By
  default, content-block `imageUrl`/`data` fields and event-sink payloads remain
  unchanged; `PIIBlockPolicy` applies explicit `keep`/`drop`/`reject` decisions
  to structured fields, and `PIIRedactedSink` redacts copies of emitted event
  data without mutating original events or execution arguments. Regex rules are
  not a complete DLP system. Provider and event-sink HTTP responses are limited
  to 16 MiB, error bodies and bounded diagnostics to 64 KiB, and cumulative
  provider/MCP SSE input to 64 MiB.

These APIs are the integration boundary. Your host still owns authentication,
tenant isolation, durable approvals, effect reconciliation and audit storage.

## Adapters

| Adapter | Status |
| --- | --- |
| OpenAI-compatible model | Native non-streaming and SSE |
| Anthropic model | Native Messages API and SSE |
| Gemini model | Native `generateContent` and SSE |
| MCP client | Native stdio and Streamable HTTP 2025-03-26 |
| Harmovela event sink | Native HTTP envelope sink |
| OpenTelemetry | Native transport seam; caller supplies OTLP/HTTP transport |
| KELIVELA | Optional sandbox adapter at `dist/adapters/kelivela`; compiles and runs injected clients without `@axisvela/kelivela-open`, which is loaded lazily only for the default client |

Adapter details and limits are in the [TypeScript documentation](https://axisvela.github.io/praxo-core/languages/typescript/)
and the [examples](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples).
OpenAI-compatible streaming requests `stream_options.include_usage`; a server
that rejects that option with HTTP 400/422 is retried once without it.
`Response.usage` is omitted when usage was not measured and is present with
zero values for measured zero. With `maxTokens`, unknown usage fails closed;
without a budget, the optional `Result.usage` is `undefined` when any step had
unknown usage.
JSON Schema `pattern` uses portable RE2 subset v1: full-text anchors, ASCII
shorthand classes and word boundaries, literal/range Unicode characters, and
explicit rejection of lookaround, backreferences, inline flags, Unicode
property classes, POSIX classes and Unicode scripts.
MCP registration still goes through normal Agent policy and authorization; MCP
authentication belongs to the transport or server session. Harmovela adds no
authentication, retries, buffering, ordering or exactly-once delivery.

### SPEC 0.5.0 execution correlation profile

The native correlation profile is exported from `correlation` and the package
root while preserving `ExecutionCorrelation` and `currentCorrelation`:

- Snapshot/ref/causal validation (`validateSnapshot`, `validateRef`,
  `validateLink`, `validateId`, `projectRef`) with untrusted handling and
  exact byte/format limits.
- Native transitions and projection (`startRun`, `startAction`, `startAttempt`,
  `authorizeRetry`, `resumeRun`, `addCausalLink`, `addDomainRef`,
  `resolveContext`, `project`).
- Strict W3C helpers (`validateTraceparent`, `formatTraceparent`,
  `validateTracestate`, `encodeObservation`, `decodeObservation`) excluding
  baggage.
- Bounded `encodeEnvelope`/`decodeEnvelope`, `encodeWorker`/`decodeWorker`,
  `encodeMcpMeta`/`decodeMcpMeta`, `encodeSnapshot`/`decodeSnapshot`,
  `adoptContext`/`adoptWorkerContext`/`adoptMcpContext`, and product mappings
  with authority separation.
- Bounded `AGENT_CORRELATION_INVALID` / `AGENT_CORRELATION_CONFLICT` errors,
  `currentSnapshot` / `withSnapshot` context helpers, and the native
  `dist/conformance/correlation` runner covering all 56 contract vectors plus
  COR-01..24.

### OpenTelemetry lifecycle observer

`adapters/otel` exports `Lifecycle` (alias `OtelLifecycle`), a `lifecycle-v1`
observer that consumes Core lifecycle hooks and records real `agent.run`,
`policy.evaluate`, `model.generate`, `model.attempt`, `tool.invoke` and
`tool.attempt` spans with durations, nested topology, optional links, bounded
outcome/error attributes and the `praxo.execution.runs`,
`praxo.execution.run.duration` and `praxo.execution.attempts` metrics. Pass it
as `AgentOptions.lifecycle`; call `await observer.flush()` to send buffered
OTLP/HTTP JSON through a caller-supplied transport. Correlation identifiers are
omitted by default, and prompts, arguments, results, grants, approval tokens,
credentials, provider bodies and raw error messages are never collected.

`W3CPropagator` injects and extracts strict lowercase `traceparent`/`tracestate`
headers; `baggage` is excluded by default and invalid headers fail closed.
Passing the same `Lifecycle` as both `events` and `lifecycle` deduplicates the
legacy event projection.

## Examples

| Goal | Example |
| --- | --- |
| Install, allow one call, deny one call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/consumer) |
| Connect a live model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/mcp) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/hitl) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples/streaming) |

Scenario tutorials and reference applications live under
[`language/typescript/Tutorial`](https://github.com/axisvela/praxo-core/tree/main/language/typescript/Tutorial)
and [`application/storefront`](https://github.com/axisvela/praxo-core/tree/main/language/typescript/application/storefront).
They are source implementations with explicit limits, not portfolio acceptance.

## Contract and compatibility

The normative contract is [`spec/`](https://github.com/axisvela/praxo-core/blob/main/spec/README.md);
Go remains the reference implementation. Current source `0.29.0` supports
`SPEC_VERSION` `0.5.0` and passes TypeScript conformance and parity checks.
Source tags and registry versions are separate; see [CHANGELOG.md](CHANGELOG.md) and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/).
VFS is not yet implemented.

### Stable public surface

| Area | Public entry points |
| --- | --- |
| Agent | `Agent`, `AgentOptions`, `Session`, `Result` |
| Models | `Model`, `Request`, `Response`, `Message`, `ToolCall` |
| Tools | `Tool`, `Registry`, `FuncTool`, `ToolScope` |
| Policy and approvals | `Hook`, `Action`, `Decision`, `PathChecker`, HITL decisions |
| Events and state | `Event`, `Sink`, `Checkpoint`, `Allowlist`, context budgets |
| Middleware | Call limits, fallback, PII, structured output, tool selection |
| Adapters | OpenAI-compatible, Anthropic, Gemini, MCP, Harmovela, OTel |

The checked-in API baselines are `api/<version>.txt` and
`api/<version>.signatures.txt`. They record exported names, constructors, fields,
optionality, method and function signatures. They are a TypeScript declaration
gate, not a binary ABI or runtime-behavior guarantee. Run `npm run api:check`.

## Requirements

- Node.js 20 or newer.
- No runtime dependencies.

## Build and test

```bash
cd language/typescript
npm ci
npm run build
npm run conformance
node --test tests
```

The release job packs the tarball, installs it in an isolated consumer, and runs
the installed smoke checks. A source tag or registry presence is not, by itself,
consumer acceptance.

## Process plugin host

`ProcessHost` speaks the framework JSON-Lines plugin contract with token
authentication, health handshake, invocation timeout, cancellation and typed
call errors. See [the plugin guide](https://axisvela.github.io/praxo-core/guides/plugins/).

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/typescript/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/typescript/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/typescript/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/typescript/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/typescript/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/typescript/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/typescript/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [npm](https://www.npmjs.com/package/@axisvela/praxo-core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-typescript) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

## Community

- [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions)
- [GitHub Issues](https://github.com/axisvela/praxo-core/issues)
- [X](https://x.com/axisvela) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [YouTube](https://www.youtube.com/@axisvela)
- [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977)
- [Documentation](https://axisvela.github.io/praxo-core/)

## License

MIT. See [LICENSE](LICENSE).
