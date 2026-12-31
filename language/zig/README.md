# PRAXO-CORE Zig Framework Implementation

Zig 0.17 implementation of the PRAXO-CORE AI agent framework contract. The normative
contract is [`spec/`](../../spec/README.md); Go remains the reference
implementation.

- `SPEC_VERSION`: `0.5.0`
- Core version: `0.24.0`
- Planned source tag: `zig/v0.24.0`
- Tier: core
- License: MIT
- Dependencies: Zig standard library only

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Zig, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Execution Contract 0.4.0

`praxo-core-zig` `0.23.0` implements the active `0.4.0` governance, portable
configuration/MCP lifecycle, and governed delegation capabilities.

- Governance (`src/contract04/portable.zig` integration plus
  `src/spec04_governance.zig`): all 11 common `governance.json` vectors run on the
  real `candidate.Candidate` Agent path with tool middleware, policy backend
  failures, approval callback snapshot integrity, HITL edit reauthorization, and
  final call/history/effect checks. The Go-only `on-tool-call` seam is skipped
  explicitly and never counted as a pass.
- Portable configuration and MCP (`src/contract04/strict_json.zig`,
  `schema.zig`, `portable.zig`): strict bounded UTF-8 JSON parsing, unknown-field
  and null rejection, strict integer ranges and nested non-finite rejection,
  exact installed-contract checks, required/optional host-bound MCP binding
  resolution and skip records, extension preflight before opening transports,
  partial rollback with primary-error precedence and bounded cleanup diagnostics,
  borrowed-resource preservation, and pinned run revisions.
- Governed delegation (`src/contract04/delegation.zig`): root-owned shared
  budgets (`childRuns`, `modelCalls`, `toolCalls`), immutable depth, frozen child
  scope subset and host ceiling, inherited parent policy plus narrowing child
  policy, private reservation snapshots, pre-dispatch release, non-refunded
  started/failed calls, descendant cancellation, real Agent child and descendant
  runs, queued cancellation with zero runner entries, and atomic concurrent
  admission capacity enforcement.
- Legacy `0.3.0` portable-configuration loader isolation is preserved:
  `portable_shared_config.load` still accepts `0.3.0` documents and rejects
  `0.4.0` documents before model resolution; `candidate.TARGET_SPEC_VERSION`
  remains `0.3.0`.

Local no-executable verification (`zig build-lib -dynamic` + Python `ctypes`, no
`.exe` created):

```bash
python language/zig/tests/run_spec04_local_noexe.py
python language/zig/tests/run_spec04_artifact_consumer.py --no-exe
python language/zig/api-snapshot.py --check
python language/zig/api-snapshot.py --candidate --check
```

The same suites are wired into the existing `portable_shared_test.zig` CI test
entry, and the packaged-artifact consumer defaults to a native executable on
GitHub CI runners.

## PII and event redaction

`PiiRedactor` provides text redaction helpers. `PiiRedactedSink` wraps an event sink and redacts copies of emitted event data without mutating original events or execution arguments. Regex rules are not a complete DLP system; content-block structured fields remain application-owned in this implementation.

## Scope

`0.8.0` implements all eleven vector groups: toolcall, JSON Schema, plugin,
memory, event, stream, checkpoint, policy, context, middleware, and the agent
loop. `zig/v0.1.0` remains the wire subset.

## Human-in-the-Loop Approval

Set `AgentOptions.interrupt_on` to the tool names that require a decision and
supply `on_interrupt_decision` (`Agent.InterruptHandler`) or `on_interrupt`
(`agent.InterruptApproval`). The interrupt check runs after tool scope, initial
policy, and before `tool.call`. A decision of `agent.INTERRUPT_APPROVE`
continues, `agent.INTERRUPT_EDIT` replaces `call.arguments` and reauthorizes
them, `agent.INTERRUPT_REJECT` fails with `AgentApprovalDenied`, and
`agent.INTERRUPT_RESPOND` skips the tool and uses `response` as the tool result.
An interrupt without a handler fails with `AgentInterruptUnhandled`; an unknown
action or an edit without arguments fails with `AgentInterruptDecisionInvalid`.
Interrupts emit `tool.interrupt` after a handler is configured.

```zig
var context = DecisionContext{ .decision = .{ .action = agent.INTERRUPT_APPROVE } };
var instance = agent.Agent.init(.{
    .model = model,
    .tools = &registry,
    .interrupt_on = &.{"write_note"},
    .on_interrupt_decision = .{ .ctx = &context, .decideFn = decide },
});
```

