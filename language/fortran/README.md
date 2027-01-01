# PRAXO-CORE Fortran Framework Implementation

PRAXO-CORE is an embeddable, MIT-licensed agent framework. This package is its
native Fortran 2008 Core: an in-process agent loop with tools, policy,
middleware, events, checkpoints, and human-in-the-loop decisions, implemented in
Fortran rather than bridged to another runtime.

Use it when an existing Fortran application needs a governed model/tool loop
without adding a Python or Go sidecar. It is not an HTTP user agent, crawler,
hosted agent service, or model provider.

Current source version is `0.25.0` with pushed source tag `fortran/v0.25.0` (source
tag pushed to origin; this implementation is source-only and no registry package
is published for it). The primary declared `SPEC_VERSION` constant (`PRAXO_SPEC_VERSION` in
`praxo_types`) is `0.4.0`, and `PRAXO_SDK_VERSION` is `0.23.0`. Version `0.6.0`
added cancellation, stream callbacks, a native SSE parser, and caller-provided
batch tool dispatch. Version `0.4.0` replaced the bounded ASCII matcher with
upstream RE2 through a small C ABI library. The agent loop, JSON, policy,
middleware, and human-in-the-loop interrupt decisions remain Fortran. All 65
normative vectors across eleven groups and native regressions pass locally.
Source tags do not imply package-registry publication.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Fortran, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## SPEC 0.4.0 Governance, Portable Configuration, and Delegation

Version `0.23.0` adds native SPEC `0.4.0` contract support on the public `run_agent`
path (`praxo_contract04_*` modules):

- Governance: `run_agent` re-authorizes tool calls after `before_tool` middleware
  and after HITL decisions (`approve`/`edit`), preserves approval argument
  integrity (mutation of approved arguments fails closed), and surfaces policy
  backend failures (`POLICY_ERROR`/`AGENT_POLICY_DENIED`) without executing tools.
  All 11 `scope: "common"` vectors in `spec/contract-0.4.0/governance.json` run on
  real `run_agent` loops with real tool dispatch; the Go-only `scope: "seam"`
  `on-tool-call` vector is explicitly skipped with a recorded reason.
- Portable configuration and MCP: strict JSON parsing (duplicate keys, exact
  integer bounds, non-finite and overflowing floats rejected), schema and
  semantic validation, preflight binding/extension resolution before opening
  transports, host-bound MCP planning (`mcpServers` declared servers do not grant
  implicit tool authority or policy), owned/borrowed resource lifetime tracking,
  rollback cleanup that preserves the primary failure code, pinned revision
  hashes, and version promotion via `contract04_promote_version` for 0.4.0 assembly.
  The legacy 0.3.0 loader entry `contract04_legacy_030_load` accepts `0.3.0`
  documents and rejects `0.4.0` documents.
- Governed delegation: root-owned depth and budget ledgers (`childRuns`,
  `modelCalls`, `toolCalls`), admission before queuing charged once, reservation
  reserve/dispatch/release/cancel boundaries, private reservation tool
  snapshots, inherited mandatory parent policies (child allow policies cannot
  override parent denial), frozen child scope intersected with parent delegable
  scope and host ceiling (later host registry changes do not widen it), shared
  parent/descendant budgets, descendant cancellation, and non-refunded failed
  calls. All 17 `delegation.json` traces replay on native boundaries, and real
  child/descendant `run_agent` runs execute through `contract04_delegation_launch_agent`
  with shared budget and policy gates. No legacy ungoverned `SubagentManager`
  public symbol is exposed; the synchronous `subagent_run` helper seam remains
  as documented, and governed delegation is available through the
  `praxo_contract04_delegation*` modules.

Native entry points and limits for 0.4.0:

- Native suites (all run by `python language/fortran/run-tests.py` on CI):
  `tests/spec04.f90` (`spec04-tests`, 11 governance vectors, 40 manifest cases,
  8 configuration scenarios, lifecycle/strictness, 17 delegation traces, and
  real-Agent delegation checks). CI also runs the packaged-artifact consumer
  `python3 language/fortran/tests/run_spec04_artifact_consumer.py`, which stages
  the canonical mirror with `scripts.discovery.sync_language_mirrors.build_mirror`,
  builds and runs native executables from the staged package, verifies omission
  negative controls (`omit-delegation`, `omit-config`), and restores.
