# Lua Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source version `0.24.0` (distribution `0.23.0-1`,
source tag `lua/v0.24.0` not created yet (staged in source metadata)) targets `SPEC_VERSION` `0.4.0`
with native support for the 11 common `0.4.0` governance vectors, public `0.4.0`
portable configuration with host-bound MCP preflight/lifecycle, and public `0.4.0`
governed delegation over real Agent runs (`praxo.contract04`).

`lua/v0.1.0` shipped the core loop; source `0.23.0-1` (tag `lua/v0.24.0` staged in source metadata and not created to
origin) targets the `0.4.0` execution contract. The Core passes all eleven vector groups, its core and execution
tests, its public API snapshot, and an isolated packaged consumer. `partial`
marks a surface that covers the vector behavior and common path but not every
optional Go hook or provider adapter. `n/a` marks a Go surface with no Lua
equivalent claim.

| Go symbol | Lua symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `models.message` | parity | P1 |
| `model.Request` | `models.request` | parity | P1 |
| `model.Response` | `models.response` | parity | P1 |
| `model.Usage` | `models.usage` | parity | P1 |
| `tool.Tool` | `agent.func_tool` | parity | P1 |
| `tool.Registry` | `agent.tool_registry` | parity | P1 |
| `tool.SpecProvider` | `agent.func_tool` parameters/risk or `spec` | parity | P1 |
| `event.Event` | `models.event` | parity | P1 |
| `event.Sink` | `runtime.multi_sink` | partial | P1 |
| `policy.Decision` | `models.decision` | parity | P1 |
| `policy.PathChecker` | `runtime.path_checker` | parity | P1 |
| `memory.Store` | `runtime.memory_store` | parity | P1 |
| `memory.Record` | `models.memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `runtime.checkpoint_allowlist` | parity | P1 |
| `agent/context.ContextBudget` | `runtime.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `runtime.estimate_tokens` | parity | P1 |
| `agent.Agent` | `agent.run_agent` | parity | P1 |
| `agent.Options` | `agent.agent_options` | parity | P1 |
| `agent.New` | `agent.agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `models.STREAM_KINDS` | partial | P1 |
| `toolcall.ParseToolCall` | `toolcall.parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `toolcall.strip_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `toolcall.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `jsonschema.validate` | partial | P1 |
| `plugin.ParseManifest` | `plugin.parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `middleware.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `middleware.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `middleware.redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `runtime.pii_redacted_sink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `middleware.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `middleware.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `models.interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `models.INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `models.interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `agent_options.on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `agent_options.on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `candidate.options` `allowed_tools` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `candidate.options` `allow_no_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `candidate.all_registered_tools` (assembly-time name snapshot) | parity | P2 |
| `agent.LifecycleKind` | `praxo.lifecycle.KINDS` | partial | P2 |
| `agent.LifecyclePhase` | Lifecycle event `phase` (`start` / `end`) | parity | P2 |
| `agent.LifecycleOutcome` | `praxo.lifecycle.OUTCOMES`, `.outcome` | partial | P2 |
| `agent.LifecycleError` | `praxo.lifecycle.classify` bounded projection | partial | P2 |
| `agent.LifecycleEvent` | Observer event table | partial | P2 |
| `agent.LifecycleObserver` | Callable or `observe_lifecycle` table | partial | P2 |
| `agent.Options.Lifecycle` | `agent_options.lifecycle`, `praxo.adapters.otel_lifecycle.new` | partial | P2 |
| `correlation.ParseTraceParent` | `praxo.adapters.otel_propagation.extract` | partial | P2 |
| `correlation.FormatTraceParent` | `praxo.adapters.otel_propagation.inject` | partial | P2 |

Lifecycle-v1 tests run through `tests/run.lua` and independently through
`tests/lifecycle_otel.lua`. The isolated LuaRocks consumer in
`tests/test_lifecycle_package.py` installs the canonical rockspec and repeats the
allow/deny, retry, batch, privacy, status, metrics, W3C and export-failure tests
without source fallback. The adapter uses explicit bounded `flush`, not HTTP
inside observation. The default clock is wall time at one-second resolution;
`agent_options.lifecycle_clock` can supply integer Unix nanoseconds. Generated
trace identifiers are non-authoritative observation identifiers, not security
tokens. External collectors and arbitrary host-batch execution semantics are
not claimed.

Released execution acceptance (not additional Go symbols):

- EXEC-01 effective call history: `agent.run_agent` records final `tool_calls` and pairs results by final id.
- EXEC-02 model middleware ordering: `agent_options.model_middleware`.
- EXEC-03 batch outcome observation: `agent_options.on_tool_result` with a bounded batch observer.
- EXEC-04 cancellation/terminal ordering: `candidate.run` terminal-event proxy.
- EXEC-05 primary error precedence: `candidate.run` cleanup and reporting path.
- EXEC-06 completion delivery: `candidate.run` `SINK_DELIVERY_FAILED` path.
- ERR-03 effect certainty: `candidate.effects` / `candidate.outcome`.
- OBS-01 bounded metric labels: `candidate.metric_labels`.
- Metrics exporter emission and secondary-error storage remain documented gaps, not accepted here.

## Execution 0.3.0 Release

Lua package `0.22.0-1` releases active contract `SPEC_VERSION` `0.4.0`. The stable
governed entry remains `require('praxo.candidate')` with coherent release metadata
in `language/lua/CANDIDATE_VERSION` and `candidate.VERSION`; its legacy candidate
binding fields `candidate.TARGET_SPEC_VERSION` and `candidate.RELEASED_SPEC_VERSION`
remain `0.3.0` while `praxo.spec.version` and `language/lua/api/0.22.0.txt` target
`0.4.0`. Migration and remaining boundaries: `language/lua/CHANGELOG.md` and
`language/lua/CANDIDATE.md`.

Released public symbol inventory beyond the rows above:

- `candidate.options` inherits the legacy option surface through
  `agent.agent_options`, with omitted scope represented by `nil`, explicit empty
  scope by `{}`, and independent `allow_no_policy` and `allow_all_tools` boolean
  opt-outs. The `_candidate` marker is required at run entry.
- `candidate.run` revalidates and copies the effective configuration at every
  entry, including direct calls. It snapshots model, Policy, callback, middleware
  and scoped tool bindings plus configuration containers before callbacks. The
  wrapped model, tools, hooks and sinks stay caller-owned service objects.
- `candidate.all_registered_tools` snapshots registry names at assembly time
  without calling tool `spec` implementations. Later registrations do not widen
  authority.
- `praxo.candidate.errors` exposes `KNOWN`, `MULTI`, `FALLBACK`, `new`, `raise`,
  `classify`, `call` and `project`. Error records carry `code`, `category`,
  `operation`, a locally retained `cause`, and an allowlisted `projection` with
  only `code`, `category` and `operation`.
- `candidate.classify` and `candidate.project` expose the same boundary
  classification and projection for tests and optional local diagnostics.
- `candidate.effects`, `candidate.outcome`, and `candidate.metric_labels` expose
  ERR-03 effect certainty and OBS-01 bounded metric labels. Effect certainty is
  `committed`, `no-effect`, or `unknown`; retry requires verified evidence and
  explicit retry safety. Metric labels accept only `code`, `category`, and
  `operation`.
- `agent.agent_options` adds `model_middleware` and `on_tool_result`. The former
  applies the same declared ordering to streaming and non-streaming calls; the
  latter observes bounded batch outcomes.

Deterministic protocol: `language/lua/tests/candidate.lua` covers GOV-01 through
GOV-05 and ERR-01/02. `language/lua/tests/execution.lua`, required by
`language/lua/tests/run.lua`, adds named native tests for EXEC-01 through
EXEC-06, ERR-03, and OBS-01. `language/lua/tests/run.lua` and
`language/lua/conformance/run.lua` target `0.4.0`. The isolated packaged
consumer in `language/lua/examples/consumer` loads the built rock and checks
allow and deny governance.

The API generator's default `--check` verifies released `api/0.22.0.txt`.
`--candidate` remains a compatibility alias because `CANDIDATE_VERSION` equals
the released `VERSION`.

Honest gaps: the Lua Core does not create threads or own a parallel scheduler;
`max_parallel_tools > 1` uses a bounded batch observer, and callers can opt into
cooperative concurrency through the `batch_invoke` callback, which owns its own
bounds and ordering. Without that callback, tool calls run sequentially. It does not implement an
exporter-specific metrics pipeline, durable effects, an effect ledger,
exactly-once execution, secondary-error storage, execution-deadline
integration, remote-code handling, or full Go hook parity. These remain
`partial` or `n/a` above rather than accepted.

