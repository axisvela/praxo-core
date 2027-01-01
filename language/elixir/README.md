# PRAXO-CORE Elixir Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native Elixir Core with source tag `elixir/v0.27.1`. It passes all eleven shared
vector groups with `Elixir 1.20.4` on `Erlang/OTP 29` and includes the native
agent loop, context compaction, memory store, path policy, checkpoint allowlist,
tool-call parsing, and opt-in tool selection, PII redaction, structured output
validation, call limits, and human-in-the-loop interrupt decisions. Vector
coverage does not establish full Core parity or production readiness.

Use it when an existing Elixir/OTP application needs a governed model/tool loop
without adding a sidecar in another language. It is not an HTTP user agent,
crawler, hosted agent service, or model provider.

The Core uses the OTP 27+ `:json` module and does not call Go or another
language runtime. Erlang shares the BEAM runtime and does not add a second
agent loop. OpenAI-compatible, Anthropic, Gemini, Harmovela, and MCP adapters
are included; plugin hosts remain outside the declared Core scope.
`Praxo.OpenAICompatible.streaming_model/1` and `Praxo.Anthropic.streaming_model/1` add provider streaming:
`generate_stream` sets `stream: true`, parses SSE through
`Praxo.SSE.parse_response/2`, reassembles content, fragmented tool calls, usage,
and `finish_reason`, and invokes the delta callback. Inject `stream_transport`
to return raw SSE text. Set `on_delta` in `AgentOptions` to use it. Default
`:httpc` provider responses are limited to 16 MiB, streams and HTTP MCP
responses to 64 MiB, and Harmovela/OTel responses to 16 MiB.

Source version: `0.27.1`, published on Hex as `praxo_core` `0.27.1`;
the installation pins below select that published release.
`SPEC_VERSION`: `0.5.0`. Tag shape: `elixir/v0.27.1`.
Hex package: `praxo_core`; HexDocs:
<https://praxo-core.hexdocs.pm/>.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Elixir, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Install

```elixir
{:praxo_core, "~> 0.27.1"}
```

## Get started

Install the published package:

```bash
{:praxo_core, "~> 0.27.1"}
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [Elixir documentation](https://axisvela.github.io/praxo-core/languages/elixir/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Examples

Runnable examples live under [`language/elixir/examples`](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/service) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples/event-sink) |

## API

```elixir
{:ok, call} = Praxo.ToolCallParser.parse_tool_call(
  ~s(<tool_call name="echo">{"text":"hi"}</tool_call>)
)

assert call.name == "echo"

schema = Praxo.Json.parse!(~s({"type":"string","pattern":"^a+$"}))
assert Praxo.JsonSchema.validate(schema, "aaa") == []
```

Public declarations are inventoried in [`api/0.27.1.txt`](api/0.27.1.txt).

### Execution contract 0.4.0

Use the public `Praxo.Contract04.Agent.new/2` and `run/3` entry for governed
execution. It uses the native released execution engine, with independent
explicit policy and scope requirements. `allowed_tools: []` means no tools;
`allow_no_policy: true` is a separate trusted-host opt-out. `all_registered/1`
freezes both tool names and bindings. Preparation and explicit HITL edits are
reauthorized before invocation. Elixir immutable values preserve the original
approval snapshot even when a callback constructs a modified local copy.
Final history calls and tool result IDs describe the operation actually run.

```elixir
options = Praxo.Contract04.Agent.new(Praxo.Agent.static_model("hello"),
  allowed_tools: [], allow_no_policy: true)
{:ok, result, _} =
  Praxo.Contract04.Agent.run(options, Praxo.Models.session("s1"), "go")