- Local zero-`.exe` verification (shared `.dll` + ctypes, `-Werror` clean):
  `python language/fortran/tests/run_spec04_local_noexe.py` and
  `python language/fortran/tests/run_spec04_artifact_consumer.py --no-exe`, plus
  full base regression `python language/fortran/tests/run_regression_local_noexe.py`.
- **Documented serial admission and task execution**: the delegation manager
  serializes admission and executes queued child/descendant Agent tasks
  deterministically in submission order on the calling thread when resumed (or
  immediately on non-paused launch). It does not claim an internal multithreaded
  worker pool; deterministic capacity tests assert exact admitted/refused counts
  under pause and resume. Fortran parallel user code remains the caller's
  responsibility (serialized access to a shared manager).
- MCP transports are `host-bound` via host planner callbacks; inline stdio
  `command` fields are rejected by schema. MCP discovery alone grants no tool
  authority without tool bindings, scope, policy, and approval.

PRAXO-CORE (also written praxocore) provides an embeddable, MIT-licensed agent framework for Fortran, with tool calling, policy hooks, human-in-the-loop approval, checkpoints, and execution events. Use the language-specific scope and verification evidence below; a package listing does not establish Go feature parity or production readiness.

## Harmovela Event Sink

```fortran
use praxo_harmovela, only: harmovela_sink
type(harmovela_sink) :: sink
type(event) :: item

sink%base_url = 'http://127.0.0.1:8790/aep/api'
sink%source = 'praxo-core'
sink%spec_version = '0.2'
sink%transport => my_transport
sink%clock => my_clock
item = event('tool.call', 's1', 'run-1', 'echo', '{"text":"hi"}')
call sink%emit(item)
if (sink%failed()) print *, sink%error_message
```

`emit` posts to `{baseURL}/events` through the injected
`harmovela_transport` with `application/json` and the documented
`spec_version`, `id`, `type`, `source`, `created_at`, and merged `payload`
envelope. Event `tool_name` and `arguments` are published as `name` and
`arguments`, alongside `session_id` and `run_id` when present. Inject
`harmovela_clock` for deterministic epochs. A 2xx status clears the sink error;
any other status sets `error_code` to `HARMOVELA_HTTP` and `error_message` to a
bounded message containing the status and response body.

The sink adds no authentication, retries, buffering, ordering, or
exactly-once-delivery guarantee. Apply caller-side filtering because event data
may contain sensitive content, and use HTTPS for remote endpoints.

## Build and Test

Use GNU Fortran, a C++17 compiler, CMake 3.22+, Ninja, Git, and Python 3.10+:

```sh
python language/fortran/run-tests.py
```

Examples that use schema validation can build just the pinned RE2 bridge with
`python language/fortran/run-tests.py --re2-only`, then run their `run.py`.

See [SETUP.md](SETUP.md) for the recorded environment, configuration, test
commands, and local results.

Set `FC` or pass `--compiler /path/to/gfortran` if needed. The driver compiles
with Fortran 2008 mode, warnings as errors, and runtime checks. Generated
modules and executables are confined to `language/fortran/build/`.

Set `CXX` or pass `--cxx /path/to/g++` to select the C++ compiler. The driver
prefers a `g++` next to the Fortran compiler when available, avoiding mixed
toolchain runtimes. The first build downloads pinned RE2 and Abseil revisions
from their official repositories; subsequent builds reuse those source trees.
For offline builds, prepopulate the sources or configure CMake's
`FETCHCONTENT_SOURCE_DIR_ABSEIL` / `FETCHCONTENT_SOURCE_DIR_RE2` overrides with
the reviewed revisions. Downloads and build failures are fatal; there is no
silent fallback to the old matcher or to Python/Go regex.

The driver builds/tests/installs `praxo_re2` under `build/re2-install` and links
the Fortran suites against that installed library. Consumers must link
`-L<prefix>/lib -lpraxo_re2` and provide the shared library and compatible C++
runtime at execution time. Windows requires `<prefix>/bin` on the DLL search
path; Unix consumers need a loader path or rpath for `<prefix>/lib`.
Redistributed bridge binaries must include the installed upstream licenses;
see [native dependencies](native/DEPENDENCIES.md). These new native deployment
requirements are the reason for the pre-1.0 minor change to `0.4.0`; `0.6.0`
is an additive agent-lifecycle release.

