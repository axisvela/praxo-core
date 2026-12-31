# PRAXO-CORE V Framework Implementation

V is a native Core implementation with source tag `v/v0.23.0`, bound to
`SPEC_VERSION` `0.5.0` with public governance, portable configuration/MCP and
governed delegation entry points. It passes all eleven shared vector groups with `V 0.5.2`
and includes the native agent loop, context compaction, memory store, path
policy, checkpoint allowlist, and tool-call parsing. Tool selection, PII
redaction, structured output, and call limits are opt-in in the agent. The
released `candidate` module adds the governed execution contract 0.3.0 path:
required Policy and tool-scope controls, model/tool middleware, batch outcome
observation, cancellation ordering, effect certainty and bounded metric labels.
See [CANDIDATE.md](CANDIDATE.md). Vector coverage does not establish production
readiness.

The Core does not call Go or another language runtime. It includes streaming
OpenAI-compatible and non-streaming
OpenAI-compatible, Anthropic, and Gemini model adapters, an OpenTelemetry event
sink, a retriever seam, and governed delegation entry points; plugin hosts remain
outside the declared Core scope.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for V, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Install

Install the published package:

```bash
v install axisvela.praxocore
```

The installed module is imported as `import praxo`. To work from the source
checkout instead, use `language/v`; the compiler resolves `import praxo` from
that tree.

## Build And Test

From the repository root with V and a C compiler on `PATH`:

```bash
python language/v/api-snapshot.py --check
v -cc tcc -gc none -o build/praxo-v-conformance language/v/conformance/run.v
./build/praxo-v-conformance
v -cc tcc -gc none -o build/praxo-v-tests language/v/tests/run.v
./build/praxo-v-tests
```

On Windows use `build\praxo-v-conformance.exe` and
`build\praxo-v-tests.exe`. The `-path` flag is not needed: the compiler
resolves `import praxo` from the language tree.