See [`language/go/examples/hitl/`](language/go/examples/hitl/) for an approve and edit-denial run.

## Representative Flows

- [Representative chain](language/go/examples/representative-chain/): deterministic MCP
  record, final-argument authorization, child delegation, OTel/Harmovela events,
  and an edited denial with zero effects.
- [Advanced delegation](language/go/examples/advanced-delegation/): application-level
  parent/child scope plus six governance negative checks.

## Harmovela Event Sink

```zig
const harmovela = @import("harmovela.zig");

var sink = harmovela.Sink.init(allocator, "http://127.0.0.1:8790/aep/api");
sink.transport = injected_transport;
try sink.emit(.{
    .type = "tool.call",
    .session_id = "s1",
    .run_id = "run-1",
    .data = .{ .object = payload },
});
```

`Sink.emit` posts to `{baseUrl}/events` with `content-type: application/json`
and the documented `spec_version`, `id`, `type`, `source`, `created_at`, and
merged `payload` envelope. Inject a `Transport` and `Clock` to avoid network
access in tests. A 2xx status is success; any other status returns
`SinkError.HarmovelaHttp` and stores a bounded message in `last_error` with the
status and response body.

The sink adds no authentication, retries, buffering, ordering, or
exactly-once-delivery guarantee. Apply caller-side filtering because event data
may contain sensitive content, and use HTTPS for remote endpoints. The default
transport uses a bounded `std.http` request (30-second whole-request timeout,
no automatic redirects, 16 MiB response budget; `timeout_ms` is configurable).

## OpenTelemetry Sink

```zig
const otel = @import("otel.zig");

var sink = otel.Sink.init(allocator, "http://127.0.0.1:4318/v1/traces");
sink.allowed_data_keys = &.{"name"};
sink.transport = injected_transport;
try sink.emit(.{ .type = "tool.call", .session_id = "s1" });
```

`Sink.emit` posts an OTLP/HTTP span with deterministic 32-character trace and
16-character span IDs over a caller-supplied `Transport`. Event data is excluded
unless a key is listed in `allowed_data_keys`. A 2xx status is success; any
other status returns `OtelError.OtelHttp` and stores a bounded message in
`last_error`. An empty endpoint returns `OtelError.OtelEndpointRequired`
(`OTEL_URL`). The sink does not import or depend on an OpenTelemetry SDK. The
default `std.http` transport is bounded with the same 30-second whole-request
timeout, redirect refusal, 16 MiB response budget, and configurable
`timeout_ms`; timeout and oversize failures map to `OTEL_HTTP`.

## Retriever

```zig
const retriever = @import("retriever.zig");

const documents = try retriever.retrieveDocuments(
    allocator,
    .{ .ctx = context, .retrieveFn = retrieveFn },
    "query",
    5,
);
```

`Document` carries an id, content, metadata, and score. The retriever seam takes
a query and limit; a negative limit returns
`RetrieverError.RetrieverInvalid` (`RETRIEVER_INVALID`).

## Subagent Delegation

```zig
const delegation = @import("delegation.zig");

const task = try delegation.subagentRun(
    allocator,
    .{ .ctx = context, .runFn = runFn },
    .{ .parent_session_id = "parent", .agent_id = "child", .prompt = "look up" },
    null,
);
```

`subagentRun` is synchronous. It returns a terminal `SubagentTask` with
`completed` or `failed` status, and a failed task preserves the runner error
code. Empty parent session or agent IDs return
`SubagentError.SubagentInvalid` (`SUBAGENT_INVALID`). This seam does not provide
an asynchronous manager, queues, cancellation, or durable workers. No legacy
ungoverned `SubagentManager` public symbol is exposed; the synchronous
`delegation.subagentRun` helper seam remains as documented, and governed
delegation is available through `src/contract04/delegation.zig`.

## Build and test

```bash
mkdir -p build
zig build-exe src/conformance.zig -O ReleaseSafe -femit-bin=build/conformance
./build/conformance
zig test src/toolcall.zig
zig test src/jsonschema.zig
zig test src/plugin.zig
zig test src/pii_test.zig
zig test src/openaicompat_test.zig
zig test src/harmovela_test.zig
zig test src/otel_test.zig
zig test src/retriever_test.zig
zig test src/delegation_test.zig
zig test src/candidate_test.zig
zig test src/portable_shared_test.zig
python api-snapshot.py --check
python api-snapshot.py --candidate --check
python tests/run_spec04_artifact_consumer.py
```