Python is only a build/test dependency. `conformance.py` translates the declared
JSON fixtures into Fortran test inputs and assertions; every behavior under test
runs in the compiled Fortran Core implementation. The generator verifies the complete vector
group inventory and rejects unknown operations rather than silently skipping
them. Python is not required by a compiled Core consumer.

## Tutorials and Reference Applications

Language-specific scenario tutorials and reference applications for Fortran.

### Scenario Tutorials

| Tutorial | What it shows |
| --- | --- |
| [dispatch-review](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/dispatch-review) | Simulates a fixed charge/discharge schedule and checks limits outside the agent. No grid command. |
| [eda-placement](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/eda-placement) | Explores a fixed placement grid and reports stated proxy values. No foundry-valid layout or proven PPA optimization. |
| [fire-spread](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/fire-spread) | Replays fixed fuel/weather cells and reports a modeled spread. No operational warning or firebreak dispatch. |
| [leak-localization](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/leak-localization) | Ranks fixed pressure drops and drafts a review-only inspection. No valve isolation or field dispatch. |
| [mesh-review](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/mesh-review) | Compares a fixed mesh descriptor against stated constraints and drafts an assessment. No manufacturability or mechanical certification. |
| [mining-slope](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/mining-slope) | Computes fixed displacement indicators and drafts a review alert. No collapse prediction or vehicle dispatch. |
| [ocean-routing](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/ocean-routing) | Compares fixed route and weather costs and drafts a route. No navigation, fuel-savings or CII compliance claim. |
| [pollution-tracing](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/pollution-tracing) | Compares fixed sensor readings and drafts two investigation hypotheses. No causal or enforcement finding. |
| [simulation-metrics](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/simulation-metrics) | A scoped numerical tutorial over the native MIT Fortran Core. It computes fixed simulation metrics through a native tool, then lets a deterministic model package the computed nu... |
| [weather-anomaly](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial/weather-anomaly) | Computes fixed temperature anomalies and drafts a review-only notice. No operational forecast or warning dispatch. |

Index: [language/fortran/Tutorial](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial).

### Reference Applications

