# PRAXO-CORE Nim Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native Nim Core with source tag `nim/v0.23.0`. It binds `SPEC_VERSION` `0.5.0`
with public native governance, portable configuration/MCP and governed
delegation entry points, passes all eleven shared vector groups with `Nim 2.2.12`
and includes the native agent loop, context compaction,
memory store, path policy, checkpoint allowlist, tool-call parsing, and opt-in
agent tool selection, PII redaction, structured output, call limits, and
human-in-the-loop interrupts. Vector coverage does not establish full Core
parity or production readiness.

The Core does not call Go or another language runtime. It includes an optional
OpenAI-compatible, Anthropic, and Gemini model adapters, plus a JSON-Lines
process plugin host that binds the C Core.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Nim, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Install

The split source repository is `axisvela/praxo-core-nim` (tag `v0.22.0` pushed).
Registry crawler completion and Nimble publication are unverified. Use the source checkout at
`language/nim` and the build instructions below rather than assuming a registry
package is available.

## Build And Test

From the repository root with Nim and a C compiler on `PATH`:

```bash
python language/nim/api-snapshot.py --check
nim c --path:language/nim/src --hints:off --out:build/praxo-nim-conformance.exe language/nim/conformance/run.nim
./build/praxo-nim-conformance.exe
nim c --mm:atomicArc --path:language/nim/src --hints:off --out:build/praxo-nim-tests.exe language/nim/tests/run_tests.nim
./build/praxo-nim-tests.exe
```

`language/nim/config.nims` selects `--mm:atomicArc` for Nim 2 projects built
inside this package. Projects outside the package, including applications that
import an installed `praxo` package and run governed delegation workers, must
also compile with `--mm:atomicArc`: Nim's default ORC and ARC memory managers use
non-atomic reference counts that are unsafe for references shared across worker
threads. The verified compiler for this source is Nim 2.2.12. `closeDelegation04`
cancels queued tasks, rejects further launches, waits for in-progress workers to
exit, and is idempotent.

