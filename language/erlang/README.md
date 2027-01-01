# PRAXO-CORE Erlang Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native Erlang Core with source tag `erlang/v0.26.0`. It passes all eleven shared
vector groups on Erlang/OTP 29 and includes the native agent loop, memory store,
checkpoint allowlist, lexical path policy, context compaction, event sinks,
middleware helpers, tool selection, and human-in-the-loop interrupt decisions.
It does not call Go or another Core.

- Implementation type: Core.
- Core version: `0.26.0`; source tag `erlang/v0.26.0` (published on Hex).
- `SPEC_VERSION`: `0.5.0`
- Tag shape: `erlang/v0.26.0`
- Hex package name: `praxo_core_erlang`; OTP application name: `praxo_core`.
- The Hex package is `praxo_core_erlang`; Hex has published `0.26.0`.
- Toolchain: Erlang/OTP 29 or newer. JSON uses the OTP `json` module.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Erlang, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Get started

Install the published package (Hex `0.26.0`):

```bash
{praxo_core, "0.26.0", {pkg, praxo_core_erlang}}
```

Current source version is `0.26.0`; Hex publishes `0.26.0`; both bind execution contract `0.5.0`.

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [Erlang documentation](https://axisvela.github.io/praxo-core/languages/erlang/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Examples

Runnable examples live under [`language/erlang/examples`](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/service) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples/event-sink) |

## Install

```erlang
{deps, [{praxo_core, "0.26.0", {pkg, praxo_core_erlang}}]}.
```

- Local gate: eleven vector groups, native regression tests, API snapshot, and
  parity inventory.

## Build and Test

From the repository root:

```bash
python language/erlang/run-tests.py
python language/erlang/api-snapshot.py --check
```

Set `ERLC` and `ERL` to select the compiler and runtime. The Python runner only
launches `erlc`, `erl`, and the API checks; the implementation and tests are
Erlang. Build output stays under `language/erlang/build/ebin/`.

To build manually from `language/erlang/`:

```bash
erlc -I src -o build/ebin src/*.erl conformance/*.erl tests/*.erl
erl -noshell -pa build/ebin -eval "praxo_conformance:main()." -s init stop
erl -noshell -pa build/ebin -eval "praxo_tests:run()." -s init stop
```

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Erlang.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [aiops-rca](https://github.com/axisvela/praxo-core/tree/main/language/erlang/Tutorial/aiops-rca) | A bounded first slice of [SE-06](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a production incident platform. It correlates fixed trace/metric/lo... |
| [otp-recovery](https://github.com/axisvela/praxo-core/tree/main/language/erlang/Tutorial/otp-recovery) | A bounded OTP supervision tutorial. It starts a real `one_for_one` supervisor and worker, injects one child crash, observes the restarted PID and start count, then lets Core cho... |
| [policy-simulation](https://github.com/axisvela/praxo-core/tree/main/language/erlang/Tutorial/policy-simulation) | A bounded concurrent simulation: twelve Erlang processes compute household subsidies for base and alternate policies, yielding 1200 and 1800. Core drafts a review-only sensitivi... |
| [soc-correlation](https://github.com/axisvela/praxo-core/tree/main/language/erlang/Tutorial/soc-correlation) | Fixed EDR and firewall events are correlated; one critical event selects an isolation-review branch, while clean input selects monitoring review. No host is blocked and no live... |

Index: [language/erlang/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/erlang/Tutorial).

### Reference Applications

No accepted end-to-end reference application is recorded for this language yet. Candidate goals are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Usage

```erlang
Model = praxo_agent:static_model(<<"hello">>),
Options = praxo_agent:new_agent_options(Model),
{ok, Result, _Options} =
    praxo_agent:run_agent(Options, praxo_models:session(<<"demo">>), <<"hello">>),
io:format("~s~n", [maps:get(output, Result)]).
```

## OpenAI-Compatible Adapter

`praxo_openai_compatible` provides an adapter over the native model
seam. It posts to `{base_url}/chat/completions` and maps assistant content, tool
calls, and token usage. Inject `transport` to run without network access; it
receives `(Path, Payload)` and returns `{ok, DecodedJson}`.

```erlang
Adapter = praxo_openai_compatible:new(
    <<"https://api.example.com/v1">>, <<"model-id">>,
    #{api_key => <<"token">>}),
Request = praxo_models:request([praxo_models:message(<<"user">>, <<"hi">>)]),
{ok, Response, _} = praxo_openai_compatible:generate(Adapter, Request),
Model = praxo_openai_compatible:model(Adapter).
```

Provider HTTP failures return `{error, <<"PROVIDER_HTTP">>, Adapter}`; invalid
tool-argument JSON returns `PROVIDER_JSON`.

`streaming_model/1` returns a model map with `generate` and `stream` entries.
`generate_stream/3` sets `stream: true`, parses SSE through
`praxo_sse:parse_response/2`, reassembles content, fragmented tool calls, usage,
and `finish_reason`, and invokes the delta callback. Inject `stream_transport`
returning raw SSE text to run without network access; the bundled `httpc` path
uses streaming mode, delivers SSE lines incrementally within the 64 MiB stream
limit, and reassembles the final response. Set `on_delta` in the agent options
to use the streaming path.

Public declarations are inventoried in [`api/0.26.0.txt`](api/0.26.0.txt).
This is a source declaration check, not a binary ABI promise. Regenerate it with
`python api-snapshot.py`.

### Execution Contract 0.4.0

Public native entries are `praxo_contract04_agent:new/1` and `run/3`,
`praxo_contract04_config:load/2` and `load/3`, revision-pinned
`praxo_contract04_assembly:run/3` and idempotent `release/1`, and
`praxo_contract04_delegation:start/2` with opaque parent handles,
admission-before-queue workers, `run_child/6`, reservations, cancellation and
`await/3`. `praxo_models:spec_version/0` reports `0.4.0`; the historical
`praxo_candidate:target_spec_version/0` stays `0.3.0` while
`praxo_candidate:released_spec_version/0` reports the `0.4.0` binding.

```erlang
Options = praxo_contract04_agent:set_scope(
    praxo_contract04_agent:new(praxo_agent:static_model(<<"hello">>),
        #{allow_no_policy => true}),
    []),
{ok, Result, _} = praxo_contract04_agent:run(
    Options, praxo_models:session(<<"s1">>), <<"go">>).
```

Final prepared tool calls are reauthorized, including explicit HITL edits;
approval callbacks preserve the original snapshot; policy errors fail closed;
recorded final tool calls and tool result IDs match execution. Portable
configuration parses bounded strict UTF-8 JSON for exactly `0.4.0`, rejects
duplicate keys, unknown fields and nested non-finite numbers, freezes declared
tool identities, preflights capabilities, extensions and host-bound MCP
bindings, rejects present optional identity/capability mismatches, records only
absent optional skips, rolls back owned transports in reverse order with bounded
cleanup, never closes borrowed resources, and pins runs until teardown.

Governed delegation requires explicit immutable `maxDepth` and all three
nonnegative integer limits (`childRuns`, `modelCalls`, `toolCalls`), inherited
parent policies, narrowed frozen tool scope, atomic shared accounting and
cumulative admission. Queued cancellation never enters the runner; started or
failed operations and canceled admissions do not refund budget.

Migration: use `praxo_contract04_config` for exact `0.4.0` documents. The legacy
`praxo_portable_config:load/2,3` loader accepts only `0.3.0` and rejects
`0.4.0`. No legacy ungoverned `SubagentManager` public symbol is exposed; the
synchronous `praxo_delegation:subagent_run/2` helper seam remains as documented,
and governed delegation is available through `praxo_contract04_delegation`.

Verification on Windows Erlang/OTP 29 only; other operating systems and runtime
versions are unverified. All builds produce `.beam` files and no new `.exe`:

```bash
python language/erlang/run-tests.py
python language/erlang/tests/run_spec04_artifact_consumer.py
python language/erlang/api-snapshot.py --check
```

Native SPEC04 evidence covers 11 common governance vectors (one Go-only seam
explicitly skipped), 40 config manifests, 8 MCP scenarios, 17 delegation
traces, 8 real-Agent scenarios, one 24-request concurrent admission test and
6 lifecycle cases with real Python stdio and loopback HTTP fake MCP servers.
The artifact consumer runs installed code and fixtures outside the checkout and
requires omission of `praxo_contract04_config.beam` to fail.

## Anthropic and Gemini Adapters

`praxo_anthropic` maps the native Messages API with `streaming_model/1` SSE\nreassembly. `praxo_gemini` maps generateContent
APIs. Both accept a caller-supplied transport for deterministic tests.

```erlang
Anthropic = praxo_anthropic:new(<<"claude-sonnet-4-5">>, <<"ak">>),
Gemini = praxo_gemini:new(<<"gemini-2.5-pro">>, <<"gk">>),
```

## MCP Client

praxo_mcp implements a stdio JSON-RPC MCP session with initialize, paginated
tool listing, tool calls, timeouts, cancellation notifications, and an
injectable transport for deterministic tests.

## Harmovela Event Sink

`praxo_harmovela` posts each event to `{base_url}/events`.

```erlang
Sink = praxo_harmovela:new(<<"http://127.0.0.1:8790/aep/api">>),
Event = praxo_models:event(<<"tool.call">>, <<"s1">>, <<"run-1">>, #{<<"name">> => <<"echo">>}),
ok = praxo_harmovela:emit(Sink, Event).
```

The returned map is also a `praxo_sink` sink, so `events => Sink` works with the
agent loop. Inject `transport` (and `clock`) in the options map to test without
a network. A 2xx status returns `ok`; other statuses return
`{error, {http_status, Status, BoundedBody}}` from `praxo_harmovela:emit/2`.
The sink adds no authentication, retries, buffering, ordering, or exactly-once
delivery. Use HTTPS and filter sensitive event data first.

## Process plugin host

`praxo_plugin_process` speaks the framework JSON-Lines process plugin protocol
with token authentication, health handshake, invocation timeout, cooperative
cancel, and typed call errors.
## Current Limits

- The verified target is Erlang/OTP 29. Older releases without the `json`
  module are not supported.
- No HTTP streaming runtime, plugin host, or persistent session store is
  provided. The loop is synchronous; tool batches can execute in spawned
  processes when `max_parallel_tools` is greater than one. Default `httpc`
  provider responses are limited to 16 MiB, streams/HTTP MCP to 64 MiB, and
  Harmovela/OTel to 16 MiB; the default streaming path reads `httpc` chunks
  incrementally and invokes delta callbacks as lines arrive.
- Optional `cancellation`, `on_stream`, and `max_parallel_tools` agent options
  add cooperative cancellation, stream parts, and bounded parallel tool
  execution. `praxo_sse:parse/1` rejects truncated and half-packet streams.
- PII redaction, structured output, per-run call limits, and tool selection are
  opt-in and integrated into the agent loop.
- Path checks are lexical and do not resolve symlinks or reparse points; they
  are not an OS containment boundary.
- Model and tool callbacks are caller-supplied functions. Callback exceptions
  are not converted to contract errors except at the governed candidate and
  contract 0.4.0 boundaries.
- MCP transport verification uses the shared fake stdio and loopback HTTP
  servers; live provider integration and non-Windows runtimes are unverified.
- Core-local errors and exception terms are not new shared wire error codes.
  Passing the vectors does not establish full Core parity or production
  readiness.

The source is MIT; see [LICENSE](LICENSE). Erlang/OTP is a separate toolchain,
not vendored code.

See [CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

See [language policy](../../docs/contributing/language-policy.md),
[parity inventory](../../spec/parity/erlang.md),
[SETUP.md](SETUP.md), and
[implementation support](../../docs/languages/support.md).


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/erlang/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/erlang/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/erlang/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/erlang/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/erlang/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/erlang/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/erlang/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Hex](https://hex.pm/packages/praxo_core_erlang)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-erlang) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