```

`Praxo.Contract04.Config.load/3` accepts bounded strict UTF-8 JSON for exactly
`0.4.0` and trusted host callbacks (`model`, `tool`, `policy`,
`supports_capability`, `supports_extension`, `extension`, `mcp_server`).
It returns `{:ok, assembly, report}` or `{:error, diagnostics}`. MCP resolvers
return `%{id: id, binding: binding, capabilities: names, open: open_fun}` or
`nil`. Resolver and capability callbacks are preflight-only; the host must not
open transports inside them. Only absent optional bindings may be skipped.
`open_fun` returns `%{owned: boolean, close: close_fun}`. All declarations are
preflighted before opening; owned leases roll back in reverse order and each
cleanup is bounded to two seconds. Borrowed leases are never closed.
`Praxo.Contract04.Assembly.run/3` pins the immutable revision and returns
`{revision, run_result}`. `release/1` is idempotent; pinned runs finish before
owned cleanup, and new runs on released handles reject.

`Praxo.Contract04.Delegation.start/2` accepts a trusted root map with explicit
`"maxDepth"`, exact `"limits"` (`"childRuns"`, `"modelCalls"`, `"toolCalls"`),
`"tools"`, `"delegable"` and `"ceiling"` lists, plus optional atom-key
`:policies` containing host policy functions. Obtain the private root handle
with `root/1`; pass handles only through trusted host code, never deserialize
them from JSON. `run_child/6` admits before queuing a real governed Agent run.
Child request maps carry tools and optional denial restrictions, not parent
handles, replacement policy, depth or budgets. Options and their frozen tool
bindings are host-assembled, not untrusted request input. The GenServer owns
one atomic shared ledger, reservations and bounded admission queue; `workers`
defaults to two and cumulative `childRuns` bounds admitted work. `launch/3`,
`reserve/6`, `dispatch/2`, `release/2`, `cancel/2`, `status/2` and `await/3`
expose the native admission/execution lifecycle. Cancelled queued work never
enters its runner. Started or failed operations and cancelled admissions do
not refund consumed budget. In-flight cancellation does not claim remote rollback.

Migration: change only new configuration documents to `"contractVersion":
"0.4.0"` and select `Contract04.Config`; the experimental legacy loader stays
bound to `0.3.0` and rejects `0.4.0`. `Praxo.Candidate.target_spec_version/0`
continues to identify that historical `0.3.0` surface, while
`Praxo.spec_version/0` reports `0.4.0`. The legacy ungoverned
`Praxo.SubagentManager` was removed on 2026-12-30 under the named compatibility
exception; use `Praxo.Contract04.Delegation` for governed delegation. Shared
`Praxo.SubagentRequest`, `Praxo.SubagentResult`, and `Praxo.SubagentTask`
structs remain public.

Verification (existing Elixir/OTP runtime only; no new `.exe`):

```bash
python language/elixir/run-tests.py
python language/elixir/tests/run_spec04_artifact_consumer.py
python language/elixir/api-snapshot.py --check
```

The native and isolated Hex-artifact suites execute 11 common governance
vectors (one Go-only seam explicitly skipped), 40 configuration manifests,
8 MCP scenarios, 17 delegation traces, 8 real-Agent cases, one 24-request
concurrent admission test and six lifecycle cases. MCP uses real Python stdio
and loopback HTTP fake servers, including owned close, DELETE session cleanup
and activation rollback. The artifact test supplies fixture inputs separately,
compiles only installed package sources into `.beam`, checks module origins,
and requires missing `Config.beam` to fail. Verified locally on Windows with
Elixir 1.20.4 / OTP 29; other operating systems/runtime versions are unverified.

An agent model can be a function accepting a `Praxo.Request` and returning
`{:ok, %Praxo.Response{}}` or `{:error, code}`, where `code` is a string:

```elixir
model = fn request ->
  {:ok, Praxo.Models.response(Praxo.Models.message_assistant("received #{length(request.messages)} messages"))}
end

