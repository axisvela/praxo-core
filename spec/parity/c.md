# C Parity

- Tier: core
- SPEC_VERSION: 0.4.0

Source version `0.30.0` (source tag `c/v0.30.0`, staged tag not created on origin) binds active `SPEC_VERSION` `0.4.0` and adds public native `0.4.0` portable configuration/host-bound MCP (`include/praxo_config04.h`) and governed delegation (`include/praxo_delegation04.h`) alongside governance `v1` common-vector execution on the real C agent loop. The source tag is staged and not created on origin; registry versions remain separate. The C11 Core exercises all eleven vector groups through a
public Core API for memory, events, checkpoints, policy, context, middleware, and
the agent loop. JSON remains the wire-level primitive; `partial` marks a surface
that is narrower than the corresponding Go type or provider integration.

The vector adapters call the public Core APIs; scripted models and echo tools
provide fixture setup only. The context API represents role/content text only,
so adapters reject rich messages rather than dropping their fields. The agent
options do not expose a tool registry or advertised tool list. Policy checks
are lexical and do not establish filesystem or symlink containment. The agent
loop has no cancellation token or callback-abort path, so it is bounded only by
step, token, and callback-error limits. `PxCallLimit` is per-run mutable state
without synchronization and must not be shared by concurrent runs. Fixture
coverage does not imply parity for these unrepresented capabilities.

| Go symbol | C symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `px_message_wire` | partial | P1 |
| `model.Request` | `px_agent_run` | partial | P1 |
| `model.Response` | `px_agent_run` | partial | P1 |
| `model.Usage` | `px_agent_run` | partial | P1 |
| `tool.Tool` | `px_agent_run` | partial | P1 |
| `tool.SpecProvider` | `px_tool_spec` | parity | P1 |
| `tool.Registry` | `px_select_tools` | partial | P1 |
| `event.Event` | `px_sink_emit` | parity | P1 |
| `event.Sink` | `px_sink_new` | parity | P1 |
| `policy.Decision` | `px_path_check` | parity | P1 |
| `policy.PathChecker` | `px_path_checker` | partial | P1 |
| `memory.Store` | `px_memory_init` | parity | P1 |
| `memory.Record` | `px_memory_put` | parity | P1 |
| `checkpoint.Allowlist` | `px_checkpoint_init` | parity | P1 |
| `agent/context.ContextBudget` | `px_compact_context` | partial | P1 |
| `agent/context.EstimateTokens` | `px_estimate_tokens` | partial | P1 |
| `agent.Agent` | `px_agent_run` | partial | P1 |
| `agent.Options` | `px_agent_run` | partial | P1 |
| `agent.New` | `px_agent_run` | partial | P1 |
| `agent/stream.StreamPart` | `px_stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `px_parse_toolcall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `px_strip_toolcall` | parity | P1 |
| `toolcall.ParseInputJSON` | `px_extract_json` | partial | P1 |
| `tool/jsonschema.Schema` | `px_schema_validate` | partial | P1 |
| `plugin.ParseManifest` | `px_plugin_validate` | parity | P1 |
| `pkg/plugin/host/process.Host` | `px_plugin_process_start` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `px_call_limit_model` | partial | P1 |
| `agent/middleware.FallbackModel` | `px_fallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `px_pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `px_sink_pii_redacted` | parity | P1 |
| `agent/middleware.StructuredOutput` | `px_apply_structured` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `px_select_tools` | parity | P1 |
| `agent/hitl.Interrupt` | `PxInterruptDecision` | parity | P2 |
| `agent/hitl.InterruptDecision` | `PxInterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `PxInterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `PxAgentOptions.on_interrupt` | parity | P2 |

## Execution Contract 0.3.0

C releases the governed execution entry point and execution contract helpers in
`include/praxo_execution.h`, bound to `SPEC_VERSION` 0.3.0. The legacy
`px_agent_run` permissive compatibility entry remains unchanged for callers that
have not adopted the governed surface.

