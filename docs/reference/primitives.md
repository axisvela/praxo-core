# PRAXO-CORE Primitives

| Package | Contract | Typical adapter |
| --- | --- | --- |
| `pkg/model` | `Model.Generate`, `Provider.Chat/ChatStream`, `ModelRouter`, `ChatModel`, `CacheHint`, `ProviderProfile` | PRAXOVELA provider router |
| `pkg/agent` | `Agent.Run`, `Options`, `New`, compatibility aliases | PRAXOVELA agent loop |
| `pkg/agent/context` | budgets, compaction, summarization, offload, `AGENTS.md` | PRAXOVELA context management |
| `pkg/agent/delegation` | shared `Subagent*` DTOs and modes | framework delegation seams |
| `pkg/agent/governeddelegation` | public governed delegation engine (`Node`, `Manager`, `Handle`, `Limits`) | PRAXOVELA subagents |
| `pkg/correlation` | proposed 0.5.0 execution correlation profile reference | host correlation wiring |
| `pkg/agent/evaluation` | `Rubric`, `Evaluator`, `RubricMiddleware` | PRAXOVELA evaluation |
| `pkg/agent/hitl` | `InterruptDecision` and handlers | PRAXOVELA approvals |
| `pkg/agent/middleware` | call limits, fallback, PII, structured output, tool selection | PRAXOVELA middleware |
| `pkg/agent/stream` | typed `StreamPart` projections | PRAXOVELA streaming |
| `pkg/agent/types` | shared run-state contracts | framework consumers |
| `pkg/checkpoint` | `Checkpoint`, `Store.Save/Load/List`, recovery report | PRAXOVELA checkpoint store |
| `pkg/httpclient` | retry-capable HTTP transport with auth, tracing, and decoding | PRAXOVELA adapters |
| `pkg/tool` | `Tool`, `Registry`, `SpecProvider`, `Middleware`, `Retry`, `Gateway` | product tool gateway |
| `pkg/memory` | `Store.Put/Search`, `MemoryStore`, `ContextAssembler`, `RemoteStore` | Mnemovela |
| `pkg/event` | `Sink.Emit`, `MultiSink`, `FilterSink`, `PublisherSink` | Harmovela / product event store |
| `pkg/policy` | `Hook.Authorize`, `PathChecker` read/write containment | AEGIVELA / product policy engine |
| `pkg/sandbox` | `Sandbox.Run`, optional `Interpreter.Eval` | product sandbox |
| `pkg/scheduler` | `Scheduler.Add/Remove/List`; cron engine extracted from PRAXOVELA | PRAXOVELA durable scheduler |
| `pkg/toolcall` | `ParseToolCall`, `StripToolCallMarkup`, `ParseInputJSON` | model-output parsing |
| `pkg/tool/jsonschema` | Minimal JSON Schema subset validation | tool input/output validation; not a full validator |
| `pkg/flow` | `Runnable`, `Chain`, `Parallel` | prompt/agent composition |
| `pkg/prompt` | `Template`, `ChatTemplate` | prompt assembly |
| `pkg/retriever` | `Document`, `Retriever` | Mnemovela/GNOSIVELA retrieval |
| `pkg/formatter` | code formatter registry | PRAXOVELA formatting tools |
| `pkg/vfs` | `Backend`, confined local backend, filesystem tools | PRAXOVELA file tools |
| `pkg/plugin` | manifest v1, contract kinds, `Host.Invoke`, `Lifecycle`, `AdapterRegistry` | PRAXOVELA runtime plugin plane |
| `pkg/plugin/host/process` | process host, platform supervisors, JSON-Lines envelopes | PRAXOVELA process plugins |
| `pkg/plugin/host/wasm` | WASM host over wazero | PRAXOVELA WASM plugins |
| `pkg/plugin/bridge` | `Host` to `tool`/`model`/`policy`/`memory`/`sandbox` adapters | framework consumers |
| `pkg/plugin/tck` | lifecycle, registry, and host conformance assertions | host/provider implementers |

`pkg/toolcall` holds model-output tool-call parsing. `pkg/output`,
`pkg/format`, and `pkg/tool/schema` are deprecated aliases removed in `1.0.0`;
new code should import `pkg/toolcall`, `pkg/formatter`, and
`pkg/tool/jsonschema`.