options = Praxo.Agent.new_agent_options(model)
{:ok, result, options} = Praxo.Agent.run_agent(options, Praxo.Models.session("s1"), "hello")
```

The callback receives the current messages and tool specifications on each
step. It can also be either child of `Praxo.Agent.fallback_model/2`.
Manage any provider state externally; the callback itself is retained unchanged
in returned options. Return errors explicitly to trigger failure or fallback;
exceptions and malformed returns are not converted into model errors.

Set `tool_selection` to opt into filtering advertised tools and rejecting calls
to unselected names before invocation:

```elixir
options = %{options | tool_selection: Praxo.Middleware.tool_selection(["echo"])}
```

The default `nil` advertises and permits all registered tools as before. An
empty selection advertises none and rejects every tool call with
`AGENT_TOOL_NOT_SELECTED`. A selected but unregistered name still fails with
`TOOL_NOT_FOUND`. This is an agent-loop restriction, not a sandbox for direct
calls to `Praxo.Agent.call/2`.

Cancellation, stream callbacks, and bounded parallel tools are also opt-in:

- `cancellation` is a zero-arity function (or boolean) checked before model
  work and before and after each tool. Cancellation fails with
  `AGENT_CANCELLED` after after-run cleanup.
- `on_stream` receives `Praxo.StreamPart` values for `values` and `messages`.
  A callback error fails the run with `STREAM_ERROR`.
- `max_parallel_tools` runs tool invocations with `Task.async` and preserves
  result order. Tool functions run in task processes and must manage their own
  shared state.
- `Praxo.SSE.parse/1` rejects truncated or malformed half-packet streams with
  `MODEL_STREAM`.

The following options are independently opt-in and leave default behavior unchanged:

```elixir
options = %{options |
  pii: true,
  structured_output: Praxo.Middleware.structured_output(
    %{"type" => "object", "required" => ["name"]}, 0
  ),
  call_limit: Praxo.Middleware.call_limit(4, 8)
}
```

`pii: true` applies the existing email, SSN, credit-card, and US-style phone rules to message
content and text content blocks sent to the model, and recursively to string
values in tool results before encoding. It does not redact tool-call arguments,
map keys, non-text blocks, events, final output, or the original session. It is
not a comprehensive privacy filter. Tool invocations receive original arguments.

`structured_output` validates the final response using the existing JSON
extraction and schema helper, without provider schema binding. A repairer passed
as the third argument receives the invalid output and returns replacement text;
at most `max_repairs` attempts are made. Exhausted validation or an empty or
non-string repair result fails with `AGENT_STRUCTURED_OUTPUT`, without a completion event. If
the repairer raises, `apply_structured/2` returns `{:error, exception}` and
`run_agent/3` returns `{:error, exception, options}` with the original exception;
the latter emits `run.failed` using `AGENT_STRUCTURED_OUTPUT` when a sink is
configured. Repairer throws and exits are not caught. This boundary does not
apply to model or tool callbacks. The schema helper supports only its implemented
subset of JSON Schema.

`call_limit` bounds model and tool calls independently per run; nonpositive
limits are unlimited. Calls are checked before invocation and fail with
`AGENT_MODEL_CALL_LIMIT` or `AGENT_TOOL_CALL_LIMIT`. A fallback model's internal
primary and fallback attempts together count as one loop-level model call.
Tool selection and existence are checked before consuming the tool budget.
Counters reset on every run, including when returned options are reused. These
limits do not restrict direct calls or external work performed by callbacks.

## Harmovela Event Sink

`Praxo.HarmovelaSink` posts lifecycle events to `{base_url}/events` as JSON
envelopes with `spec_version`, `id`, `type`, `source`, `created_at`, and a
payload that merges the event data with `session_id` and `run_id` when present.

```elixir
sink =
  Praxo.HarmovelaSink.new(
    base_url: "http://127.0.0.1:8790/aep/api"
  )

options = %{Praxo.Agent.new_agent_options(model) | events: sink}
```

Pass `transport` as a one-argument function that receives the request map and
returns `{:ok, status, body}` or `{:error, reason}` to run without network
access. Limits: the sink adds no authentication, retries, buffering,
acknowledgements, ordering, or exactly-once delivery. Filter sensitive event
data at the caller, and use HTTPS for remote endpoints.

## MCP Client

`Praxo.Mcp` spawns a child process over newline-delimited JSON-RPC 2.0 using an
OTP port. It performs the `initialize` / `notifications/initialized` handshake,
follows `tools/list` cursors, rejects repeated cursors and duplicate names,
preserves `inputSchema`, and maps `tools/call` structured or text content.

```elixir
{:ok, client} =
  Praxo.Mcp.connect(
    command: "my-mcp-server",
    timeout: 30_000
  )

