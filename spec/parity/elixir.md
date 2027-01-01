# Elixir Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `elixir/v0.27.1` (version `0.27.1`, source tag not created yet; staged in source metadata) ships the core loop with middleware/lifecycle
authorization, cancellation, stream callbacks, a native SSE parser, bounded
parallel tools, run-scoped call limits, and the released execution contract
0.4.0 governed path. The Core passes all eleven vector groups at `SPEC_VERSION`
0.4.0, its tests, the execution-contract tests, and its public API snapshot,
which now includes the previously candidate-only governance and execution
symbols. `partial` marks a surface that covers the vector behavior and common
path but not every optional Go hook or provider adapter. Built-in provider
configuration and plugin hosts are not provided. A synchronous function can
serve as a consumer-supplied model and participate in fallback; provider state is
managed externally and exceptions are not converted to model errors. Erlang has
its own native Core loop under `language/erlang`.

Local tests, conformance, and the API snapshot passed with Elixir 1.20.4 and
Erlang/OTP 29. Toolchain and check instructions are recorded in
`language/elixir/SETUP.md`.

## Execution Contract 0.4.0

Public native entries are `Praxo.Contract04.Agent.new/2` / `run/3`,
`Praxo.Contract04.Config.load/3`, `Praxo.Contract04.Assembly.run/3` / `release/1`,
and `Praxo.Contract04.Delegation.start/2` / `run_child/6`. The historical
`Praxo.Candidate` execution engine is reused natively, without a bridge or
another language runtime. `Praxo.spec_version/0` is the public runtime binding.
`api/0.25.0.txt` inventories the new declarations. Hex remains at `0.24.0`;
no tag or registry publication is performed by this staged implementation.

- **GOV4-01**: Elixir native mapping: `Contract04.Agent.run/3`, final `Candidate.Tools` authorization; parity
- **GOV4-02**: Elixir native mapping: Immutable approval snapshots; explicit edit decisions reauthorize; parity
- **GOV4-03**: Elixir native mapping: Effective history call and result ID consistency; parity
- **CONFIG4-01**: Elixir native mapping: `Contract04.JsonStrict`, `ConfigSchema`; parity
- **CONFIG4-02**: Elixir native mapping: `Contract04.Config.load/3` exact release binding; parity
- **CONFIG4-03**: Elixir native mapping: Frozen `bound_tools` and explicit scope/policy; parity
- **CONFIG4-04**: Elixir native mapping: `Contract04.Assembly` revision pins and bounded owned cleanup; parity
- **MCP4-01**: Elixir native mapping: Host-bound-only declaration schema; parity
- **MCP4-02**: Elixir native mapping: Required resolution, present mismatch rejection, absent optional skip; parity
- **MCP4-03**: Elixir native mapping: Preflight and native stdio/HTTP ownership lifecycle; parity
- **DELEG4-01**: Elixir native mapping: Opaque parent handles, frozen child bindings, scope intersection; parity
- **DELEG4-02**: Elixir native mapping: Mandatory inherited policies and final argument authorization; parity
- **DELEG4-03**: Elixir native mapping: GenServer atomic shared root ledger; parity
- **DELEG4-04**: Elixir native mapping: Admission-before-queue and reserve/dispatch/release boundaries; parity
- **DELEG4-05**: Elixir native mapping: Root-owned immutable depth and budget reset rejection; parity
- **DELEG4-06**: Elixir native mapping: Queued cancellation, descendant propagation, concurrent admission; parity

`python language/elixir/run-tests.py` recursively compiles all `lib/**/*.ex`
to `.beam` and executes the existing custom core runner, eleven conformance
groups and `tests/run_spec04.exs`: 11 common governance vectors (one unsupported
Go-only seam skipped), 40 manifests, 8 MCP scenarios, 17 native manager traces,
8 real-Agent cases, one concurrent admission case (24 requests, 3 accepted),
9 invalid-root checks and 6 lifecycle cases. Real MCP stdio and loopback HTTP
tests cover allow/deny, reverse rollback, reaping and DELETE session teardown.
`tests/run_spec04_artifact_consumer.py` builds a Hex package and runs the full
native suites outside the checkout using only installed code and separately
supplied fixtures; omitting `Config.beam` must fail with `UndefinedFunctionError`.
Windows Elixir 1.20.4 / OTP 29 is verified; other operating systems/runtime
versions are unverified. No new `.exe` is generated.