On Linux omit the `.exe` suffix. Add `-d:ssl` to build and run the HTTPS/TLS
identity tests; the test binary skips those cases without SSL support. HTTPS
requires a loadable OpenSSL library at runtime and a CA trust store (`cacert.pem`
or `SSL_CERT_FILE`; `SSL_CERT_DIR` is also supported). See [SETUP.md](SETUP.md)
for the complete local environment procedure, including manual Nim and MinGW
installation.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Nim.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [cold-chain](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial/cold-chain) | Computes fixed temperature excursions and drafts a review-only transfer. No refrigeration change or clinical cargo guarantee. |
| [irrigation-plan](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial/irrigation-plan) | Reads fixed soil and weather observations and drafts a bounded irrigation request. No valve, drone or actuator operation. |
| [leak-localization](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial/leak-localization) | Ranks fixed pressure anomalies and drafts a review-only inspection. No valve isolation or field dispatch. |
| [livestock-monitor](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial/livestock-monitor) | Summarizes fixed animal observations and drafts a review request. No veterinary diagnosis, isolation or feeding control. |
| [maintenance-triage](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial/maintenance-triage) | A bounded first slice of [IN-01](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a predictive-maintenance model. It reads fixed sensor telemetry for... |

Index: [language/nim/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial).

### Reference Applications

| Application | Scope |
| --- | --- |
| [maintenance-triage-review](https://github.com/axisvela/praxo-core/tree/main/language/nim/application/maintenance-triage-review) | Nim maintenance triage review; review-only with fixed fixtures and zero effectful actions. |

Reference-app acceptance and limits are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## API

```nim
import praxo

let call = parseToolCall("""<tool_call name="echo">{"text":"hi"}</tool_call>""")
assert call.isSome
assert call.get().name == "echo"

let schema = parseJsonText("""{"type":"string","pattern":"^a+$"}""")
assert validateSchema(schema, %"aaa").len == 0
```

Consumers can connect a synchronous model implementation with a closure:

```nim
let model = callbackModel(proc(request: Request): Response =
  return newResponse(newMessageAssistant("Hello"))
)
let result = runAgent(newAgentOptions(model), newSession("s1"), "Hi")
```

The callback receives the current messages and tool specifications on each
step. It returns a response including any tool calls and usage. Catchable
errors propagate through the agent and can trigger `fallbackModel`.

For an OpenAI-compatible endpoint, use the adapter:

```nim
let adapter = newOpenAICompatible(
  baseUrl = "https://api.openai.com/v1",
  model = "gpt-4o-mini",
  apiKey = getEnv("PRAXO_API_KEY"),
)
let model = openaiModel(adapter)
let result = runAgent(newAgentOptions(model), newSession("s1"), "Hi")
```

The adapter maps tool calls, usage, and `tool_choice`. It accepts an injected
`Transport` for deterministic tests. The default transport is built on Nim
standard library sockets (`std/nativesockets`), not `std/httpclient`: it sends
HTTP/1.1 with a monotonic total deadline, rejects redirects and unsupported
upgrades, bounds informational responses, headers, trailers, and response bytes
(16 MiB normal, 64 MiB streams), and handles chunked, fixed-length, and
close-delimited bodies. HTTPS requires building with `-d:ssl`, a loadable
OpenSSL library, and a trusted CA store (`cacert.pem` or `SSL_CERT_FILE`/`SSL_CERT_DIR`).
The standard library resolver is still synchronous, so the deadline is checked
before and after name resolution rather than interrupting a stalled resolver.
`generateStream` sets `stream: true`, parses SSE, reassembles content,
fragmented tool calls, usage, and `finish_reason`, and calls the delta callback.
The default transport delivers SSE lines incrementally (up to a 64 MiB total
stream limit) and invokes delta callbacks as lines arrive; inject
`streamTransport` returning raw SSE text when needed, and set `options.onDelta`
to use it through the agent.

Set `options.toolSelection = some(toolSelection(@["echo"]))` (import
`std/options`) to advertise only selected tools and reject calls to other
registered tools with `AGENT_TOOL_NOT_SELECTED`. An empty selection denies all
tools; leaving the option unset advertises and permits all registered tools.

Set `options.pii = true` to redact message content and text blocks sent to the
model and recursively redact string values in tool results. The existing PII
helper covers email, SSN, credit card, and US-style phone patterns; it is not a complete privacy
filter. Tool arguments, events, and final output are not redacted. Original
session messages are not modified.

Set `options.structuredOutput = some(structuredOutput(schema, maxRepairs, repairer))`
to validate the final output and optionally repair it using the existing helper.
Invalid output fails with `AGENT_STRUCTURED_OUTPUT` rather than completing.
The optional repairer is a synchronous closure and is not a model call.

Set `options.modelCallLimit` and `options.toolCallLimit` to positive values to
limit calls per run. Zero or negative values leave the corresponding limit
unbounded. Limits are checked before invoking the model or tool and reset for
each run; a fallback model counts as one agent model call.

Policy hooks receive the full `Action` (`kind`, `sessionId`, `toolName`,
`arguments`) and return `newDecision(...)`. The agent authorizes
`model.generate`, the original `tool.invoke`, and any edited or
middleware-modified tool call before it runs.

Set `options.interruptOn = @["write_note"]` to require human approval for named
tools. `options.onInterruptDecision` receives an `Interrupt` (`runId`,
`sessionId`, `call`) and returns an `InterruptDecision` with
`INTERRUPT_APPROVE`, `INTERRUPT_EDIT`, `INTERRUPT_REJECT`, or
`INTERRUPT_RESPOND`. `approve` continues; `edit` replaces arguments and
reauthorizes them; `reject` raises `AGENT_APPROVAL_DENIED` with the reason;
`respond` skips the tool and uses the response as the tool result. If no handler
is configured, the run fails with `AGENT_INTERRUPT_UNHANDLED` before a
`tool.interrupt` event is emitted. Unknown actions and `edit` without arguments
fail with `AGENT_INTERRUPT_DECISION_INVALID`. `options.onInterrupt` is a boolean
approval fallback; the decision handler takes precedence. Middleware in
`options.middleware` runs after the initial policy and before the interrupt
check.

A runnable approval example is in [`language/go/examples/hitl/`](language/go/examples/hitl/).

Public declarations are inventoried in [`api/0.5.0.txt`](api/0.5.0.txt).

## Representative Flows

- [Representative chain](language/go/examples/representative-chain/): deterministic MCP
  record, final-argument authorization, child delegation, OTel/Harmovela events,
  and an edited denial with zero effects.
- [Advanced delegation](language/go/examples/advanced-delegation/): application-level
  parent/child scope plus six governance negative checks.

## Anthropic and Gemini Adapters

`newAnthropicCompatible` and `newGeminiCompatible` provide native model adapters
for the Messages and generateContent APIs. Both accept an injected transport for
deterministic tests. `generateStream` reassembles Anthropic and Gemini SSE through
`streamTransport`.

```nim
let claude = newAnthropicCompatible("https://api.anthropic.com", "claude-sonnet-4-5", apiKey = "ak")
let gemini = newGeminiCompatible("https://generativelanguage.googleapis.com", "gemini-2.5-pro", apiKey = "gk")
```

## Harmovela Event Sink

`newHarmovelaSink` implements the event sink seam and posts to
`{baseUrl}/events`.

```nim
let events = newHarmovelaSink(
  baseUrl = "http://127.0.0.1:8790/aep/api",
  source = "praxo-core",
)
options.events = events
```

It accepts an injected `HarmovelaTransport` and `HarmovelaClock` for
deterministic tests. A 2xx status is success; other statuses raise
`HARMOVELA_HTTP` with a bounded body. The sink adds no authentication, retries,
buffering, ordering, or exactly-once delivery. Use HTTPS and filter sensitive
event data first.

## OpenTelemetry, Retriever, and Delegation Seams

`newOtelSink` maps Core events to OTLP/HTTP spans through an injected
`OtelTransport`. Event data is excluded unless its keys are listed in
`allowedDataKeys`. Trace and span IDs are deterministic; non-2xx responses raise
`OTEL_HTTP` with a bounded body.

```nim
let otel = newOtelSink(
  endpoint = "http://127.0.0.1:4318/v1/traces",
  allowedDataKeys = @["name"],
)
options.events = otel
```

`retrieveDocuments` validates a negative limit with `RETRIEVER_INVALID` and
calls a `Retriever` proc. `FuncRetriever` wraps the same proc.

```nim
let retriever = newFuncRetriever(proc(query: string, limit: int): seq[Document] =
  @[newDocument("doc-1", query)])
let documents = retrieveDocuments(retriever.retrieve, "query", 5)
```

`subagentRun` invokes a `SubagentRunner` synchronously and returns a terminal
`SubagentTask` with `completed` or `failed` status. A `PraxoError` code is
preserved in `task.error`; an empty parent session or agent ID raises
`SUBAGENT_INVALID`.

```nim
let task = subagentRun(proc(request: SubagentRequest): SubagentResult =
  newSubagentResult(output = "done"),
  newSubagentRequest("parent", "child", "prompt"))
```

No legacy ungoverned `SubagentManager` public symbol is exposed. The synchronous
`subagentRun` helper seam remains as documented, and governed delegation is
available through `praxo.contract04.delegation` and
`praxo.contract04.delegation_agent`.

## Current Limits

- Verified with `Nim 2.2.12` and MSYS2 `gcc 15.2.0` on Windows. Other Nim
  releases and other C compilers are not verified; Linux CI runs the same suite.
- JSON uses `std/json`. Invalid JSON and trailing data are rejected. Duplicate
  object keys are not a declared vector and should not be treated as a security
  boundary.
- Schema patterns support a bounded subset (anchors, literals, `.`, character
  classes, `\d`, `\w`, `\s`, and `*`, `+`, `?`). Unsupported constructs are
  rejected by the subset matcher; the Core does not link PCRE at runtime.
- Tool calls cover canonical JSON, XML-style, dotted tags, and dotted plain
  lines. Generated call IDs are not provided. Markup stripping is not an
  authorization control or sanitizer.
- Run IDs combine process time, nanoseconds, and a process-local sequence. They
  are not cross-process unique.
- Path checks are lexical and confined by separator boundaries. They do not
  resolve symlinks or replace operating-system sandboxing.
- Optional in-tree OpenAI-compatible, Anthropic, and Gemini adapters and SSE
  reassembly are available; the default HTTP transport is described above.
  HTTPS is unavailable without `-d:ssl` and runtime OpenSSL; the default
  transport delivers SSE delta callbacks incrementally within the 64 MiB
  stream limit.

The source is MIT; see [LICENSE](LICENSE). Nim, MinGW, and other toolchain
components are separate projects, not vendored code.

See [PUBLISHING.md](PUBLISHING.md) for the Nimble release flow, and
[language policy](../../docs/contributing/language-policy.md),
[parity inventory](../../spec/parity/nim.md), and
[implementation support](../../docs/languages/support.md).


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/nim/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/nim/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/nim/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/nim/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/nim/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/nim/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/nim/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: [Nimble/nim-lang packages (unverified)](https://github.com/axisvela/praxo-core-nim)
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-nim) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