| Application | Scope |
| --- | --- |
| [weather-simulation-review](https://github.com/axisvela/praxo-core/tree/main/language/fortran/application/weather-simulation-review) | Computes fixed forecast bias and RMSE through native Fortran tools, then drafts a review-only verification with `forecast_writes=0`. Direct forecast publication is denied. No operational numerical weather prediction, calibration, warning, or publication. |

Run: `python language/fortran/application/weather-simulation-review/run.py`.
Reference-app acceptance and limits are tracked in the [Reference Application Portfolio](https://axisvela.github.io/praxo-core/project/planning/roadmap/#reference-application-portfolio).

Planning context: [Tutorial Plan](https://axisvela.github.io/praxo-core/getting-started/tutorial-plan/), [100 candidate agent scenarios](https://axisvela.github.io/praxo-core/getting-started/agent-scenarios/), and [Tutorial Catalog](https://axisvela.github.io/praxo-core/getting-started/tutorial-catalog/). Chinese: [教程计划](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-plan/), [候选场景](https://axisvela.github.io/praxo-core/zh-CN/getting-started/agent-scenarios/), [教程目录](https://axisvela.github.io/praxo-core/zh-CN/getting-started/tutorial-catalog/).

## API

| Module | Surface |
| --- | --- |
| `praxo_types` | Messages, calls, requests, responses, usage, sessions, events, decisions, results, errors |
| `praxo_interfaces` | Abstract model, tool, policy, and event sink; tool registry |
| `praxo_agent` | Agent options and bounded agent loop |
| `praxo_context` | Token estimate and context compaction |
| `praxo_runtime` | Recording, filter, and multi event sinks; in-memory store |
| `praxo_unicode`, `praxo_json` | Native UTF-8, JSON parsing, encoding, traversal, and equality |
| `praxo_checkpoint` | Registered-type JSON envelopes |
| `praxo_toolcall` | JSON, XML-style, dotted-tag, and plain tool-call parsing; markup removal |
| `praxo_schema`, `praxo_pattern` | `schema`, `schema_from_json`, contract validation, and upstream RE2 UTF-8 pattern matching |
| `praxo_policy` | Lexical path grants |
| `praxo_plugin` | Strict manifest parsing and validation |
| `praxo_middleware` | Per-run limits, tool selection, fallback, structured-output repair, PII redaction |
| `praxo_stream` | Stream-kind constants and part record |

Implement the deferred interfaces in `praxo_interfaces`; see
`tests/doubles.f90` for native model, tool, and policy examples. Tool arguments
and results use JSON text. Model-provided tool arguments are parsed as JSON
objects and normalized before invocation. `praxo_json` exposes parsed documents
for consumers that need structured access.

```fortran
options%provider => provider
options%tools => tools
options%events => sink
call run_agent(options, state, 'hello', 'caller-generated-run-id', result, error)
if (error%failed()) print *, error%code
```

Callback targets must remain alive for the run. `multi_sink%add` and
`filter_sink%target` retain pointers, so their targets must outlive the sink.
The registry owns a polymorphic copy of each registered tool; pointer components
inside a user-defined tool retain the caller's lifetime obligations. Each run
has local history and does not mutate the input session or options. Sharing a
mutable model, registry, store, or sink across threads requires caller-managed
synchronization.

The caller supplies a unique run ID, which is preserved in results and events.
Zero or negative step limits select eight steps. A nonpositive token limit
disables the usage budget. Model and tool failures propagate; denied policy
actions fail before the corresponding invocation. Context compaction is checked
before each model invocation. Negative usage and counter overflow fail closed.

Optional `limits` and `selection` pointers enable per-run call limits and tool
advertising/invocation checks. Set `redact_pii` (or the legacy `redact_emails`)
to redact model-bound message content, decoded historical tool arguments, and
tool results. Built-in rules cover email, SSN, credit-card, and phone patterns.
Use `fallback_model` and `structured_model`
as native model decorators. Structured repair callbacks receive the previous
output, validation errors, and attempt number.

## OpenAI-Compatible Adapter

`praxo_openai` provides an `openai_compatible` type that extends
`model`. It maps role/content messages, assistant tool calls, tool results, and
tool declarations to the OpenAI request shape, and maps `message.content`,
`message.tool_calls` (arguments validated as a JSON object), and `usage` back to
`response`. The Fortran `response` type has no finish-reason field, so
`finish_reason` is read but not surfaced. Invalid tool arguments set
`PROVIDER_JSON`; a missing base URL or transport sets `PROVIDER_HTTP` before any
transport call.

No HTTP client is bundled. `openai_transport` is an abstract interface; callers
must supply a procedure that posts the payload and returns the response body.
Adding a transport is a separate dependency decision: a reviewed libcurl C ABI
binding (MIT-style license) or an `execute_command_line` wrapper around an
external client (process-dependent, not a library dependency) would each need
its own build, licensing, and error-mapping review. Tests inject a fake
transport and make no network calls.

`generate_stream` sets `stream: true`, parses the SSE response, reassembles
content, fragmented tool calls, usage, and `finish_reason`, and invokes the
delta callback for each text delta. `openai_chunk_transport` adds an
interruptible chunk seam: the transport receives an `openai_chunk_callback`,
pushes response chunks as they arrive for incremental delta delivery, and
returns the complete SSE body for final reassembly. Existing `openai_transport`
complete-response transports remain supported. Set `options%delta%callback` and
`options%delta%ctx` to use the agent's streaming path.

```fortran
use praxo_openai
type(openai_compatible) :: adapter
adapter%base_url = 'https://api.example/v1'
adapter%model_name = 'provider-model'
adapter%transport => my_transport
options%provider => adapter
options%delta%callback => my_delta
```

`my_transport(url, payload, api_key, error)` returns the response body as an
allocatable character string and sets `error%code` on failure.

## Anthropic and Gemini Adapters

`praxo_anthropic` and `praxo_gemini` provide transport-seam
`anthropic_compatible` and `gemini_compatible` types for the Messages and
generateContent APIs. `generate_stream` reassembles Anthropic SSE; Gemini
remains non-streaming.

```fortran
use praxo_anthropic
type(anthropic_compatible) :: claude
claude%base_url = 'https://api.anthropic.com'
claude%model_name = 'claude-sonnet-4-5'
claude%api_key = 'ak'
claude%transport => anthropic_http
```

Both adapters map tool calls, tool schemas, usage, and provider errors. Callers
supply the HTTP transport.

## KELIVELA Sandbox Adapter

`praxo_kelivela` maps a KELIVELA sandbox to the Core tool interface with
`fs.read`, `fs.write`, `fs.list`, `fs.delete`, and `fs.execute`. It uses a
caller-supplied `kelivela_transport`; no HTTP client is bundled.

```fortran
use praxo_kelivela
type(kelivela_config) :: config
type(kelivela_session) :: session
type(sdk_error) :: error

config = kelivela_config_create('https://kelivela.example.com', token, &
  'reference', '1')
config%transport => transport
call kelivela_open(config, 'run-123', session, error)
call kelivela_invoke(session, 'fs.read', '{"path":"notes.txt"}', output, error)
call kelivela_close(session, output, error)
```

`kelivela_attach` connects to an existing sandbox. Configure `cleanup` as
`destroy` (default) or `detach`; `kelivela_close` waits for confirmed
destruction only for `destroy`. The adapter validates endpoint scheme, token,
template, TTL, and cleanup mode, and does not prove isolation or live-provider
compatibility.

## Process plugin host

`plugin_process_start` / `plugin_process_invoke` / `plugin_process_stop` bind
the C process host with token authentication, health handshake, invocation
timeout, and typed call errors.
## Scope and Limits

JSON documents are limited to 262144 input bytes, 4096 value nodes, and 64 nested
containers. Strings preserve trailing spaces and embedded null bytes. Invalid
UTF-8, lone surrogates, malformed numbers, and trailing data are rejected.
Duplicate object keys are retained; lookup and equality use the last value.
Decimal equality avoids binary floating-point rounding for exponents that fit
in signed 64-bit arithmetic; larger exponent spellings compare lexically.
Numeric schema bounds use finite `real64` values. JSON utilities report local
`JSON_INVALID` and `JSON_CAPACITY` statuses; these are not new wire error codes.

Checkpoint allowlists wrap JSON data only; they do not instantiate arbitrary
native types. Envelope size is checked so successfully marshaled values can be
read under the same parser limits.

Schema patterns enforce the documented `praxo-re2-portable-v1` profile before
invoking RE2 (see
[`spec/wire/jsonschema.json`](https://github.com/axisvela/praxo-core/blob/main/spec/wire/jsonschema.json)):
Unicode literals and character classes/ranges, single-line dot, whole-text
`^`/`$` anchors, grouping and alternation, greedy and lazy quantifiers up to
1000 repeats, ASCII `\d \w \s \D \W \S` classes, ASCII `\b`/`\B` boundaries,
and `\n \r \t \f \xHH` escapes. Unsupported syntax such as lookaround,
backreferences, inline flags, named groups, POSIX classes, `\p`/`\P`, explicit
`\A`/`\z`, possessive quantifiers, and host escapes is rejected explicitly.
Structural guards reject quantified groups that can match empty, ambiguous
quantified alternations, nested overlapping variable quantifiers, more than
three overlapping variable quantifiers in a sequence segment without a disjoint
separator, and group nesting above 32. Matching is unanchored search unless the
pattern supplies anchors, as in Go's schema validator. UTF-8 code points, not
bytes, are matched by dot; NUL bytes and trailing spaces are preserved. Patterns
are limited to 4096 bytes, subjects to 262144 bytes, and RE2's `max_mem` budget
to 8 MiB (not an OS process-memory cap). Unicode normalization and
locale-specific matching are not provided. C++ RE2 and Go regexp can differ in
syntax and Unicode table versions; this is not a claim of universal Go
equivalence.

Invalid regex syntax reports local `SCHEMA_PATTERN_UNSUPPORTED`, invalid UTF-8
reports `JSON_INVALID`, resource limits report `JSON_CAPACITY`, and unexpected
bridge errors report `SCHEMA_INVALID`. None of these failures is a successful
non-match; callers must inspect `error%failed()`.

Since `0.2.2`, malformed supported schema fields are rejected with the local
`SCHEMA_INVALID` status. Default-constructed schemas and failed parse results
also fail with that status instead of reading unallocated storage. Check both
`error%failed()` and the validation errors: an empty errors array is not a pass
when the operation failed. An explicit `{}` or `null` schema is unrestricted,
matching the Go parser; an empty enum and zero numeric bounds are treated as
unset. Invalid JSON still reports `JSON_INVALID`/`JSON_CAPACITY`. These statuses
are local to the Fortran API, not additions to the shared wire error contract.

Path policy is lexical normalization, not OS confinement. It does not resolve
symlinks, reparse points, filesystem case rules, or races. Do not use it as a
substitute for sandbox or filesystem-enforced authorization. UNC and
drive-relative paths are rejected. Plugin parsing validates declarations; it
does not execute plugins or verify signatures. Stream support provides the typed
part record (run/session IDs, kind, step, data, timestamp) and six contract kind
strings, not an asynchronous agent stream.

Memory search currently implements ASCII case folding and lexical ordering of
canonical UTC timestamps. Context estimates normalize valid JSON argument text
before estimating its byte length. Multimodal message blocks and optional Go
hooks not listed in the parity inventory are not implemented.

## Remaining Gates

`api/0.6.0.txt` inventories exported declarations, type layouts, bound
method signatures, and callback interfaces. `api-snapshot.py --check` runs as
part of the test driver; intentional changes require review and regeneration
with `--update`. It is a source declaration check, not a binary ABI guarantee.
Historical snapshots through `0.4.0` are retained. `0.6.0` adds the
cancellation, stream, SSE, and parallel-dispatch declarations.

The `fortran-conformance` CI job runs native tests, all eleven groups, tooling
tests, and the snapshot check. Passing fixtures covers the declared Core scope.
The RE2/Unicode suite also runs against the installed bridge. The parity
inventory still records JSON Schema as partial because JSON/numeric limits
and schema coverage are separate from regex support; asynchronous agent
streaming remains outside the declared Core surface; provider SSE reassembly is
available over the caller-supplied transport.

See [CHANGELOG.md](CHANGELOG.md) for per-release changes and compatibility notes.

The Core sources are original MIT-licensed code under the repository license.
GNU Fortran and its runtime are separately licensed toolchain dependencies; no
compiler or runtime binaries are vendored here.
RE2 (BSD-3-Clause) and Abseil (Apache-2.0) retain their licenses even though the
Fortran Core and original ABI bridge are MIT.


## Registry and Coding-Agent Entry

- Get started, prerequisites, and installation: [language documentation](https://axisvela.github.io/praxo-core/languages/fortran/)
- [Examples](https://github.com/axisvela/praxo-core/tree/main/language/fortran/examples): runnable language-specific examples; see each README for prerequisites and verification.
- [Scenario tutorials](https://github.com/axisvela/praxo-core/tree/main/language/fortran/Tutorial): read the scope and validation status; source is not portfolio acceptance.
- [Reference applications](https://github.com/axisvela/praxo-core/tree/main/language/fortran/application): read the scope and validation status; source is not portfolio acceptance.
- Registry introduction: [REGISTRY.md](https://github.com/axisvela/praxo-core/blob/main/language/fortran/REGISTRY.md)
- Machine-readable entry: [llms.txt](https://github.com/axisvela/praxo-core/blob/main/language/fortran/llms.txt) and [llms.md](https://github.com/axisvela/praxo-core/blob/main/language/fortran/llms.md)
- Coding-agent contract: [docs/getting-started/coding-agents.md](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)
- Registry: Source / CMake
- Community: [Language repository (examples and targeted content)](https://github.com/axisvela/praxo-core-fortran) · [X](https://x.com/axisvela) · [Weibo](https://weibo.com/u/1936025761) · [LinkedIn](https://www.linkedin.com/company/axisvela/) · [Facebook](https://www.facebook.com/profile.php?id=61596905732406) · [YouTube](https://www.youtube.com/@axisvela) · [Discord](https://discord.com/channels/1575163993767809064/1575164343148875977) · [GitHub Discussions](https://github.com/axisvela/praxo-core/discussions) · [GitHub Issues](https://github.com/axisvela/praxo-core/issues) · [Documentation](https://axisvela.github.io/praxo-core/) · [Architect](https://axisvela.architect.pub)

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