The legacy `0.3.0` experimental loader explicitly rejects `0.4.0` documents.
Its version-specific candidate constant stays `0.3.0`. Generic
The legacy `Praxo.SubagentManager` was removed on 2026-12-30; governed `Praxo.Contract04.Delegation` remains. The following original parity table
and historical `0.3.0` section continue to describe that compatibility surface.

| Go symbol | Elixir symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo.Message` | parity | P1 |
| `model.Request` | `Praxo.Request` | parity | P1 |
| `model.Response` | `Praxo.Response` | parity | P1 |
| `model.Usage` | `Praxo.Usage` | parity | P1 |
| `tool.Tool` | `Praxo.Tool` | parity | P1 |
| `tool.Registry` | `Praxo.AgentOptions` | partial | P1 |
| `tool.SpecProvider` | `Praxo.SpecProvider` | parity | P1 |
| `event.Event` | `Praxo.Event` | parity | P1 |
| `event.Sink` | `Praxo.Sink` | parity | P1 |
| `policy.Decision` | `Praxo.Decision` | parity | P1 |
| `policy.PathChecker` | `Praxo.PathChecker` | parity | P1 |
| `memory.Store` | `Praxo.MemoryStore` | parity | P1 |
| `memory.Record` | `Praxo.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `Praxo.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `Praxo.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `Praxo.Runtime.estimate_tokens` | parity | P1 |
| `agent.Agent` | `Praxo.Agent.run_agent` | parity | P1 |
| `agent.Options` | `Praxo.AgentOptions` | parity | P1 |
| `agent.New` | `Praxo.Agent.new_agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo.StreamPart` | parity | P2 |
| `agent.StatusCancelled` | `Praxo.AgentOptions.cancellation`, `AGENT_CANCELLED` | partial | P2 |
| `agent.Options.OnStream` | `Praxo.AgentOptions.on_stream` | partial | P2 |
| `agent.Options.MaxParallelTools` | `Praxo.AgentOptions.max_parallel_tools` | partial | P2 |
| `toolcall.ParseToolCall` | `Praxo.ToolCallParser.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo.ToolCallParser.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo.ToolCallParser.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo.JsonSchema.validate` | partial | P1 |
| `plugin.ParseManifest` | `Praxo.Plugin.parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo.Middleware.call_limit` (run-scoped) | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo.Agent.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo.Middleware.pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `Praxo.PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo.Middleware.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `Praxo.Interrupt` | parity | P2 |
| `agent/hitl.InterruptDecision` | `Praxo.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `AgentOptions.on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `Praxo.Candidate.Options.allowed_tools` (nil omitted, `[]` empty, names) | parity | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo.Candidate.Options.allow_no_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo.Candidate.Options.all_registered_tools/1` (assembly-time name snapshot) | parity | P2 |
| `agent.Agent.Run` | `Praxo.Candidate.Runner.run` (released governed entry validation and configuration copy) | parity | P2 |
| `agent.Options.ModelMiddleware` | `Praxo.Candidate.Options.model_middleware` | parity | P2 |
| `agent/types.ModelMiddleware` | `Praxo.Candidate.Options.model_middleware` ordered wrappers | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `Praxo.Candidate.Options.on_tool_result` | parity | P2 |

Core-local utility with no direct Go contract symbol: `Praxo.SSE.parse` parses
OpenAI-compatible server-sent-event text and returns `MODEL_STREAM` for
truncation or malformed half packets. Parallel tool execution uses `Task.async`
inside `Praxo.Candidate.Tools`; tool functions remain responsible for their own
process safety.

## Execution Contract 0.3.0

Elixir releases the governed execution symbols as part of the 0.16.3 API, bound
to `SPEC_VERSION` 0.3.0. `Praxo.Candidate.Options` and
`Praxo.Candidate.Runner` provide the released governed entry point; the
`Praxo.Agent` entry point remains the legacy permissive compatibility path.

Released requirement status (native Elixir evidence):

