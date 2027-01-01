# PRAXO-CORE Objective-C Framework Implementation

Objective-C is a native Core implementation with source tag `objc/v0.23.0`. It
binds `SPEC_VERSION` `0.5.0` with public governance, portable configuration/MCP
and governed delegation entry points, passes all eleven shared vector groups and includes the native
agent loop, context compaction, memory store, path policy, checkpoint
allowlist, tool selection, tool-call parsing, argument-aware policy, and opt-in
PII redaction, structured output validation, call limits, and human-in-the-loop
interrupts. Vector coverage does not establish full Core parity or production
readiness.

The Core does not call Go or another language runtime. It includes
OpenAI-compatible, Anthropic, and Gemini model adapters, MCP stdio/HTTP
transports, Harmovela, OpenTelemetry, retriever, and synchronous delegation
seams, and a process plugin host bound to the shared C Core.

Local validation uses clang 21.1.8 with GNUstep Base 1.31.1 and lld on Windows.
A macOS CI job runs the Apple Foundation build. Local Apple Foundation, release
review, package publication, and a delivery date are not claimed.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Objective-C, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Build And Test

From the repository root with Python 3.10 or newer:

```bash
python language/objc/api-snapshot.py --check
python language/objc/run-tests.py
```

`run-tests.py` also checks the API snapshot before compiling. Set `CLANG` or pass
`--compiler /path/to/clang`. On Windows, the GNUstep runtime directory must be on
`PATH` so the test executable can load `gnustep-base` and the Objective-C
runtime. The runner links GNUstep builds with lld because the GNU ld PE/COFF
path discards the GNUstep selector COMDAT sections.

Core sources live under `src/`; direct source builds add `-Isrc` from
`language/objc/` or `-Ilanguage/objc/src` from the repository root.

To build manually on macOS from `language/objc/`:

```bash
clang -fobjc-arc -fblocks -Isrc -o build/praxo_tests \
  src/PraxoJSON.m src/PraxoJsonSchema.m src/PraxoPlugin.m src/PraxoWire.m \
  src/PraxoCore.m src/PraxoAgent.m src/PraxoHitl.m \
  tests/main.m tests/correlation.m tests/middleware.m tests/hitl.m \
  -framework Foundation
build/praxo_tests ../../spec
```

For a GNUstep build, use `-fobjc-runtime=gnustep-2.0 -fuse-ld=lld` and link
`-lgnustep-base -lobjc -lstdc++`.

The complete local environment procedure, including manual clang and GNUstep
installation, is in [SETUP.md](SETUP.md). The maintained full source/test list
is `run-tests.py`; it includes the HTTP fixtures and MCP/plugin process tests,
so older short manual compile commands are only a Core-only illustration.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Objective-C.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [chronic-care](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/chronic-care) | Summarizes a fixed wearable trend and drafts a review-only care alert. No dosage or individualized treatment change. |
| [digital-twin-memory](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/digital-twin-memory) | Recalls fixed consent-scoped memories with provenance, then deletes one scope. No real inbox, passwords or unrestricted recall. |
| [dlp-redaction](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/dlp-redaction) | Inspects a fixed export for sensitive fields and drafts a review-only redaction. No encryption, DLP completeness or sharing claim. |
| [privacy-agent](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial/privacy-agent) | A bounded first slice of [PE-03](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), not a password manager or data-deletion service. It classifies a fixed... |

Index: [language/objc/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial).

### Reference Applications

