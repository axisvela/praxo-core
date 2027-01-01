# PRAXO-CORE R Framework Implementation

**Native R Framework for PRAXO-CORE.** Build governed agents in base R with
tools, policy hooks, human-in-the-loop approval, checkpoints, and execution
events.

PRAXO-CORE (also written praxocore) is the native R framework for governed agent
execution. This package is an in-process agent loop with memory, middleware, JSON
Schema validation, and provider seams, implemented in base R with no package
dependencies beyond base R.

Use it when an existing R analysis or automation script needs a governed
model/tool loop without moving orchestration into Python. It is not an HTTP user
agent, crawler, hosted agent service, or model provider.

## Get started

Install the published package:

```r
install.packages("praxocore", repos = "https://axisvela.r-universe.dev")
```

Then run the smallest deterministic example:

- [Consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/consumer): explicit tool scope and a deny check.
- [Live model](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/live-model): connect an OpenAI-compatible endpoint and register `get_time`.

See the [R documentation](https://axisvela.github.io/praxo-core/languages/r/) for the full API and the
[language matrix](https://axisvela.github.io/praxo-core/languages/matrix/) for
current scope.

## Quickstart

```r
model <- function(request) response(message(roles$assistant, "hello"))
result <- agent_run(model, "hi")
cat(result$output)
```

Tools are ordinary lists with `name`, `description`, optional `parameters`, and
an `invoke` function. Pass `session = session(id, messages = ...)` to continue a
conversation; `result$messages` contains the updated history.

See the [consumer starter](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/consumer) for a deterministic allow/deny
starter and the [live model](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/live-model) for an OpenAI-compatible
endpoint.

## Package

- `SPEC_VERSION`: `0.5.0`
- Source version: `0.28.0`
- Registry: r-universe `praxocore` (published version may lag source)
- Tier: core
- License: MIT
- Dependencies: none (base R JSON parser/serializer)

## Scope

Current source `0.28.0` binds contract `0.4.0` (source tag `r/v0.28.0`); `tests/spec04.R` skips cleanly when repository `spec/` fixtures are outside the installed package so r-universe binary checks pass. r-universe source publication and binary rebuild status are recorded in `REGISTRY.md`; CRAN is not published.

### Contract 0.4.0 native entry points

- Governance: construct `candidate_options` with explicit policy and scope, then
  use `candidate_runner(options)(prompt)` or `candidate_run(options, prompt)`.
  Approval callbacks receive a private deep snapshot: approval-only mutation
  executes the original approved call once. Explicit `interrupt_edit` arguments
  are reauthorized. Policy failures fail closed.
- Configuration: `config04_load(json, bindings, allow_no_policy = FALSE)` resolves
  trusted model/policy/tool/MCP bindings and extension plans before opening owned
  resources. Its handle exposes `run(prompt)`, `report`, `revision`, and idempotent
  `release()`. Runs pin owned leases; failed assembly closes them in reverse order.
  Borrowed host clients are never closed. Present optional MCP mismatches reject;
  only absent optional bindings skip. All-registered freezes only declared tool
  names and identities, including protection against same-name replacement.
- Delegation: `governed_delegation(root, policy)` creates a private shared ledger
  and opaque `root` handle. Explicit `root` settings include `tools`, `ceiling`,
  `delegable`, `maxDepth`, and all three non-negative integer limits
  (`childRuns`, `modelCalls`, `toolCalls`).
  `delegation04_submit(manager, manager$root, list(id = "child", tools = list("read")),
  options, prompt)` admits before queueing a real Agent; call `manager$drain()`
  to execute the bounded event-loop queue. Child policies only narrow inherited
  policies; cancellation propagates without refunding admission or started calls.

Migration is explicit: `portable_load` remains a `0.3.0` loader and rejects
`0.4.0`; `config04_load` only accepts `0.4.0`. No legacy ungoverned
`SubagentManager` public symbol is exposed; the synchronous `subagent_run`
helper seam remains as documented and does not gain governed delegation.
Governed delegation is available through `governed_delegation` and
`delegation04_submit`. Historical `candidate_target_spec_version` continues to
describe the old `0.3.0` experiment; `spec_version()` and
`candidate_released_spec_version` report the current `0.4.0` contract.

Acceptance commands:

```text
Rscript language/r/tests/spec04.R
python language/r/tests/run_spec04_concurrency.py
python language/r/tests/run_spec04_artifact_consumer.py
```

These cover 11 common governance vectors (Go-only hook skipped: 1), 40 manifest
cases, 8 configuration cases, 17 manager traces, 12 real Agent/queue scenarios,
MCP lifecycle, and an installed-archive omission negative control. The artifact
runner stages the shared fixtures and test suite into the built archive, then
executes only installed runtime code with isolated R library paths.

Verified locally on Windows R 4.6.1; Linux/macOS are unverified. MCP remains a
caller-supplied transport seam: tests run the real MCP client over JSON-lines
loopback framing, not native persistent stdio or socket HTTP. Admission can
receive concurrent loopback requests but one R event loop serializes ledger
updates and Agent execution. Cross-process shared-memory ledgers and parallel
Agent runs are not provided. Cleanup uses a one-second R elapsed-time limit;
host cleanup callbacks must cooperate (R cannot preempt arbitrary blocking
foreign code).
Governed delegation currently requires non-streaming Agent options; stream
callbacks reject before admission rather than silently using another path.

Current source implements all eleven conformance vector groups: tool-call parsing, JSON
Schema, plugin manifests, memory, events, stream kinds, checkpoint envelopes,
path policy, context budgets, middleware, the agent loop, and human-in-the-loop
interrupt decisions. OpenAI-compatible, Harmovela, and caller-supplied MCP adapters are
included.

## Limits

- The framework is not a model provider, hosted agent service,
  crawler, workflow engine, or production sandbox.
- Checkpoints are recovery hints, not transactions. It does not provide
  durable execution, exactly-once effects, or an effect ledger.
- Provider credentials, authentication, retries, and durable state remain
  application-owned. Default `curl` calls ignore user curl startup configuration,
  do not follow redirects, and use bounded connect/total timeouts. Provider/sink
  responses are limited to 16 MiB, with 64 MiB for provider streams; default
  provider streams read `curl` output line by line and deliver SSE deltas
  incrementally.
- Base R lacks persistent bidirectional stdio in some environments; the MCP
  client accepts a caller-supplied transport.
- Go remains the reference implementation; full Go feature parity is not
  claimed.

## What it provides

- A base-R agent loop with tool registration and dispatch.
- Policy hooks, tool scope, HITL interrupt decisions, events, memory, context
  budgets, middleware, checkpoints, and a JSON Schema subset.
- OpenAI-compatible, Anthropic, and Gemini adapters with SSE streaming.
- stdio MCP, OpenTelemetry, Harmovela, KELIVELA sandbox, retriever, and
  synchronous delegation seams.
- Cancellation, streaming callbacks, and bounded parallel tools.
- No package dependencies beyond base R.

## Adapters and integrations

<details>
<summary>Adapter and integration details</summary>

### OpenAI-Compatible Adapter

`R/openaicompat.R` adds an OpenAI-compatible adapter over the native model
seam. It posts to `{base_url}/chat/completions` and maps assistant content, tool
calls, and token usage. Supply `transport` to run without network access; the
function receives `(path, payload)` and returns decoded JSON.
`openai_compatible_streaming_model()` returns a `(request, on_delta)` function
for `agent_run(streaming_model = ...)`. Supply `stream_transport` returning SSE
text, or let `curl` read the stream incrementally through a pipe. Streaming
deltas arrive before completion, and tool-call fragments, usage, and
`finish_reason` are reassembled into the final response.

```r
adapter <- openai_compatible("https://api.example.com/v1", "model-id",
                             api_key = Sys.getenv("API_KEY"))
result <- openai_compatible_generate(adapter, request(
  messages = list(message(roles$user, "hi"))
))
model <- openai_compatible_model(adapter)
```

Provider HTTP failures raise `praxo_error` with code `PROVIDER_HTTP`; invalid
tool-argument JSON raises `PROVIDER_JSON`; truncated or malformed streams raise
`MODEL_STREAM`.

### Anthropic and Gemini Adapters

`R/anthropic.R` maps the Anthropic Messages API, and `R/gemini.R` maps the
Gemini generateContent API. Both accept a caller-supplied `transport` for
deterministic tests and fall back to `curl` in normal use.
`anthropic_streaming_model()` uses `stream_transport` or the incremental
default `curl` pipe and reassembles
`message_start`/`text_delta`/`input_json_delta`/`message_delta`/`message_stop`.

```r
claude <- anthropic(model = "claude-sonnet-4-5", api_key = Sys.getenv("ANTHROPIC_API_KEY"))
gemini_model <- gemini(model = "gemini-2.5-pro", api_key = Sys.getenv("GEMINI_API_KEY"))
```

### MCP Client

`R/mcp.R` implements the JSON-RPC 2.0 MCP client boundary over a caller-supplied
transport: `initialize` / `notifications/initialized`, paginated `tools/list`
with repeated-cursor and duplicate-name rejection, `inputSchema` preservation,
and `tools/call` structured or text content mapping. Errors use `praxo_error`
codes `MCP_PROTOCOL`, `MCP_TRANSPORT`, `MCP_HANDSHAKE`, `MCP_PAGINATION`,
`MCP_DUPLICATE_TOOL`, `MCP_TOOL_ERROR`, `MCP_RPC`, `MCP_TIMEOUT`, `MCP_CLOSED`,
and `MCP_CANCELLED`.

```r
client <- mcp_client(transport, timeout = 30)
tools <- mcp_register_tools(client)
result <- agent_run(model, "hi", tools = tools)
mcp_close(client)
```

`mcp_register_tools` returns ordinary Core tool lists, so `agent_run` still
authorizes every `tool.invoke` action and applies policy and allowlists.

Blocker: base R has no persistent bidirectional stdio child. `mcp_stdio_transport`
therefore raises `MCP_TRANSPORT` instead of silently adding a dependency. Supply
a transport backed by a package such as `processx`, or an in-memory transport for
tests. Limits: no remote transport, authentication, or sandbox isolation; MCP
output is untrusted content. Timeouts send `notifications/cancelled`, and a
caller cancellation callback sends the same notification and raises
`MCP_CANCELLED`.

### KELIVELA Sandbox Adapter

`R/kelivela.R` maps a KELIVELA sandbox session to the Core tool list with
`fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute`. It uses a
caller-supplied `transport(method, url, headers, body)` seam and keeps the
package dependency-free; the default transport shells out to `curl` with
bounded connect/total timeouts.

```r
config <- kelivela_config(
  "https://kelivela.example.com", "secret", "reference", "1")
session <- kelivela_open(config, "run-123")
tools <- kelivela_tools(session)
# Pass `tools` to agent_run(), then close the session.
kelivela_close(session)
```

`kelivela_attach` connects to an existing sandbox. Configure `cleanup` as
`destroy` (default) or `detach`; `kelivela_close` waits for confirmed
destruction only for `destroy`. The adapter validates endpoint scheme, token,
template, TTL, and cleanup mode, and does not prove isolation or live-provider
compatibility.

### Harmovela Event Sink

`R/harmovela.R` adds a native sink that posts lifecycle events to
`{base_url}/events` as JSON envelopes with `spec_version`, `id`, `type`,
`source`, `created_at`, and a payload that merges the event data with
`session_id` and `run_id` when present.

```r
sink <- harmovela_sink("http://127.0.0.1:8790/aep/api")
agent_run(model, "hi", events = sink)
```

Supply `transport` to run without network access; it receives `(path,
envelope)` and returns `list(status, body)`. Limits: the sink adds no
authentication, retries, buffering, acknowledgements, ordering, or exactly-once
delivery. Filter sensitive event data at the caller, and use HTTPS for remote
endpoints.

</details>

## Examples

Runnable examples live under [`language/r/examples`](https://github.com/axisvela/praxo-core/tree/main/language/r/examples).

| Goal | Example |
| --- | --- |
| Install and deny one unsafe call | [consumer](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/consumer) |
| Connect a real model | [live-model](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/live-model) |
| Connect MCP tools | [mcp](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/mcp) |
| Validate structured output | [structured-output](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/structured-output) |
| Stream a response | [streaming](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/streaming) |
| Add identity and policy | [identity-policy](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/identity-policy) |
| Persist checkpoints | [checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/checkpoint) |
| Run behind HTTP | [service](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/service) |
| Approve or edit a tool call | [hitl](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/hitl) |
| Resume a multi-turn session | [session-checkpoint](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/session-checkpoint) |
| Retry transient failures | [retry](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/retry) |
| Add provider fallback | [provider-fallback](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/provider-fallback) |
| Observe agent events | [event-sink](https://github.com/axisvela/praxo-core/tree/main/language/r/examples/event-sink) |

## Reference applications

A source implementation exists at
[application](https://github.com/axisvela/praxo-core/tree/main/language/r/application):
a retail demand and pricing review Copilot with tenant-scoped data, deterministic
forecasting, review-only drafts, and denied price/order effects. It is not
independent-consumer or portfolio acceptance.

## Scenario tutorials

Language-specific scenario tutorials for R.

| Tutorial | What it shows |
| --- | --- |
| [budget-review](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/budget-review) | A bounded first slice of CT-07, not an official audit. It computes budget execution for a fixed synthetic programme, explains a flagged variance and drafts a review-only perform... |
| [clinical-guidelines](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/clinical-guidelines) | Retrieves fixed guideline citations and abstains when evidence is missing. No diagnosis or treatment decision. |
| [compliance-tracking](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/compliance-tracking) | Compares fixed policy versions and drafts review-only remediation. No audit conclusion or submission. |
| [data-quality](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/data-quality) | A native R analytics tutorial. The Agent has one fixed tool, `summarize_dataset`, which computes statistics over a synthetic data frame. The deterministic model returns the comp... |
| [executive-brief](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/executive-brief) | Computes fixed metric deltas and cites them. No causal attribution or action. |
| [fire-spread](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/fire-spread) | A bounded first slice of AE-02, not a fire-warning or dispatch system. It computes fixed weather/fuel spread indicators in native R and drafts a review-only spread report. No op... |
| [hedge-plan](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/hedge-plan) | A bounded first slice of AE-04, not a trading or financial-advice system. It computes fixed farm exposure and scenario margins in native R and drafts a review-only hedging plan.... |
| [marketing-segmentation](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/marketing-segmentation) | A native R Core tutorial for campaign segmentation. It computes per-segment statistics over a fixed customer fixture, identifies the highest-value segment, and drafts a review-o... |
| [pollution-tracing](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/pollution-tracing) | Compares fixed sensor and wind records and drafts investigation hypotheses. No causal or enforcement finding. |
| [property-forecast](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/property-forecast) | A bounded first slice of BE-05, not a valuation or investment-advice system. It computes fixed site metrics in native R, shows forecast assumptions and drafts a review-only fore... |
| [wealth-analysis](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/wealth-analysis) | A native R Core tutorial for review-only portfolio analysis. It computes weighted risk and concentration over a fixed `acct-100` fixture, recommends a rebalance, and drafts a re... |
| [weather-anomaly](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial/weather-anomaly) | A bounded first slice of SC-05, not an operational forecast or warning service. It computes fixed time-series anomalies in native R and drafts a review-only notice. No operation... |

Index: [language/r/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Development

<details>
<summary>Project layout, build/test, and release</summary>

### Project layout

- `R/` package source.
- `conformance/run.R` vector runner.
- `api-snapshot.R` and `api/` public API snapshot.
- `tests/run_tests.R` dependency-free tests.

### Build and test

```bat
Rscript r\conformance\run.R
Rscript r\api-snapshot.R --check
Rscript r\tests\run_tests.R
```

Local toolchain used by the repository maintainers lives at `D:\dev\R`.

### Release

Tag shape: `r/v0.28.0`. The tag targets `SPEC_VERSION` `0.5.0`. r-universe
builds from the repository; CRAN submission uses `R CMD check --as-cran`. See
[PUBLISHING.md](https://github.com/axisvela/praxo-core/blob/main/language/r/PUBLISHING.md) and
[CHANGELOG.md](https://github.com/axisvela/praxo-core/blob/main/language/r/CHANGELOG.md).

</details>

## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/r/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/r/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/r/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/r/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/r/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/r/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/r/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [r-universe](https://axisvela.r-universe.dev/praxocore)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-r) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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