The process plugin host binds the C Core library:

```bash
cmake -S ../c -B ../c/build
cmake --build ../c/build
zig test src/plugin_process.zig -I ../c/include -L ../c/build -lpraxo_core -lc
```

On Windows, append `-lws2_32`.

On Windows, copy or emit the binary with an `.exe` suffix before running it.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Zig.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [drone-fleet-plan](https://github.com/axisvela/praxo-core/tree/main/language/zig/Tutorial/drone-fleet-plan) | A bounded first slice of TL-01, not an airspace or flight-control system. It reads fixed drone waypoint state, drafts a review-only waypoint plan and flags a conflict zone for a... |
| [gateway-health](https://github.com/axisvela/praxo-core/tree/main/language/zig/Tutorial/gateway-health) | A scoped edge tutorial over the native MIT Zig Core. It reads one fixed `gateway-100` health snapshot through an application-owned `GatewayAdapter` function table and drafts an... |

Index: [language/zig/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/zig/Tutorial).

### Reference Applications

| Application | Scope |
| --- | --- |
| [gateway-health-review](https://github.com/axisvela/praxo-core/tree/main/language/zig/application/gateway-health-review) | Zig gateway health review; source/object compile only, no executable, review-only with fixed fixtures and zero effectful actions. |

Reference-app acceptance and limits are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Layout

- `src/json.zig` JSON helpers.
- `src/models.zig` model, tool, event, and result types.
- `src/toolcall.zig` tool-call parsing and markup stripping.
- `src/jsonschema.zig` documented JSON Schema subset.
- `src/plugin.zig` Manifest v1 validation.
- `src/runtime.zig` memory, events, checkpoint, policy, and context.
- `src/middleware.zig` PII, structured output, call limits, tool selection,
  and fallback.
- `src/agent.zig` agent loop and registry.
- `src/otel.zig` OTLP/HTTP OpenTelemetry sink over an injected transport.
- `src/retriever.zig` document retriever seam.
- `src/delegation.zig` synchronous subagent delegation seam.
- `src/openaicompat.zig` OpenAI-compatible adapter with SSE streaming.
- `src/conformance.zig` vector runner.
- `api-snapshot.py` and `api/` public API snapshot.

## OpenAI-Compatible Adapter

`openaicompat.Adapter` posts to `{baseURL}/chat/completions`, maps assistant
content, tool calls, usage, and finish reason, and parses tool arguments into
JSON objects. It uses a bounded `std.http` default transport (30-second
whole-request timeout, no automatic redirects, 16 MiB normal / 64 MiB stream
budgets; `timeout_ms` is configurable) and accepts an injected `Transport` for
deterministic tests. Missing base URLs and non-2xx, timeout, or oversize failures
return `ProviderError.ProviderHttp`; invalid tool arguments return
`ProviderError.ProviderJson`. `providerCode` maps errors to `PROVIDER_HTTP`,
`PROVIDER_JSON`, and `MODEL_STREAM`. `generateStream` sets `stream: true`,
parses SSE, reassembles content, fragmented tool calls, and usage, and invokes
`agent.DeltaHandler`. Set `AgentOptions.onDelta` to use it through the agent.

```zig
var adapter = openaicompat.Adapter.init(allocator, "https://api.openai.com/v1", "gpt-4o-mini");
adapter.api_key = api_key;
const model = adapter.asModel();
const result = try agent.runAgent(allocator, .{ .model = model }, .{ .id = "s1" }, "Hi");
```

## Anthropic and Gemini Adapters

`anthropic.Adapter` and `gemini.Adapter` provide native Messages and
generateContent mappings over the same bounded `std.http` default transport and
injectable `Transport` seam. They map tool calls, tools schemas, usage, finish
reasons, and provider errors. `generateStream` reassembles Anthropic and Gemini
SSE. Their `timeout_ms` fields configure the default transport timeout.

```zig
var claude = anthropic.Adapter.init(allocator, "https://api.anthropic.com", "claude-sonnet-4-5");
claude.api_key = anthropic_key;
var gemini_model = gemini.Adapter.init(allocator, "https://generativelanguage.googleapis.com", "gemini-2.5-pro");
gemini_model.api_key = gemini_key;
```

## Release

Tag shape: `zig/v0.8.0` for core; `zig/v0.1.0` remains the wire tag.


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/zig/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/zig/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/zig/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/zig/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/zig/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/zig/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/zig/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: Source
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-zig) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