{:ok, options} = Praxo.Mcp.register_tools(client, options)
:ok = Praxo.Mcp.close(client)
```

`register_tools/3` adds ordinary `Praxo.Tool` values to `AgentOptions`, so the
agent still authorizes every `tool.invoke` action and applies policy,
allowlists, and middleware. Errors use `Praxo.Error` codes `MCP_PROTOCOL`,
`MCP_TRANSPORT`, `MCP_HANDSHAKE`, `MCP_PAGINATION`, `MCP_DUPLICATE_TOOL`,
`MCP_TOOL_ERROR`, `MCP_RPC`, `MCP_TIMEOUT`, `MCP_CLOSED`, and `MCP_CANCELLED`.
Limits: stdio transport only, no remote transport or authentication; MCP output
is untrusted content. Timeouts and caller cancellation send
`notifications/cancelled`, and `close/1` terminates the child process.

## Process plugin host

`Praxo.PluginProcess` speaks the framework JSON-Lines process plugin protocol
with token authentication, health handshake, invocation timeout, cooperative
cancel, and typed call errors.

## Build And Test

From `language/elixir`:

```bash
elixirc -o build/ebin lib/praxo/*.ex lib/praxo/adapters/*.ex
elixir -pa build/ebin tests/run_tests.exs
cd ../..
python language/elixir/api-snapshot.py --check
elixir -pa language/elixir/build/ebin language/elixir/conformance/run.exs
```

The conformance runner reads `spec/` from the repository root. On PowerShell,
expand the source files explicitly:

```powershell
elixirc -o build/ebin (Get-ChildItem lib/praxo/*.ex).FullName
```

The complete local environment procedure, including manual Erlang and Elixir
installation, is in [SETUP.md](SETUP.md).

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Elixir.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [aiops-rca](https://github.com/axisvela/praxo-core/tree/main/language/elixir/Tutorial/aiops-rca) | Fixed trace/metric/log signals yield suspect `checkout-api` and a review-only rollback. No live telemetry or remediation. |
| [community-governance](https://github.com/axisvela/praxo-core/tree/main/language/elixir/Tutorial/community-governance) | Fixed issues produce four classified items and a review-only reviewer request. No GitHub API, closure or impersonation. |
| [knowledge-maintenance](https://github.com/axisvela/praxo-core/tree/main/language/elixir/Tutorial/knowledge-maintenance) | A bounded first slice of [OP-03](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not an autonomous Wiki service. It diffs two fixed knowledge versions,... |
| [soc-correlation](https://github.com/axisvela/praxo-core/tree/main/language/elixir/Tutorial/soc-correlation) | Fixed EDR/firewall events produce a critical count; one critical event selects an isolation review, clean input selects monitoring. No host blocking. |

Index: [language/elixir/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/elixir/Tutorial).

### Reference Applications

No accepted end-to-end reference application is recorded for this language yet. Candidate goals are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Current Limits

- Verified with `Elixir 1.20.4` and `Erlang/OTP 29` on Windows and in Linux CI.
  Other OTP releases, other Elixir releases, and macOS are not yet verified.
- JSON requires OTP 27 or newer and uses the `:json` module. Invalid JSON and
  trailing data are rejected; JSON `null` is represented by the `:null` atom.
- Tool calls cover canonical JSON, XML-style, dotted tags, and dotted plain
  lines. Generated call IDs are not provided. Markup stripping is not an
  authorization control or sanitizer.
- Schema patterns enforce the `praxo-re2-portable-v1` subset with structural
  backtracking guards. Invalid or unsupported patterns produce a validation
  error rather than being silently accepted.
- Path checks are lexical and confined by separator boundaries. They do not
  resolve symlinks or replace operating-system sandboxing.
- Run IDs combine nanosecond time with a VM-local unique integer. They are not
  a global cross-node identifier.
- Provider adapters, streaming wire encodings, and plugin hosts are not part of
  this Core.
- Provider callbacks are synchronous; streaming and built-in provider
  configuration are not provided.

The source is MIT; see [LICENSE](LICENSE). Erlang, Elixir, and other toolchain
components are separate projects, not vendored code.

See [CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

See [language policy](../../docs/contributing/language-policy.md),
[parity inventory](../../spec/parity/elixir.md), and
[implementation support](../../docs/languages/support.md).

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/elixir/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/elixir/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/elixir/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/elixir/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/elixir/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/elixir/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/elixir/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Hex](https://hex.pm/packages/praxo_core)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-elixir) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