`pkg/tool/jsonschema` supports `type` (object, array, string, number, integer,
boolean), `properties`, `required`, `items`, `enum`, `minLength`, `maxLength`,
`minimum`, `maximum`, `pattern` (Go/RE2), and `description`. It ignores
unsupported keywords such as `$ref`, `allOf`, `anyOf`, `oneOf`, `not`,
`additionalProperties`, and `format`; a `minimum` or `maximum` of zero is treated
as unset. Use a full JSON Schema library when those keywords are required.
Python, TypeScript, Java, Rust, C#, C++, Swift, Dart, Elixir, Ruby, OCaml,
Perl, C, Erlang, Haskell, Julia, PHP, R, Objective-C, MATLAB, Octave, Delphi,
Fortran, PowerShell, and COBOL enforce the documented stricter
`praxo-re2-portable-v1` pattern profile and reject unsupported syntax
explicitly; see [`spec/wire/jsonschema.json`](https://github.com/axisvela/praxo-core/blob/main/spec/wire/jsonschema.json).
Go/RE2 and Rust's `regex` crate run in linear time; the other implementations
additionally reject nested overlapping variable quantifiers, nullable or
ambiguous quantified groups, more than three overlapping variable quantifiers
in a sequence segment without a mandatory disjoint separator, and group nesting
deeper than 32 before invoking their matcher. Pattern and input length limits
remain the caller's responsibility on backtracking engines.
`enum` applies without `type` and compares JSON null, arrays, objects, and
numbers with JSON-aware equality.

## JSON Schema subset boundaries

The shared validator covers tool input/output validation only, not general JSON
Schema. The shared vectors (`spec/vectors/jsonschema.json`) and the descriptive
inventory (`spec/wire/jsonschema.json`) are the contract boundary:

- Supported keywords are `type`, `properties`, `required`, `items`, `enum`,
  `minLength`, `maxLength`, `minimum`, `maximum`, `pattern`, and `description`.
- `$ref`, `allOf`, `anyOf`, `oneOf`, `not`, `additionalProperties`, `format`, and
  unknown keywords are ignored: they are neither enforced nor rejected. An
  ignored keyword does not prove the corresponding constraint. Callers that
  need them must use a full JSON Schema library.
- `type` accepts `object`, `array`, `string`, `number`, `integer`, `boolean`, and
  untyped `enum` membership. A typed schema rejects JSON null; `integer` rejects
  fractional numbers. `minLength`/`maxLength` count Unicode code points.
- A `minimum` or `maximum` of zero is treated as unset in the Go reference
  behavior; callers that require a zero bound must enforce it separately or use
  a full validator. This quirk is preserved by the shared vectors rather than
  silently tightened.
- Rejection classification is explicit: invalid schema shape (wrong JSON node
  type, malformed keyword type, excessive schema nesting, or an invalid
  portable pattern) is a schema error raised before data evaluation;
  data-mismatch results return validation error paths; they are not the same
  as an ignored keyword and are not shared wire error codes.
  `praxo-re2-portable-v1` rejections (lookaround, backreferences, numeric
  escapes, inline flags/named groups, possessive quantifiers, repeat counts
  above 1000, POSIX/Unicode property classes, host-specific escapes, quantified
  empty/overlapping groups, more than three overlapping variable quantifiers in
  a sequence segment without a mandatory disjoint separator, or group nesting
  above 32) are explicit schema rejections, not a non-match. Pattern and input
  length limits remain caller-owned on backtracking engines.

MATLAB and GNU Octave share the same implementation surface and portable pattern
profile. GNU Octave is the locally verified runtime; native MATLAB remains
unverified, so Octave results do not establish MATLAB runtime acceptance. Their
shared validator bounds pattern and pattern input to 4096 UTF-8 bytes, reports
schema-shape and pattern failures with the native `praxo:schema` identifier, and
does not claim full JSON Schema or RE2 behavior.

`pkg/memory.MemoryStore` copies `Record.Metadata` on `Put` and `Search`. It
recursively isolates `map[string]any`, `[]any`, `map[string]string`, `[]string`,
and `[]byte`; other mutable value types are retained as supplied, so callers
must avoid sharing them across goroutines or mutating them after storing.

See [Plugin authoring](../guides/plugins.md) for Manifest v1, the process/WASM
host protocol, and the conformance kit.

## Language-Neutral Contracts

The Go declarations in `pkg/...` are the reference surface. The normative
contract for all Core implementations lives in `spec/`:

- `spec/wire/` freezes JSON field names, events, errors, and plugin envelopes.
- `spec/vectors/` defines the observable behavior every Core implementation must reproduce.
- `spec/parity.md` maps each Go symbol to its Python, TypeScript, and Java
  counterpart.

Wire names keep their existing casing, including `image_url` in
`model.ContentBlock` and camelCase identifiers such as `runId`. The source APIs
are idiomatic per language but map one-to-one. See
[Multilingual Core design](../contributing/core-design.md).

## Tool Contract

A tool has a name, description, and `Invoke(ctx, args)`. Tool specs are exposed
to the model through the registry. Arguments are JSON-compatible maps.

## Memory Contract

Memory is typed by frame: event, decision, experience, procedure, workspace
state, constraint, intention. The framework does not dictate retention or
admission; adapters do.

`memory.Store` is a storage and retrieval interface, not automatic prompt
injection. Supplying a store does not make an agent recall records. Go requires
`agent.Options.Recall`; the other Core SDKs currently expose memory stores and
`MemoryFiles`/`AGENTS.md` loading but do not auto-recall. When recall is enabled,
records are rendered as untrusted historical data with frame/source labels and
must not become system instructions. Adding recall to another SDK requires the
same boundary and a two-run negative regression.

## Event Contract

Events are lifecycle facts, not logs. Consumers may publish them to Harmovela
or persist them in a product event store.

## Policy Contract

Every model generation and tool invocation can be authorized. Denial fails
closed. The framework does not implement policy; it enforces the hook result.

## Scheduler Contract

The framework defines schedules. A runtime owns durable firing and execution.
The scheduling contract is intentionally separate from the agent loop.