Released requirement status (native C evidence):

- GOV-01 parity P1: missing Policy rejects unless independently opted out.
- GOV-02 parity P1: omitted scope rejects; explicit empty scope allows zero tools.
- GOV-03 parity P1: all-registered scope snapshots caller names at assembly.
- GOV-04 parity P1: governed entry revalidates and freezes effective configuration.
- GOV-05 parity P1: independent Policy/scope opt-outs do not disable each other.
- EXEC-01 parity P1: recorded authorized tool calls and result IDs match; proposals stay unmodified.
- EXEC-02 parity P2: streaming and non-streaming share the declared model middleware ordering.
- EXEC-03 parity P2: every started batch outcome is observed; the first failure stays primary.
- Parallel tools: Unix builds use bounded pthread batches; Windows builds retain the sequential path, and `max_parallel_tools` does not add concurrency there.
- EXEC-04 parity P2: pre-commit cancellation prevents completion; committed completion is not overwritten; one terminal event.
- EXEC-05 parity P2: the first primary error survives secondary cleanup/reporting failures.
- EXEC-06 parity P2: a failed run.completed delivery reports separately without an opposite run.failed.
- ERR-01 parity P1: stable codes classify without message parsing.
- ERR-02 parity P2: native causes stay local; projections carry only code/category/operation.
- ERR-03 parity P2: state, reason and effect certainty are independent; retry needs verified effect and explicit safety.
- OBS-01 parity P2: metric labels are limited to code/category/operation.
- SPEC-01 partial P3: optional capability claims remain narrower than complete declared behavior.

New stable C symbols beyond the legacy table:

- `PxCandidateControls`, `PxCandidateFailure`, `px_candidate_agent_run` and the
  classification/projection helpers provide the governed run entry in
  `include/praxo_execution.h`.
- `PxModelMiddleware`, `PxModelMiddlewareEntry`, `PxModelNext` and
  `PxAgentOptions.model_middleware` are the shared model middleware seam.
- `PxToolObserver`, `PxAgentOptions.on_tool_result`, `PxToolError` and
  `PxAgentOptions.tool_error` observe every started outcome and surface tool
  invocation errors.
- `PxAgentOptions.deliver_event` reports event delivery failures separately from
  terminal state.
- `PxExecutionOutcome`, `px_execution_outcome` and `px_execution_outcome_init`
  expose state, reason, effect certainty and retry authorization.
- `px_metric_label_allowed` and `px_metric_labels` enforce the bounded metric
  label allowlist.

Deterministic native protocol: `language/c/tests/test_candidate.c`,
`tests/test_candidate_classification.c` and
`tests/test_execution_contract.c` (`praxo-c-execution-contract-tests`) run under
CTest. The execution-contract test covers the named EXEC-01 through EXEC-06,
ERR-03 and OBS-01 behaviors above. The default `api/0.19.0.txt` snapshot includes
the released execution surface.

Remaining gaps stay explicit: C still has no framework tool registry or
advertised tool list, `registered_tools` is a caller-supplied name snapshot,
service objects remain caller-owned, and full exporter privacy, execution
deadlines, secondary-error storage, live provider verification and registry
publication remain outside this release. The repository release binding and
`spec/languages.md` matrix are updated by the release operator; they are not
changed by this per-SDK release preparation. No shared wire or Go package change.

### Tool registry and per-tool binding boundary

The C ABI does not expose a persistent `tool.Registry` object. `registered_tools`
is a caller-owned name snapshot captured at run entry for scope and
all-registered checks; it does not bind a name to a tool identity, lifetime, or
callable handle, and `px_select_tools` only filters names. Tool invocation stays
through `PxAgentOptions.invoke` and `PxToolCallback`; callers own the tool
objects and synchronization. A future per-tool binding ABI would be an additive
design decision requiring a named consumer, explicit ownership/lifetime rules,
a capacity/error model, and compatibility review; it is not inferred from the
current name snapshot and does not widen this release's parity claim.