- GOV-01 parity P1: missing Policy rejects unless independently and explicitly opted out.
- GOV-02 parity P1: omitted scope rejects; explicit empty scope allows zero tools.
- GOV-03 parity P2: all-registered scope snapshots caller names at assembly; later registration does not add permission.
- GOV-04 parity P2: the governed entry revalidates and copies the effective configuration at every run.
- GOV-05 parity P1: independent Policy/scope opt-outs do not disable each other or other checks.
- EXEC-01 parity P2: recorded authorized tool calls and result IDs match the final edited name/id/arguments; proposals stay unmodified.
- EXEC-02 parity P2: streaming and non-streaming calls share the declared model middleware ordering.
- EXEC-03 parity P2: every started batch outcome is observed; the first failure stays primary.
- EXEC-04 parity P2: pre-commit cancellation prevents completion; committed completion is not overwritten; one terminal event.
- EXEC-05 parity P2: the first primary error survives secondary cleanup, observation and reporting failures.
- EXEC-06 parity P2: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` without an opposite `run.failed`.
- ERR-01 parity P1: stable codes classify without message parsing.
- ERR-02 parity P2: native causes stay local; projections carry only code/category/operation.
- ERR-03 parity P2: execution state, reason and effect certainty are independent; retry needs a verified effect and explicit safety.
- OBS-01 parity P2: metric labels are limited to code/category/operation.
- SPEC-01 partial P3: optional capability claims remain narrower than complete declared behavior.

Released execution symbols beyond the base table:

- `Praxo.Candidate.Options` inherits the legacy option surface, with omitted
  scope represented by `nil`, explicit empty scope by `[]`, and independent
  `allow_no_policy` and `allow_all_tools` boolean opt-outs.
- `Praxo.Candidate.Options.model_middleware` is the declared model middleware
  seam; both streaming and non-streaming calls compose the same ordered wrappers.
- `Praxo.Candidate.Options.on_tool_result` observes every started tool outcome,
  including outcomes after an earlier failure in the same batch.
- `Praxo.Candidate.Runner.run/3` revalidates and copies the effective
  configuration at every entry, including direct construction.
- `Praxo.Candidate.Error` exposes `code`, `category`, `operation`, `cause` and
  `projection/1`. Projection contains only the three bounded classification
  fields; governed `run.failed` events use it.
- `Praxo.Candidate.Error.outcome/2` and `Praxo.Candidate.Outcome` expose
  execution state, reason, effect certainty in `committed`, `no-effect` or
  `unknown`, and `retry_authorized`. Certainty defaults to `unknown`; a code
  never authorizes retry.
- `Praxo.Candidate.Error.metric_labels/2` and `Praxo.Candidate.Metrics` allow
  only `code`, `category` and `operation`; run/session identifiers, messages,
  tool names, URLs, arguments and causes are rejected.
- `Praxo.Candidate.Boundary.classify/2`, `error_for_code/2` and `call/2` provide
  the finite boundary table and stable catalog codes without message parsing.

Deterministic native protocol: `language/elixir/tests/candidate_test.exs` covers
GOV-01 through GOV-05 and ERR-01/02 classification.
`language/elixir/tests/execution_contract_test.exs` adds named regressions for
EXEC-01 through EXEC-06, ERR-03 and OBS-01. EXEC-01 rewrites the recorded
assistant tool calls to the final authorized name/id/arguments and pairs results
by effective id. EXEC-02 exercises the same model middleware ordering for
streaming and non-streaming calls. EXEC-03 observes every started batch outcome
while keeping the first error primary. EXEC-04 distinguishes pre-commit
cancellation from committed completion and keeps exactly one terminal event.
EXEC-05 preserves the first primary error over secondary cleanup, observation and
reporting failures. EXEC-06 reports `SINK_DELIVERY_FAILED` for a failed
`run.completed` delivery without emitting `run.failed`. ERR-03 and OBS-01
exercise the outcome/effect structure and bounded metric labels.

`language/elixir/conformance/run.exs` runs the eleven `SPEC_VERSION` 0.3.0
vector groups. The API generator includes the released candidate and execution
symbols in the default `api/0.16.3.txt` snapshot; `--candidate` remains coherent
at the same version.

Packaged consumer: `language/elixir/examples/consumer` pins `praxo_core`
0.16.3. Release preparation built the Hex package with `mix hex.build --unpack`,
compiled the unpacked `lib` in an isolated temporary directory, and ran allow,
Policy-deny, and missing-Policy governance against that artifact with no checkout
load path.

Remaining gaps stay partial rather than claimed: full exporter privacy for
arbitrary application sinks, execution-deadline integration, remote framework
code handling, secondary-error storage, SPEC-01 capability claims, live provider
verification and external registry publication. The Go reference tests remain
reference evidence; the native Elixir tests above establish the Elixir behavior.
The repository release binding and `spec/languages.md` matrix are updated by the
release operator.