| Application | Scope |
| --- | --- |
| [privacy-review](https://github.com/axisvela/praxo-core/tree/main/language/objc/application/privacy-review) | Objective-C privacy review; review-only with fixed fixtures and zero effectful actions. |

Reference-app acceptance and limits are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## API

```objc
#import "PraxoCore.h"

NSDictionary *call = PXRParseToolCall(
    @"<tool_call name=\"echo\">{\"text\":\"hi\"}</tool_call>", nil);
NSString *text = PXRStripToolCallMarkup(content);
NSArray<NSString *> *paths = PXRValidateSchema(schema, data);
NSDictionary *manifest = PXRParseManifest(raw, &error);

NSMutableDictionary *options = PXRAgentOptionsCreate(PXRModelCreateStatic(@"hello"));
NSError *runError = nil;
NSDictionary *result = PXRAgentRun(options, PXRSessionCreate(@"s1", @[]), @"hello", &runError);

PXRModelGenerate model = PXROpenAIModelCreate(
    @"https://api.openai.com/v1", @"gpt-4o-mini", apiKey, nil);
```

`PXROpenAIModelCreate` returns a model callback that posts to
`{baseURL}/chat/completions`, maps assistant content, tool calls, usage, and
finish reason, and injects `PXROpenAITransport` for deterministic tests.
Missing base URLs and non-2xx responses produce a `PROVIDER_HTTP` error; invalid
tool arguments produce `PROVIDER_JSON`. `PXROpenAIGenerateStream` sets `stream: true`, parses SSE, reassembles content, fragmented tool calls, usage, and finish reason, and calls a delta block; the default transport delivers SSE lines incrementally within the 64 MiB stream limit. Set `options[@"onDelta"]` to use it through the agent.

Public declarations are inventoried in [`api/0.12.0.txt`](api/0.12.0.txt).
Agent events use the supplied session's `id` and a UUID-based run ID; the
existing event sink callback is unchanged.
Set `options[@"toolSelection"]` to a set from `PXRToolSelectionCreate` to
advertise and permit only selected tool names. An empty set denies all tools;
omitting the option preserves unrestricted tool behavior. A call to an
unselected name fails with `AGENT_TOOL_NOT_SELECTED` before invocation.
Set `options[@"pii"]` to `@YES` to redact model-bound message content and
content-block text, and recursively redact tool results, using the built-in
email, SSN, credit-card, and US-style phone rules. Other block fields and historical tool-call arguments remain unchanged.
Tool invocations and events receive original arguments, and final output is not
redacted. Redaction is not a comprehensive privacy or logging control.
Set `options[@"structuredOutput"]` to a `PXRStructuredOutputCreate` configuration
to validate and optionally repair the final output; failures return
`AGENT_STRUCTURED_OUTPUT` without completing the run. Set
`options[@"modelCallLimit"]` and `options[@"toolCallLimit"]` to positive numbers
to bound invocations independently per run. Values at or below zero are unlimited.
These options are disabled by default.
Set `options[@"policy"]` to a block that receives an action dictionary
(`kind`, `sessionId`, optional `toolName`, `arguments`) and returns
`PXRDecisionCreate(...)`. The agent authorizes `model.generate`, the original
`tool.invoke`, and any edited or middleware-modified tool call before it runs.
Set `options[@"interruptOn"]` to tool names that require human approval.
`options[@"onInterruptDecision"]` receives a `PXRInterruptCreate` dictionary
(`runId`, `sessionId`, `call`) and returns
`PXRInterruptDecisionCreate(PXRInterruptApprove|Edit|Reject|Respond, ...)`.
`approve` continues; `edit` replaces arguments and reauthorizes them; `reject`
returns `AGENT_APPROVAL_DENIED` with the reason; `respond` skips the tool and
uses the response as the tool result. Without a handler the run fails with
`AGENT_INTERRUPT_UNHANDLED` before a `tool.interrupt` event. Unknown actions and
`edit` without an arguments dictionary fail with
`AGENT_INTERRUPT_DECISION_INVALID`. `options[@"onInterrupt"]` is a boolean
approval fallback; the decision handler takes precedence. `options[@"middleware"]`
may contain `PXRToolMiddleware` blocks that mutate the call after the initial
policy and before the interrupt check.

A runnable approval example is in [`language/go/examples/hitl/`](language/go/examples/hitl/).

## Representative Flows

- [Representative chain](language/go/examples/representative-chain/): MCP record, final
  authorization, child delegation, OTel/Harmovela events, and an edited denial
  with zero effects.
- [Advanced delegation](language/go/examples/advanced-delegation/): parent/child scope and
  six governance negative checks.

The parser returns `nil` when the content is not a recognized call or the
manifest is invalid. Schema validation returns error paths. Core-local
`PXRWireErrorDomain` and `PXRCoreErrorDomain` codes are not new shared wire
error codes.

## Anthropic and Gemini Adapters

`PXRAnthropicGenerate` and `PXRGeminiGenerate` provide native Messages and
generateContent mappings with the same `PXROpenAITransport` seam.

```objc
#import "PraxoAnthropic.h"
#import "PraxoGemini.h"
```

Both map tool calls, tools schemas, usage, and provider errors.

## KELIVELA Sandbox Adapter

`PraxoKelivela.h` maps a KELIVELA sandbox to the Core tool list with `fs.read`,
`fs.write`, `fs.list`, `fs.delete`, and `fs.execute`. It uses a caller-supplied
`PXRKelivelaTransport`; no HTTP client is bundled.

```objc
#import "PraxoKelivela.h"

NSMutableDictionary *config = PXRKelivelaConfigCreate(
    @"https://kelivela.example.com", token, @"reference", @"1");
config[@"transport"] = [transport copy];
NSError *error = nil;
NSDictionary *session = PXRKelivelaOpen(config, @"run-123", &error);
NSArray *tools = PXRKelivelaTools(session);
// Register tools with the agent, then close the session.
PXRKelivelaClose(session, &error);
```

`PXRKelivelaAttach` connects to an existing sandbox. Configure `cleanup` as
`destroy` (default) or `detach`; close waits for confirmed destruction only for
`destroy`. The adapter validates endpoint scheme, token, template, TTL, and
cleanup mode, and does not prove isolation or live-provider compatibility.

## Harmovela Event Sink

```objc
#import "PraxoHarmovela.h"

PXRHarmovelaSink sink = PXRHarmovelaSink(
    @"http://127.0.0.1:8790/aep/api", @"praxo-core", @"0.2", nil, nil);
options[@"events"] = sink;
```

`PXRHarmovelaSend` posts to `{baseURL}/events` with
`content-type: application/json` and the `spec_version`, `id`, `type`,
`source`, `created_at`, and merged `payload` envelope. Inject
`PXRHarmovelaTransport` and `PXRHarmovelaClock` for deterministic tests. A 2xx
status is success; any other status is a `HARMOVELA_HTTP` error with the status
and a bounded response body.

The sink adds no authentication, retries, buffering, ordering, or
exactly-once-delivery guarantee. Apply caller-side filtering because event data
may contain sensitive content, and use HTTPS for remote endpoints.

## OpenTelemetry, Retriever, and Delegation Seams

```objc
#import "PraxoOtel.h"
#import "PraxoRetriever.h"
#import "PraxoDelegation.h"

PXREventSink otel = PXROtelSink(
    @"http://127.0.0.1:4318/v1/traces", @"praxo-core", @[@"name"], nil, nil);
```

`PXROtelSend` maps one Core event to one OTLP/HTTP span over an injected
`PXROtelTransport`. Event data is excluded unless its key is allowlisted; a
non-2xx response is an `OTEL_HTTP` error with a bounded response body. Trace and
span identifiers are deterministic for the event and clock value.

`PXDocument` and `PXRetriever` provide a document/query/limit seam through
`PXRetrieveDocuments`; a negative limit is `RETRIEVER_INVALID`.

`PXRSubagentRun` runs a caller-supplied `PXRSubagentRunner` synchronously and
returns a terminal completed or failed `PXRSubagentTask`. A runner failure
preserves its error code. It does not provide an asynchronous manager, durable
queue, or cross-process worker. No legacy ungoverned `SubagentManager` public
symbol is exposed; the synchronous `PXRSubagentRun` helper seam remains as
documented, and governed delegation is available through
`PXRContract04DelegationManager` in `PraxoContract04.h`.

## Current Limits

- The verified local target is Windows clang 21 + GNUstep + lld; the macOS CI
  job covers Apple Foundation, while local Apple Foundation and Linux GNUstep
  runs remain unverified. Use `run-tests.py` as the maintained source list
  (including `tests/http_fixture.m`); manual compile lists in older notes cover
  only the Core subset. Windows support depends on the GNUstep package and lld.
- JSON is bounded to 1,048,576 characters and nesting to 64. Invalid UTF-8,
  malformed escapes, duplicate object keys, and trailing JSON are rejected.
  Numbers use Foundation JSON numbers, so large integers and exact decimal
  spellings may lose precision.
- Tool calls cover canonical JSON, XML-style, dotted tags, and dotted plain
  lines. DSML, invoke, todo, and skill-install formats are not implemented.
  Generated call IDs are not provided. Markup stripping is not an authorization
  control or security sanitizer.
- Schema patterns enforce the `praxo-re2-portable-v1` subset with structural
  backtracking guards; unsupported or pathological patterns fail validation, and
  malformed schema shapes are rejected. Zero bounds are treated as unset,
  additional properties are allowed, and unknown keywords are ignored.
- Path checks normalize lexically and resolve available filesystem links
  through Foundation, but still do not replace operating-system sandboxing or
  protect against filesystem races and aliases.
- Manifest checks validate declarations only. They do not verify signatures,
  establish trust, execute plugins, or enforce OS sandboxing.
- OpenAI-compatible, Anthropic, and Gemini SSE streaming is supported, and the
  default HTTP transports deliver SSE lines incrementally to delta callbacks
  within the 64 MiB stream limit. Default HTTP transports use an NSURLConnection
  data delegate that rejects redirects and bounds transferred bytes
  incrementally at 16 MiB regular, 64 MiB provider streams/MCP success, and
  64 KiB MCP error limits, cancelling the connection on overflow. `PXRPluginProcess` binds the shared C process host:
  configurable start/invoke timeouts terminate the child directly rather than
  sending a cooperative cancel first, and `PXRMcpClient` stdio/HTTP transports
  share the bounded deadline behavior. Streaming wire encodings beyond these
  built-in SSE adapters and the process host bindings are not provided.

The source is MIT; see [LICENSE](LICENSE). Clang, GNUstep, and other toolchain
components are separate projects, not vendored code.

See [language policy](../../docs/contributing/language-policy.md),
[parity inventory](../../spec/parity/objc.md), and
[implementation support](../../docs/languages/support.md).


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/objc/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/objc/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/objc/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/objc/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/objc/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/objc/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/objc/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: Source
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-objc) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