The complete local environment procedure, including manual V installation,
is in [SETUP.md](SETUP.md).

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for V.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [production-scheduling](https://github.com/axisvela/praxo-core/tree/main/language/v/Tutorial/production-scheduling) | A bounded first slice of [IN-02](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an APS/MES integration. It reads a fixed job queue, computes a dete... |
| [release-preflight](https://github.com/axisvela/praxo-core/tree/main/language/v/Tutorial/release-preflight) | A local release-planning tutorial in native V. It reads `app.json` from a bounded temporary directory, validates required fields, semantic-version shape and the entry allowlist,... |

Index: [language/v/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/v/Tutorial).

### Reference Applications

| Application | Scope |
| --- | --- |
| [release-preflight](https://github.com/axisvela/praxo-core/tree/main/language/v/application/release-preflight) | V release preflight; review-only with fixed fixtures and zero effectful actions. |

Reference-app acceptance and limits are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## API

```v
import praxo

call := praxo.parse_tool_call('<tool_call name="echo">{"text":"hi"}</tool_call>') or {
	panic(err)
}
assert call.name == 'echo'

schema := praxo.parse_json('{"type":"string","pattern":"^a+$"}') or { panic(err) }
assert praxo.validate_schema(schema, praxo.parse_json('"aaa"') or { panic(err) }).len == 0
```

Public declarations are inventoried in [`api/0.4.0.txt`](api/0.4.0.txt).

## Representative Flows

- [Representative chain](language/go/examples/representative-chain/): deterministic MCP
  record, final-argument authorization, child delegation, OTel/Harmovela events,
  and an edited denial with zero effects.
- [Advanced delegation](language/go/examples/advanced-delegation/): application-level
  parent/child scope plus six governance negative checks.

## OpenAI-Compatible Adapter

`openai_compatible` and `openai_compatible_with_options` build an adapter over
the native model seam. It posts to `{base_url}/chat/completions` and maps
assistant content, tool calls, and token usage. Supply `transport` to run
without network access; it receives `(base_url, api_key, path, payload)` and
returns decoded JSON. `generate_stream` adds `stream: true`, parses SSE, and
reassembles content, fragmented tool calls, and usage. Inject
`stream_transport` returning raw SSE text, or set `streaming` and `on_delta`
on the agent options.

```v
adapter := praxo.openai_compatible_with_options('https://api.example.com/v1',
	'model-id', praxo.OpenAIOptions{api_key: 'token'})
result := adapter.generate(praxo.Request{
	messages: [praxo.message(praxo.role_user, 'hi')]
}) or { panic(err) }
model := praxo.openai_compatible_model(adapter)
```

Provider HTTP failures return code `PROVIDER_HTTP`; invalid tool-argument JSON
returns `PROVIDER_JSON`; truncated or malformed streams return `MODEL_STREAM`.
Default HTTP transports reject redirects, enforce response size budgets, honor
configured timeouts, and do not automatically retry requests.

## Anthropic and Gemini Adapters

`anthropic_compatible` posts to `{base_url}/v1/messages` with `x-api-key` and
`anthropic-version`. `gemini_compatible` posts to
`{base_url}/v1beta/models/{model}:generateContent` with `x-goog-api-key`. Both
map system messages, tools, tool calls, tool results, and token usage over the
injected `ProviderTransport`; it receives `(base_url, path, payload, headers)`
and returns decoded JSON. `generate_stream` reassembles Anthropic and Gemini SSE through an
injected `stream_transport`.

```v
claude := praxo.anthropic_compatible_with_options('https://api.anthropic.com',
	'claude-sonnet-4-5', praxo.AnthropicOptions{api_key: 'token'})
gemini := praxo.gemini_compatible_with_options(
	'https://generativelanguage.googleapis.com', 'gemini-2.5-pro',
	praxo.GeminiOptions{api_key: 'token'})
```

Supply a model callback to receive each request and return a response or an
error. The callback can inspect the conversation and tool results on each step;
callback-backed models also work with `fallback_model`.

Set `options.tool_selection = praxo.tool_selection(['echo'])` to advertise and
allow only the named tools. An empty selection denies all tools. Without a
selection, all configured tools remain available. A request for an unselected
tool fails with `AGENT_TOOL_NOT_SELECTED` before the tool is invoked.

Set `options.pii_redaction = true` to redact the existing email, SSN,
credit-card, and US-style phone patterns in model-bound message content and text blocks, and in
tool results recursively. This does not redact tool arguments, events, final
output, block image/data fields, or arbitrary PII; it is not a complete privacy
boundary. The original session messages are not modified.

Set `options.structured_output = praxo.structured_output(schema, max_repairs, repairer)`
to validate the final output with the existing schema helper. A successful repair
becomes the output; invalid output fails with `AGENT_STRUCTURED_OUTPUT`.
Set `options.model_call_limit` and `options.tool_call_limit` to positive values
to bound calls per run. Nonpositive values are unlimited. The next invocation
is blocked with `AGENT_MODEL_CALL_LIMIT` or `AGENT_TOOL_CALL_LIMIT`; counters
are independent for each run. All these options are disabled by default.

## Human-in-the-Loop Approval

Set `options.interrupt_on` to the tool names that require a decision and supply
`on_interrupt_decision` (returning `praxo.InterruptDecision`) or
`on_interrupt` (returning `bool`). The interrupt check runs after tool scope,
initial policy, selection, and call limits, and before `tool.call`. A decision
of `approve` continues, `edit` replaces `arguments` and reauthorizes them,
`reject` fails with `AGENT_APPROVAL_DENIED`, and `respond` skips the tool and
uses `response` as the tool result. An interrupt without a handler fails with
`AGENT_INTERRUPT_UNHANDLED`; an unknown action or an edit without arguments
fails with `AGENT_INTERRUPT_DECISION_INVALID`. Interrupts emit
`tool.interrupt` after a handler is configured.

Edits are reauthorized through `policy_action`, which receives the full
`Action` including `tool_name` and `arguments`. The legacy `policy` hook still
receives only the action kind. See
[`language/go/examples/hitl/`](language/go/examples/hitl/) for an approve and edit-denial run.

```v
fn generate(req praxo.Request) !praxo.Response {
    return praxo.response(praxo.message_assistant('Hello', []praxo.ToolCall{}), praxo.usage(0, 0))
}

options := praxo.agent_options(praxo.callback_model(generate))
result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'Hi') or { panic(err) }
```

## Harmovela Event Sink

`harmovela_sink` returns a `&Sink` that posts each event to
`POST {base_url}/events` with the documented envelope. `new_harmovela_sink`
exposes the native sink with an error-returning `emit` for direct use. Supply
`transport` to run without network access; it receives `(base_url, path, body,
headers)` and returns a `HarmovelaResponse`. Supply `clock` to return Unix
nanoseconds for deterministic ids and timestamps.

```v
sink := praxo.harmovela_sink('http://127.0.0.1:8790/aep/api',
	praxo.HarmovelaOptions{source: 'praxo-core', spec_version: '0.2'})
mut options := praxo.agent_options(model)
options.events = sink
result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hi') or {
	panic(err)
}
```

A 2xx status is success. Other statuses return `HARMOVELA_HTTP`; a missing base
URL returns `HARMOVELA_URL`. When wrapped as a `&Sink`, the last transport error
is stored in `last_error`. The sink adds no authentication, retries, buffering,
ordering, or exactly-once delivery. Use HTTPS and caller-side filtering for
sensitive event data.

## OpenTelemetry Event Sink

`otel_sink` returns a `&Sink` that posts each event as OTLP/HTTP JSON spans.
`new_otel_sink` exposes the native sink with an error-returning `emit` for direct
use. The endpoint is required; a missing endpoint returns `OTEL_URL`. Supply
`transport` to run without network access; it receives `(endpoint, body,
headers)` and returns an `OtelResponse`. Supply `clock` to return Unix
nanoseconds for deterministic ids and timestamps.

Event data is excluded by default. Only keys listed in `allowed_data_keys` are
copied to span attributes. Trace and span ids are deterministic 32- and 16-
character hexadecimal strings derived from the event and clock value.

```v
sink := praxo.otel_sink('https://otel.example.com/v1/traces',
	praxo.OtelOptions{allowed_data_keys: ['tool_name']})
mut options := praxo.agent_options(model)
options.events = sink
result := praxo.run_agent(options, praxo.session('s1', []praxo.Message{}), 'hi') or {
	panic(err)
}
```

A 2xx status is success. Other statuses return `OTEL_HTTP` with a response body
bounded to 512 characters. The sink adds no OpenTelemetry SDK, sampler,
collector, authentication, retries, buffering, or delivery guarantee.

## Retriever Seam

`Document`, `Retriever`, and `FuncRetriever` define a query-and-limit retrieval
seam. `retrieve_documents` validates the limit and invokes the supplied
function. A negative limit returns `RETRIEVER_INVALID`. The seam does not define
an embedding model, vector store, ranking service, or search quality.

```v
retriever := praxo.func_retriever(fn (query string, limit int) ![]praxo.Document {
	return [praxo.document('doc-1', query)]
})
documents := praxo.retrieve_documents(retriever.retrieve, 'hello', 3) or {
	panic(err)
}
```

## Governed Delegation

`contract04_new_delegation_config` creates a root-owned governed delegation
manager with explicit depth, shared `childRuns`, `modelCalls`, and `toolCalls`
budgets, frozen tool scope, inherited policy, cancellation, and bounded
workers. `launch_agent` admits and runs a child Agent; `wait`/`wait_timeout`
return its terminal task result; `cancel` propagates cancellation. Callers can
also reserve, dispatch, or release `modelCalls`/`toolCalls` directly. The legacy
ungoverned `SubagentManager`, `subagent_manager`, and `subagent_run` symbols
were removed on 2026-12-30 under the named compatibility exception; shared
`SubagentRequest`, `SubagentResult`, and `SubagentTask` types and helper
constructors remain. No remote worker or durable scheduling is provided.

```v
import x.json2

root := praxo.parse_json('{"tools":["lookup"],"delegable":["lookup"],"ceiling":["lookup"],"limits":{"childRuns":1,"modelCalls":2,"toolCalls":1},"maxDepth":1}') or {
	panic(err)
}
mut manager := praxo.contract04_new_delegation_config(root, [lookup_tool],
	[]praxo.Contract04Policy{}, 1, 4) or { panic(err) }
task := manager.launch_agent(manager.root(), ['lookup'], model,
	praxo.session('child', []praxo.Message{}), 'look up', none, json2.null, none, []) or {
	panic(err)
}
result := task.wait()
```

## Current Limits

- Verified with `V 0.5.2` and the bundled `tcc` on Windows. Other V releases,
  and `gcc` are not verified; Linux CI runs the same suite.
- JSON is decoded with `x.json2`. Invalid JSON and trailing data are rejected;
  duplicate object keys are not a declared vector and should not be treated as
  a security boundary.
- Tool calls cover canonical JSON, XML-style, dotted tags, and dotted plain
  lines. Generated call IDs are not provided. Markup stripping is not an
  authorization control or sanitizer.
- Run IDs combine nanosecond time with a random suffix. They are not a
  guaranteed global identifier.
- Schema patterns use the V `regex` module. Unsupported patterns are reported
  as schema errors rather than silently accepted.
- Path checks are lexical and confined by separator boundaries. They do not
  resolve symlinks or replace operating-system sandboxing.
- Streaming wire encodings and plugin hosts are not part of this Core.

The source is MIT; see [LICENSE](LICENSE). V and its bundled toolchain are
separate projects, not vendored code.

## Distribution

The VPM package is `axisvela.praxocore`, published from the split mirror
`axisvela/praxo-core-v`. The mirror publishes source tags matching the current
release. Imports still use `import praxo`. See [PUBLISHING.md](PUBLISHING.md).

See [language policy](../../docs/contributing/language-policy.md),
[parity inventory](../../spec/parity/v.md), and
[implementation support](../../docs/languages/support.md).


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/v/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/v/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/v/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/v/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/v/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/v/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/v/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [VPM](https://vpm.vlang.io/packages/axisvela.praxocore)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-v) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

