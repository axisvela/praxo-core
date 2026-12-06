# Lua Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`lua/v0.1.0` ships the core loop. The Core passes all eleven vector groups, its
core tests, and its public API snapshot. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter.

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
| `agent/middleware.StructuredOutput` | `middleware.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `middleware.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `models.interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `models.INTERRUPT_APPROVE` and peers | parity | P2 |
| `agent/hitl.InterruptDecision` | `models.interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `agent_options.on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `agent_options.on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `candidate.options` `allowed_tools` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `candidate.options` `allow_no_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `candidate.all_registered_tools` (assembly-time name snapshot) | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Lua candidate API version
0.12.0 is opt-in through `require('praxo.candidate')`, with coherent metadata in
`language/lua/CANDIDATE_VERSION`, the `candidate.VERSION` field, and the additive
`language/lua/api/0.12.0.txt` snapshot. It is not a release or full acceptance.
Migration and remaining gaps: `language/lua/CHANGELOG.md` and
`language/lua/CANDIDATE.md`.

Candidate public symbol inventory beyond the rows above:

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
  `classify`, `call` and `project`. Candidate error records carry `code`,
  `category`, `operation`, a locally retained `cause`, and an allowlisted
  `projection` with only `code`, `category` and `operation`.
- `candidate.classify` and `candidate.project` expose the same boundary
  classification and projection for tests and optional local diagnostics.
- `candidate.VERSION` and `candidate.TARGET_SPEC_VERSION` distinguish candidate
  API metadata and target contract from the unchanged released `SPEC_VERSION`.

Deterministic candidate protocol: `language/lua/tests/candidate.lua`, required by
`language/lua/tests/run.lua`, covers GOV-01 missing Policy before access; GOV-02
omitted versus empty scope; GOV-03 assembly-time name snapshot; GOV-04 per-entry
validation and configuration copying; GOV-05 independent opt-outs, configured
denial, approval and cancellation checks. ERR-01/02 coverage exercises boundary
identity independent of message, native causes, trusted identity propagation,
untrusted code properties, provider timeout handling, tool result failure and
privacy projection. The same tests check candidate metadata, catalog category and
operation mappings, and this parity inventory. This is implementation evidence,
not requirement acceptance or final-artifact consumer evidence.

The established API generator supports `--candidate` for the additive snapshot;
default `--check` still verifies the untouched released snapshot.

EXEC-01 through EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy,
execution deadline integration, remote-code handling, secondary-error storage,
`on_stream` part delivery classification and final-artifact consumers remain
incomplete or unverified. No 0.3.0 vector groups or release bindings were added
or changed.

