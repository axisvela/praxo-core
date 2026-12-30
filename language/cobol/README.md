# PRAXO-CORE COBOL Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native GnuCOBOL Core: an in-process agent loop with tools, policy, middleware,
events, checkpoints, and human-in-the-loop decisions, implemented in COBOL
rather than bridged to another Core.

Use it when an application needs to keep review policy and tool logic in
COBOL. **Do not put synchronous remote model calls inside a per-record batch
loop or an online transaction.** Start with the
[deterministic consumer](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples/consumer)
for a runnable allow/deny check without network access or credentials.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for COBOL, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Where to Embed

Keep the primary batch deterministic. Write a bounded set of exceptions for
a separate review step, let the main job finish without waiting for review,
and treat suggestions as advisory. A batch-end step or another process is still
on the critical path if the main job waits for it. If COBOL only exports
exceptions and reads decisions, an external worker is usually simpler; the
batch program does not need to link Core.

The [batch exception review example](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples/batch-exception-review)
checks this boundary with a deterministic COBOL review fixture and simulated
worker failure and timeout. The
[AI batch exception analyst](https://github.com/axisvela/praxo-core/tree/main/language/cobol/application)
shows the separate review step with a native `praxo-run` loop, governed tools,
and a review-only advisory file. The
[provider transport scaffold](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples/live-model)
requires a caller-supplied HTTP transport; it is not a live-model quickstart.
Neither example establishes production throughput or batch-window compliance.

All 65 normative vectors across the eleven groups pass at `SPEC_VERSION` 0.4.0,
together with native agent, execution-contract, JSON, contract-boundary, behavior,
tooling, and API declaration checks. The `cobol-conformance` remote job checks the
declared scope. Current source tag is `cobol/v0.21.0` (source version
`0.21.0`, `SPEC_VERSION` `0.4.0`; source tag pushed; registry version unpublished);
legacy configuration documents on `0.3.0` load only through the isolated legacy
loader. Version `0.13.0` introduced the
governed `praxo-run-candidate` entry with revalidation, an explicit-scope
requirement, ordered model middleware, observed batch outcomes,
cancellation/terminal ordering, first-primary-error precedence, effect certainty,
and bounded metric labels. Earlier source adds middleware, lifecycle,
cancellation, streaming, SSE, batch tool dispatch, MCP, Harmovela,
OpenAI-compatible, Anthropic, Gemini, OTel, retriever, delegation, and
human-in-the-loop interrupt decisions.

## SPEC 0.4.0 Governance, Portable Configuration, and Delegation

Source version `0.21.0` binds SPEC `0.4.0` on native GnuCOBOL programs
(`src/contract04-*.cob` with public layouts in `copy/contract04*.cpy`, all
declared in `api/0.21.0.txt`):

- Governance: `praxo-run` enforces policy callbacks on model and tool actions,
  policy error (`POLICY_ERROR`) vs policy denial (`AGENT_POLICY_DENIED`)
  classification, and HITL reject/edit handling. All 11 `scope: "common"` vectors
  in `spec/contract-0.4.0/governance.json` run on real `praxo-run` loops; the
  Go-only `scope: "seam"` `on-tool-call` vector is explicitly skipped with a
  recorded reason.
- Portable configuration and host-bound MCP: `praxo-contract04-config` supports
  `VALIDATE`, `ASSEMBLE`, `RUN`, and `CLOSE`. It enforces strict JSON parsing,
  integer `maxSteps` bounds (`1..2147483647`, booleans/floats/overflow rejected),
  the JSON input size bound (`CONFIG_JSON_TOO_LARGE`), host-bound MCP planner
  identity and capability checks, host capability requirements, and host
  `maxSteps` ceiling before any MCP resource is opened. Owned MCP resources are
  tracked by open state: rollback closes only owned resources that actually
  opened, borrowed resources are never opened or closed, double `CLOSE` releases
  at most once, cleanup errors are reported in cleanup diagnostics without
  replacing `px-c04-primary-code`, and `RUN` on a closed handle fails with
  `AGENT_INVALID_OPTIONS`. `px-c04-revision` and `px-c04-digest` are pinned to the
  SHA-256 of the input JSON (`praxo-contract04-sha256`). Declared MCP servers do
  not grant implicit tool scope or bypass policy callbacks. All 40
  `config-manifest.json` cases and 8 `configuration.json` scenarios pass.
- Legacy `0.3.0` loader isolation: `praxo-contract04-legacy` accepts only
  `contractVersion` `0.3.0` and rejects `0.4.0`; the primary `0.4.0` loader
  rejects `0.3.0` documents with `CONFIG_CONTRACT_UNSUPPORTED`.
- Governed delegation: `praxo-contract04-delegation` implements `INIT`,
  `INIT-JSON`, `ADMIT`, `CANCEL`, `RESERVE`, `DISPATCH`, `RELEASE`, `CALL`, and
  `AUTHORIZE` with root depth and budget ledgers (`childRuns`, `modelCalls`,
  `toolCalls`), reservation states, frozen child scope intersected with host
  ceiling, parent-deny override, policy errors, and non-refunded dispatches.
  `praxo-contract04-dlg-agent` (`LAUNCH`, `TASK`, `PAUSE`, `RESUME`) executes real
  child/descendant `praxo-run` loops with shared budget gates, frozen tool
  bindings, inherited policy chains, HITL reauthorization, and cancellation.
  All 17 `delegation.json` traces and 11 real-Agent delegation groups pass.

Native entry points, verification, and limits for 0.4.0:

- Native CI suites: `python language/cobol/run-tests.py` builds and runs
  `spec04-governance-tests`, `spec04-configuration-tests`,
  `spec04-lifecycle-tests`, `spec04-delegation-tests`, and
  `spec04-delegation-agent-tests` alongside all legacy and 65 `0.4.0` vector
  suites. CI also runs
  `python3 language/cobol/tests/run_spec04_artifact_consumer.py`, which stages
  the canonical mirror with `scripts.discovery.sync_language_mirrors.build_mirror`,
  compiles and runs a native executable built only from staged package and staged
  `spec/` files, verifies omission negative controls (`omit-delegation`,
  `omit-config`) fail, and restores and passes again.
- Local zero-`.exe` verification on GnuCOBOL (`cobc -m` modules + `cobcrun`):
  `python language/cobol/tests/run_spec04_local_noexe.py` and
  `python language/cobol/tests/run_spec04_artifact_consumer.py --no-exe` (or
  `PRAXO_NO_EXE=1`).
- **Documented native serial admission and serial task execution**: the
  delegation manager state (`px-d04-state`) is caller-owned single-threaded
  storage without internal thread locks. Task admission while paused queues
  tasks deterministically (`ADMIT`/`LAUNCH` charges `childRuns` once at admission
  and never refunds on execution failure); `RESUME` executes queued tasks
  serially in admission order on the calling thread. Parallel host callers must
  serialize access to a shared manager instance. Capacity tests assert exact
  accepted/refused counts (4 accepted, 20 refused for a 4-child budget) rather
  than multithreaded scheduling.
- Host-bound MCP uses host planner hooks (`px-c04-mcp-hook-program`); inline
  stdio `command` fields are rejected by schema. Limits and fixed capacities
  (8 tools/scope entries, 64 tree nodes, 128 reservations, 32 tasks) are bounded
  explicitly; exceeding task table capacity is refused with
  `AGENT_INVALID_OPTIONS`.

## Build and Test

Use GnuCOBOL 2.0 or later and Python 3.10 or later:

```sh
python language/cobol/run-tests.py
```

Set `COBC` or pass `--compiler /path/to/cobc` when the compiler is not on PATH.
The driver builds one combined COBOL source per suite to avoid an old
GnuCOBOL multi-file code-generation issue. Generated files stay in
`language/cobol/build/`. Python only generates and launches native tests; it is not
required by a compiled Core consumer.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for COBOL.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [batch-exception-review](https://github.com/axisvela/praxo-core/tree/main/language/cobol/Tutorial/batch-exception-review) | This tutorial reuses the existing [`language/cobol/examples/batch-exception-review`](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples/batch-exception-rev... |
| [budget-review](https://github.com/axisvela/praxo-core/tree/main/language/cobol/Tutorial/budget-review) | Flags fixed budget variances and milestone mismatches. No audit conclusion or official determination. |
| [legacy-migration](https://github.com/axisvela/praxo-core/tree/main/language/cobol/Tutorial/legacy-migration) | Inventories three fixed modules and reports activation and batch counts. No code conversion or production migration. |
| [medical-coding](https://github.com/axisvela/praxo-core/tree/main/language/cobol/Tutorial/medical-coding) | Checks three fixed records for completeness and drafts review-only codes. No reimbursement optimization, billing submission or clinical decision. |

Index: [language/cobol/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/cobol/Tutorial).

### Reference Applications

No accepted end-to-end reference application is recorded for this language yet. Candidate goals are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## Native API

| Program | Purpose |
| --- | --- |
| `praxo-run` | Agent loop with model, tool dispatcher, policy, and event callbacks |
| `praxo-anthropic` | Anthropic Messages adapter over a caller-supplied transport |
| `praxo-checkpoint` | Registered payload-type JSON envelopes |
| `praxo-context` | Token estimate and context compaction |
| `praxo-delegation` | Synchronous subagent request/result/task seam |
| `praxo-event` | Filter and multi-sink event delivery |
| `praxo-gemini` | Gemini `generateContent` adapter over a caller-supplied transport |
| `praxo-harmovela` | Harmovela event sink over a caller-supplied transport |
| `praxo-jsonschema` | Object/array schema validation |
| `praxo-schema-scalar` | Internal scalar schema checks |
| `praxo-schema-visit` | Internal recursive object/array checks |
| `praxo-memory` | In-memory session records and search |
| `praxo-middleware` | Call limits, tool selection, fallback, structured output, email redaction |
| `praxo-mcp` | MCP client over a caller-supplied transport |
| `praxo-openai` | OpenAI-compatible chat-completions adapter over a caller-supplied transport |
| `praxo-otel` | OTLP/HTTP OpenTelemetry span sink over a caller-supplied transport |
| `praxo-path-normalize` | Lexical path normalization |
| `praxo-pattern-check` | Bounded native `praxo-re2-portable-v1` pattern matcher |
| `praxo-plugin` | Strict manifest parsing and validation |
| `praxo-policy` | Lexical path grants |
| `praxo-sse` | Server-sent-event stream parser with truncation and half-packet rejection |
| `praxo-registry` | In-memory tool registry with register/get/list/clear |
| `praxo-registry-scoped` | Same operations with caller-owned registry state (since 0.1.2) |
| `praxo-retriever` | Document callback seam over query and limit |
| `praxo-stream` | Stream-kind constants |
| `praxo-toolcall` | JSON, XML-style, dotted-tag, and plain tool-call parsing |
| `praxo-json-parse`, `praxo-json-generate`, `praxo-json-string`, `praxo-json-quote`, `praxo-json-slice`, `praxo-utf8` | Native JSON and UTF-8 utilities |

Records are declared in `language/cobol/copy/`. The agent callback interface is:

```cobol
call "praxo-run" using px-options px-session px-prompt
    px-result px-user-data
```

`px-options` names the model, tool dispatcher, policy, and event programs.
`px-user-data` is a caller-owned 4096-byte callback context. Blank callback
status means success; model/tool statuses propagate; a nonblank policy status
denies the action. The input session is not mutated, and each run uses local
history. Zero or negative `px-max-steps` selects eight steps; a nonpositive
token budget is unlimited.

## Agent Middleware Hooks

Version `0.2.0` adds optional callback programs to `px-options`:

| Field | Callback record | Purpose |
| --- | --- | --- |
| `px-before-run-program` | `px-action`, `px-user-data`, `px-status` | First before-run hook |
| `px-before-run-program-2` | `px-action`, `px-user-data`, `px-status` | Second before-run hook |
| `px-before-tool-program` | `px-call`, `px-user-data`, `px-status` | Rewrite the tool name or input |
| `px-after-run-program` | `px-result`, `px-user-data`, `px-status` | First after-run hook |
| `px-after-run-program-2` | `px-result`, `px-user-data`, `px-status` | Second after-run hook |
| `px-allowed-tool-count`, `px-allowed-tools` | none | Final tool-name allowlist |

Before-run hooks are entered in order before `run.started`. A startup failure
runs after-run cleanup for every entered slot and returns without a run event.
`px-before-tool-program` may rewrite `px-tool-name` and `px-tool-input`; the
final name is checked against `px-allowed-tools`, and changed names or
arguments are reauthorized before the tool call. After-run hooks run in entry
order. A cleanup failure does not hide the original run error, and a cleanup
failure after success fails the run closed. After-run hooks receive the current
result record and should treat it as read-only; report cleanup failure through
the status parameter. Blank program names skip the hook, and an empty allowlist
permits every tool. These are synchronous callback programs, not concurrent
middleware.

## Cancellation

Set `px-cancel-program` to a callback that returns a nonblank status when the
run should stop. The agent checks it before model work and before and after each
tool call. A cancellation stops later effects, sets `AGENT_CANCELLED`, runs
after-run cleanup, and emits `run.failed`. Model responses already produced are
not used after cancellation. This does not interrupt an already blocked model
or tool callback. Configure connection and response timeouts in the transport,
and enforce the review job's total deadline and exception budget outside Core.
SSE notifications do not make the transport asynchronous.

## Streaming and SSE

Set `px-stream-program` to receive `px-stream-part` records. The agent emits a
`values` part before the step loop and a `messages` part before completing a
final answer. A nonblank stream callback status aborts the run, runs after-run
cleanup, and emits `run.failed` instead of `run.completed`.

`praxo-sse` parses OpenAI-compatible server-sent-event text. It requires a
`data: [DONE]` marker or a non-null `finish_reason`; otherwise it returns the
local `MODEL_STREAM` status. Malformed data packets, including half packets,
also return `MODEL_STREAM` rather than being ignored.

## Model Adapters

The model adapters use caller-supplied transport programs; this Core has no
bundled HTTP client or socket wrapper. The native JSON utilities parse and
generate the wire payloads.

### OpenAI-Compatible

`praxo-openai` posts an OpenAI-compatible chat-completions request to
`{base-url}/chat/completions` through `px-provider-transport-program` using
`provider-call.cpy` and `provider-options.cpy`. It maps text messages, an
optional raw tools array, and max tokens; it parses text content, tool calls, and
prompt/completion token usage. A non-2xx response returns `PROVIDER_HTTP`;
malformed JSON returns `PROVIDER_JSON`.

Assistant tool-call history is carried per message through
`px-message-tool-count` and `px-message-tools` in `history.cpy` (up to 8 calls
per message) and emitted as OpenAI `tool_calls` entries. Limitation: tool
declarations still arrive only through the dedicated options record.

Set `px-provider-stream` to `1` and name a `px-provider-delta-program` to use
the streaming path. The adapter adds `"stream": true`, calls `praxo-sse` over
the transport response, reassembles content, fragmented tool calls, usage, and
`finish_reason`, and invokes the delta program for each text delta. The
transport still returns the complete SSE body; true incremental network reads
depend on the caller's transport program. `px-sse-finish-reason` is available
but the Core `px-response` type has no finish-reason field.

### Anthropic Messages

`praxo-anthropic` posts to `{base-url}/messages` through
`px-anthropic-transport-program` using `anthropic-options.cpy` and
`anthropic-call.cpy`. System messages are collected into the `system` field;
user and assistant messages map to `messages`; tools are passed through as raw
Anthropic tool declarations; `auto`, `any`, a raw `tool_choice` object, or a
tool name are supported. The adapter parses text and `tool_use` content blocks
and `input_tokens`/`output_tokens` usage. Set `px-anthropic-stream` for SSE
streaming through `px-anthropic-sse`; `px-anthropic-version` defaults to
`2023-06-01`.

Limitations: tool declarations and assistant tool-call history are not taken
from the Core model callback. Streaming is not implemented.

### Gemini generateContent

`praxo-gemini` posts to `{base-url}/models/{model}:generateContent` through
`px-gemini-transport-program` using `gemini-options.cpy` and `gemini-call.cpy`.
System messages become `systemInstruction`; `assistant` maps to the Gemini
`model` role; tools are passed through as raw Gemini declarations. `auto`,
`none`, `any`, or a raw `toolConfig` object are supported. The adapter parses
text and `functionCall` parts plus `promptTokenCount`/`candidatesTokenCount`
usage. Function-call identifiers are local deterministic values because Gemini
does not return an id.

Limitations: tool declarations and assistant tool-call history are not taken
from the Core model callback. Streaming and candidate selection policies are not
implemented.

## KELIVELA Sandbox Adapter

`praxo-kelivela` maps a KELIVELA sandbox to the Core tool operations with
`fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute`. It uses
`kelivela.cpy`, `kelivela-call.cpy`, and a caller-supplied transport program;
no HTTP client is bundled.

```cobol
copy "kelivela.cpy".
move "https://kelivela.example.com" to px-kelivela-endpoint
move token to px-kelivela-token
move "reference" to px-kelivela-template-id
move "1" to px-kelivela-template-version
move "my-transport" to px-kelivela-transport-program
move "OPEN" to px-kelivela-operation
move "run-123" to px-kelivela-idempotency-key
call "praxo-kelivela" using px-kelivela-options px-kelivela-result
    px-status
```

`ATTACH`, `READ`, `WRITE`, `LIST`, `DELETE`, `EXECUTE`, and `CLOSE` use the same
options record. Configure `px-kelivela-cleanup` as `destroy` (default) or
`detach`; `CLOSE` waits for confirmed destruction only for `destroy`. The
adapter validates endpoint scheme, token, template, TTL, and cleanup mode, and
does not prove isolation or live-provider compatibility.

## OpenTelemetry Sink

`praxo-otel` maps one Core event to an OTLP/HTTP JSON span and posts it to the
required endpoint through `px-otel-transport-program` using `otel.cpy`,
`otel-event.cpy`, and `otel-call.cpy`. Trace and span identifiers are
deterministic hexadecimal strings (32 and 16 characters). Event data is excluded
by default; `px-otel-allowed-keys` adds `praxo.event.data.<key>` string
attributes. A 2xx status succeeds; any other status returns `OTEL_HTTP` and
stores a response body bounded to 512 bytes. A blank endpoint returns
`OTEL_URL`.

Limitations: no OpenTelemetry SDK, sampler, collector, batching, retry, or
delivery guarantee. Event data values are not redacted when allowlisted.

## Retriever

`praxo-retriever` validates a query/limit request, then calls a caller-supplied
retriever program using `retriever.cpy`. Documents carry id, content, optional
metadata JSON, and an optional score. A negative limit or blank callback returns
`RETRIEVER_INVALID`; callback statuses propagate. The seam does not define an
embedding model, vector store, ranking service, or search-quality claim.

## Synchronous Delegation

`praxo-delegation` runs a caller-supplied subagent program synchronously using
`delegation.cpy`. A valid request needs a parent session id and agent id;
otherwise it returns `SUBAGENT_INVALID`. The task starts in `running`, then
becomes `completed` or `failed`. A runner status is preserved in the task error
field, so callers can distinguish provider or policy failures. There is no
asynchronous manager, queue, wait, update, or cancel operation. No legacy
ungoverned `SubagentManager` public symbol is exposed; `praxo-delegation` remains
the synchronous helper seam, and governed delegation is available through
`praxo-contract04-delegation`.

## Batch Tool Dispatch

Set `px-tool-batch-program` and `px-max-parallel-tools` to dispatch one model
response's tool calls through a caller-provided batch program using
`tool-batch.cpy`. The agent authorizes and emits `tool.call` for each final
call, passes the configured parallelism, and accepts results only in the same
call-id order. The batch program is responsible for any concurrent execution;
the native COBOL test verifies the limit and ordered results, not OS threads.
Leave the batch program blank to use the single `px-tool-program` path.

## Scoped Registry Consumption

Version `0.1.2` adds `praxo-registry-scoped` and `registry-state.cpy`. Initialize
one state record for each independent registry; keep it alive during callbacks.
The original two-parameter `praxo-registry` remains compatible and retains a
shared process-local registry. Use the scoped entry point for independent agents.

```cobol
copy "registry-state.cpy".
copy "registry.cpy".
```

```cobol
initialize px-registry-state px-registry-request
move "register" to px-reg-op
move "echo" to px-reg-name
move 4 to px-reg-name-length
move "my-echo" to px-reg-program
move 7 to px-reg-program-length
call "praxo-registry-scoped" using px-registry-state
    px-registry-request px-registry-result
```

Check `px-reg-error` after every call. `get` returns the registered callback
program; `list` returns sorted metadata for model/tool discovery. Blank names
and program fields remain accepted for compatibility with the original metadata
registry; dispatchers must reject an empty callback program before invocation.
The registry is not a model adapter or authorization boundary.

`tests/registry-agent.cob` is an executable consumer fixture over the actual
`praxo-run`: a model callback lists tools, a dispatcher looks up the program,
and two agents using the same tool name reach different callbacks through two
independent state records. It also verifies policy denial and missing tools
produce no tool effects. Its state pointer in `px-user-data` is process-local,
not serializable or safe to accept from an untrusted caller. The standard test
driver runs this fixture alongside `tests/registry.cob` capacity/isolation tests.
This is deterministic native integration evidence, not production validation.

## Scope and Limits

The agent API is wire-shaped but not a full Go model surface: it carries text
messages, per-message assistant tool-call history (up to 8 calls per message,
populated by both the native agent and candidate runner), and callback events.
Tool declarations are still supplied to model adapters through their own options
records. Provider adapters are transport seams, not
bundled HTTP clients. Stream parts are synchronous callback notifications, and
the SSE parser consumes text; there is no HTTP/provider client. Cancellation is
cooperative through `px-cancel-program`, not thread interruption. Batch tool
concurrency is caller-provided; the agent does not create OS threads. The OTel,
retriever, and delegation adapters are local seams over caller-supplied
transports or callbacks; they add no collector, vector store, durable worker, or
concurrency guarantee.

JSON inputs are limited to 32768 bytes, 512 nodes, and 64 nested containers.
Strings preserve trailing spaces and embedded NUL bytes. Invalid UTF-8, lone
surrogates, malformed numbers, and trailing data are rejected. Duplicate object
keys are retained; lookup uses the last value. Generated JSON is limited to
16384 bytes. JSON utilities return local `JSON_INVALID` and `JSON_CAPACITY`
statuses, not new wire error codes.

Checkpoint allowlists wrap JSON values only; they do not instantiate arbitrary
native types. Plugin parsing validates the top-level and entrypoint field sets,
required launch targets, protocol, isolation, capabilities (including
non-adjacent duplicates), and basic identity/version syntax. It does not yet
execute plugins, verify signatures, or fully validate permissions, limits,
health, SBOM, and signature contents.

Schema validation covers the vector-defined object, array, string, number,
integer, boolean, enum, length, pattern, and numeric-bound behavior, and rejects
malformed schema shapes with local `SCHEMA_INVALID`. Numeric bounds use finite
floating-point conversion, so very large integers are not arbitrary precision.
Patterns enforce the documented `praxo-re2-portable-v1` profile (see
`spec/wire/jsonschema.json`): Unicode literals and character classes/ranges,
single-line `.` for one Unicode code point except newline, whole-text `^`/`$`
anchors, grouping (including `(?:...)`) and alternation, greedy and lazy
quantifiers up to 1000 repeats, ASCII `\d \w \s \D \W \S` classes, ASCII word
boundaries `\b`/`\B`, and `\n \r \t \f \xHH` escapes. Matching is unanchored
search unless the pattern supplies anchors, and pattern/text inputs remain
limited to 4096/8192 bytes. Structural guards reject quantified groups that can
match empty, ambiguous quantified alternations, nested overlapping variable
quantifiers, more than three overlapping variable quantifiers in a sequence
segment without a disjoint separator, and group nesting of 32 or more levels. Lookaround,
backreferences, numeric escapes, inline flags, named groups, POSIX classes,
`\p`/`\P`, `\A`/`\z`, possessive quantifiers, host escapes, unbalanced
delimiters, empty classes, and malformed or over-limit quantifiers return
`SCHEMA_PATTERN_UNSUPPORTED` instead of accepting data.

Path policy is lexical normalization, not OS confinement. It rejects UNC,
drive-relative, and traversal-outside-root paths in the exercised cases but
does not resolve symlinks, reparse points, filesystem case rules, or races. Do
not use it as a sandbox. Email redaction covers only email addresses, not other
PII classes. Memory search uses ASCII case folding and lexical ordering of
canonical UTC timestamps. The tool registry stores up to 32 entries, replaces
duplicate names, and lists entries sorted by name; it has no concurrency
semantics.

## Gates

`api/0.7.0.txt` inventories public copybook records, module program IDs,
and linkage parameters. `api-snapshot.py --check` runs in the test driver;
regenerate intentionally with `--update`. Tooling tests check fixture
determinism, assertion polarity, snapshot sensitivity, and the middleware,
cancellation, streaming, SSE, and batch-dispatch declarations. The
`cobol-conformance` CI job runs all of these plus the native agent, behavior,
SSE, JSON, contract, model-adapter, telemetry, retriever, and delegation
programs.

`cobol/v0.19.0` is the source tag. `api/0.15.0.txt` and earlier remain immutable
previous declaration snapshots; `api/0.16.0.txt` adds per-message assistant
tool-call history fields to `history.cpy`. `api/0.1.1.txt`, `api/0.1.2.txt`, and
`api/0.2.0.txt` remain immutable previous declaration snapshots;
`api/0.4.0.txt` adds the cancellation, stream, SSE, and batch records;
`api/0.5.0.txt` adds the MCP, Harmovela, and OpenAI-compatible records;
`api/0.7.0.txt` adds the Anthropic, Gemini, OTel, retriever, and delegation
records; `api/0.11.0.txt` adds the governed execution surface, including the
effective-call record, model-middleware and tool-observation records, and the
execution-outcome and metric-label helpers. `spec/parity/cobol.md` records
partial surfaces. The Core sources are MIT-licensed; GnuCOBOL and its runtime are
separately licensed external toolchain dependencies.
## Process Host ABI Check

The optional C process host must be compiled for the same architecture as
GnuCOBOL. Do not link the Win32 compiler against the Win64 C build directory.
The integration check compiles the required C sources with GCC bundled beside
`cobc`, then statically links them into the COBOL test:

```powershell
python language/cobol/tests/run_plugin_process.py --compiler D:\dev\gnucobol\bin\cobc.exe
```

On Linux, use `python3 language/cobol/tests/run_plugin_process.py` with matching
`cobc` and GCC on PATH. This verifies the C `*_simple` ABI from COBOL, not a new
native COBOL supervision API. The test passes an opaque pointer by value and
passes its address only when starting the host. Python is a test dependency.
It covers echo, permission denial, a successful call after denial, and cleanup
of a null host pointer. The C objects are isolated under `build/plugin-process`
and do not replace the independently built Win64 C Core library.


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/cobol/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/cobol/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/cobol/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/cobol/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/cobol/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/cobol/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/cobol/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: Source
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-cobol) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

