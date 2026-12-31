# Fortran Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `fortran/v0.25.0` (source version `0.24.0`, source tag not created yet (staged in source metadata); no registry publication inferred) binds SPEC 0.4.0. All 65 vectors in eleven groups against active SPEC `0.4.0`, native
regression tests, the `spec04-tests` native suite, and the API declaration snapshot
`api/0.24.0.txt` pass locally; the remote `fortran-conformance` job runs the same
suite plus the native packaged-artifact consumer. `partial` marks a surface that
covers the vector behavior and common path but not every optional Go hook,
provider integration, or full wire/model surface. See
`language/fortran/README.md` for bounded JSON, pattern, path-policy, and stream
limitations. Version `0.16.0` adds the released execution contract 0.3.0 entry
`execution_run` (`praxo_execution_run`) with EXEC-01 through EXEC-06, ERR-03 and
OBS-01 native evidence, on top of cancellation, stream callbacks, a native SSE
parser, and caller-provided batch tool dispatch from `0.5.0`.

Since `0.3.0` of the contract, the Fortran pattern entry point uses pinned
upstream RE2 with UTF-8 and builtin Unicode tables through an original C ABI
library. RE2/Unicode native tests pass locally. This closes the ASCII-only
pattern limitation, not every JSON Schema or Go runtime difference; the Schema
row remains partial. Native C++ build/runtime requirements are new.

| Go symbol | Fortran symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Model` | `praxo_interfaces.model` | parity | P1 |
| `model.Message` | `praxo_types.message`, `text_message` | parity | P1 |
| `model.Request` | `praxo_types.request` | parity | P1 |
| `model.Response` | `praxo_types.response` | parity | P1 |
| `model.Usage` | `praxo_types.usage` | parity | P1 |
| `tool.Tool` | `praxo_interfaces.tool` | parity | P1 |
| `tool.SpecProvider` | `praxo_types.tool_parameters_json` | parity | P1 |
| `tool.Registry` | `praxo_interfaces.registry` | parity | P1 |
| `event.Event` | `praxo_types.event` | parity | P1 |
| `event.Sink` | `praxo_interfaces.event_sink` | parity | P1 |
| `event.FilterSink` | `praxo_runtime.filter_sink` | parity | P1 |
| `event.MultiSink` | `praxo_runtime.multi_sink` | parity | P1 |
| `policy.Hook` | `praxo_interfaces.policy`, `praxo_types.action` | parity | P1 |
| `policy.Decision` | `praxo_types.decision` | parity | P1 |
| `memory.Record` | `praxo_runtime.memory_record` | parity | P1 |
| `memory.Store` | `praxo_runtime.memory_store` | parity | P1 |
| `agent/context.ContextBudget` | `praxo_context.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo_context.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo_agent.run_agent` | parity | P1 |
| `agent.Options` | `praxo_agent.agent_options` | parity | P1 |
| `agent.Result` | `praxo_types.run_result` | parity | P1 |
| `agent.Session` | `praxo_types.session` | parity | P1 |
| `checkpoint.Allowlist` | `praxo_checkpoint.checkpoint_allowlist` | parity | P1 |
| `policy.PathChecker` | `praxo_policy.path_checker`, `path_grant` | parity | P1 |
| `agent/stream.StreamPart` | `praxo_stream.stream_part`, `stream_kinds` | parity | P1 |
| `agent.StatusCancelled` | `agent_options%cancelled` | partial | P2 |
| `agent.Options.OnStream` | `agent_options%on_stream` | partial | P2 |
| `agent.Options.MaxParallelTools` | `agent_options%parallel`, `max_parallel_tools` | partial | P2 |
| `toolcall.ParseToolCall` | `praxo_toolcall.parse_tool_call`, `parsed_tool_call` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo_toolcall.parse_input_json` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo_toolcall.strip_markup` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo_schema.schema`, `validate_schema` | partial | P1 |
| `tool/jsonschema.ValidationError` | `praxo_schema.validation_error` | parity | P1 |
| `tool/jsonschema.FromJSON` | `praxo_schema.schema_from_json` | parity | P1 |
| `plugin.ParseManifest` | `praxo_plugin.parse_manifest`, `plugin_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo_middleware.call_limit`, agent options hook (run-scoped) | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo_middleware.tool_selection`, agent options hook | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo_middleware.fallback_model` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo_middleware.structured_output`, `structured_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo_middleware.redact_pii`, `redact_json_pii`, agent options hook | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo_runtime.pii_redacted_sink` | parity | P1 |
| `agent/hitl.Interrupt` | `agent_options` interrupt fields | parity | P2 |
| `agent/hitl.InterruptDecision` | `agent_interrupt_hook` decision outputs | parity | P2 |
| `agent/hitl.InterruptHandler` | `on_interrupt` procedure pointer | parity | P2 |
| `agent.Options.OnInterrupt` | `agent_options.on_interrupt` | parity | P2 |

Core-local utilities do not add new normative contract symbols:
`praxo_json` provides native JSON documents, node traversal, encoding, exact
decimal equality, and numeric access. `praxo_unicode` provides UTF-8 validation,
JSON quoting/decoding, and Unicode length. `praxo_pattern.match_pattern` uses
upstream RE2 within documented byte and memory budgets in current source.
`praxo_sse.parse_sse_stream` parses OpenAI-compatible SSE text and rejects
truncated or half-packet streams with `MODEL_STREAM`. `praxo_types.sdk_error`,
`string_item`, `string_value`, and `same_string` support these native APIs.

## SPEC 0.4.0 Contract Claims (`0.23.0`, source tag `fortran/v0.25.0`)

Primary declared `PRAXO_SPEC_VERSION` (`praxo_types`) is `0.4.0`; legacy candidate
`0.3.0` and `contract04_legacy_030_load` remain isolated to `0.3.0` documents.

- **GOV4 governance**: Native symbols: `praxo_agent.run_agent`, `praxo_agent_types` approval/policy hooks, `praxo_execution_helpers`; parity (11/11 common; seam skipped); Evidence: `tests/spec04.f90`: all 11 `governance.json` common vectors on real `run_agent` loops with real tool dispatch; `on-tool-call` `seam` skipped with explicit Go-only reason
- **CONFIG4 portable config**: Native symbols: `praxo_contract04_config.contract04_assemble`, `contract04_validate*`, `contract04_parse_*`; parity; Evidence: `tests/spec04.f90`: 40 `config-manifest.json` cases with byte promotion and expected stage/code diagnostics, 8 `configuration.json` scenarios, legacy `0.3.0` accept/`0.4.0` reject
- **MCP4 host-bound MCP**: Native symbols: `praxo_contract04_config_preflight` `plan_mcp_server`, planner/open/close callbacks; parity; Evidence: `tests/spec04.f90`: preflight binding identity and capability checks before open, required-absent denied, optional-absent recorded in `skipped_mcp_servers`, inline `command` schema-rejected, partial-open rollback (`open:a open:b close:a`), borrowed resources never closed
- **DELEG4 delegation model**: Native symbols: `praxo_contract04_delegation` admit/reserve/dispatch/release/call/cancel, `praxo_contract04_delegation_*`; parity; Evidence: `tests/spec04.f90`: all 17 `delegation.json` traces (46 steps) with step outcomes, `consumed` budgets and `effects` checked
- **DELEG4 real Agent**: Native symbols: `praxo_contract04_delegation_agent.contract04_delegation_launch_agent`; partial (serial admission documented); Evidence: `tests/spec04.f90`: real child and descendant `run_agent` runs with shared budgets, inherited parent policy enforced over child allow policy, scope widening denied, depth ceiling, budget exhaustion zero extra tool effects, pause queue/resume

**Limits and documented semantics:**
- **Serial admission and serial task execution**: `contract04_delegation_manager`
  tasks execute deterministically in submission order on the resuming thread (or
  immediately at launch when not paused); no internal thread pool is claimed.
  Exact admission capacity (`4` admitted / `20` refused under pause with limit
  `4`) is tested deterministically; parallel host threads must serialize access
  to a manager.
- MCP transports are host-bound (`transport: host-bound`) through host planner
  callbacks; inline stdio commands are rejected by schema. Declared MCP servers
  grant no tool authority without tool bindings, scope, policy, and approval.
- Tool snapshots bind polymorphic copies (`registry%snapshot`) at manager
  initialization; later host registry registration or same-name replacement does
  not widen frozen child tools.

## Released Execution Contract 0.3.0

The `0.16.0` release adds `praxo_execution` (bounded classification primitives)
and `praxo_execution_run` (`execution_run`), included in the released
`api/0.16.0.txt` snapshot. `praxo_candidate_errors` classification is also part of
that snapshot; the opt-in `praxo_candidate.f90` runner remains outside the
released declaration inventory. Native evidence is `tests/execution.f90`
(`execution-tests`) and `tests/candidate.f90` (`candidate-tests`), run by
`python language/fortran/run-tests.py`.

- GOV-01 parity P3: `execution_run`, `candidate_run`; missing Policy rejects with `AGENT_POLICY_REQUIRED` unless independently and explicitly opted out.
- GOV-02 parity P3: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit empty scope allows zero tools and still denies a requested tool.
- GOV-03 partial P3: `candidate_runner%init` snapshots registered names at assembly; the snapshot binds names, not tool object identities.
- GOV-04 partial P3: `execution_run` and `candidate_run` revalidate and copy the effective option record at every entry; `run_agent` re-authorizes effective tool calls after middleware and HITL hooks, while caller-owned service objects keep their own mutable state.
- GOV-05 parity P3: `allow_no_policy` and `allow_all_tools` are independent opt-outs and do not disable existing Policy denial, approval, selector, cancellation, or resource limits.
- EXEC-01 parity P3: `execution_run` writes the final authorized calls (post middleware/HITL) into the assistant history and matches result ids (`tests/execution.f90`).
- EXEC-02 parity P3: stream and non-stream model invocations traverse one declared wrapper chain; a declared wrapper is not dropped in stream mode.
- EXEC-03 parity P3: `execution_observe_batch` observes every started batch outcome and keeps the first tool error primary even after a later success.
- EXEC-04 parity P3: `execution_terminal` commits one terminal event and an accepted pre-commit cancellation cannot be lost to completion.
- EXEC-05 parity P3: `execution_ledger` keeps the first primary error over secondary cleanup/reporting failures.
- EXEC-06 partial P3: completion deliver hooks report delivery failure without an opposite terminal event; post-commit `event_sink` delivery failure is BLOCKED because `event_sink%emit` cannot raise.
- ERR-01 parity P3: `candidate_boundary`, `candidate_classify` expose stable code/category/operation without parsing messages.
- ERR-02 partial P3: `candidate_failure%cause` retains a bounded local cause; a trusted native cause chain is BLOCKED because `sdk_error` carries only a code string.
- ERR-03 parity P3: `execution_outcome_from_evidence` keeps state, reason and effect certainty distinct; cancellation and deadline never prove `no-effect` without explicit evidence.
- OBS-01 partial P3: `execution_metric`, `execution_metric_labels_valid` allow only `code`, `category`, `operation`; real exporter emission is BLOCKED pending a metrics seam.
- SPEC-01 partial P3: claimed execution capabilities are exercised by native tests; wire-only and post-commit sink delivery behavior remain outside the released claim.

BLOCKED by structural limits, not faked: the legacy `run_agent` loop keeps its
single-provider model dispatch (with post-middleware/HITL policy re-authorization
added in `0.23.0`), so EXEC-01 through EXEC-06 batch/terminal ledger invariants
are proven through `execution_run`; `sdk_error` carries code, message and
secondary codes without a trusted native cause chain; Policy callbacks report
decisions via `decision%reason` (e.g. `POLICY_ERROR`) and event sinks cannot raise;
`registry%snapshot` provides private name-keyed snapshots, while scope gates
authorization and child `tools_registry` construction rather than mutating
caller registries; no real metrics exporter is added.

### Tool registry pointer-state contract

`praxo_interfaces.registry` stores a polymorphic copy of each registered tool
with private entries; pointer components inside user-defined tools retain the
caller's lifetime obligations. Delegation `frozen_tools` and `registry%snapshot`
snapshot polymorphic tool copies at initialization so later registry changes
cannot widen frozen child tools; candidate `execution` scope snapshots bind
registered names, and the base advertised spec list is not filtered by scope. Callers must keep
callback targets and referenced data alive for the run and must serialize
mutating access to a shared model, registry, memory store, or sink across
threads. A tool-getter or per-tool identity binding is not part of this release.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `praxo_lifecycle::lifecycle_event%kind` | partial | P2 |
| `agent.LifecyclePhase` | `praxo_lifecycle::lifecycle_event%phase` | partial | P2 |
| `agent.LifecycleOutcome` | `praxo_lifecycle::lifecycle_event%outcome` | partial | P2 |
| `agent.LifecycleError` | `praxo_lifecycle::lifecycle_classify` | partial | P2 |
| `agent.LifecycleEvent` | `praxo_lifecycle::lifecycle_event` | partial | P2 |
| `agent.LifecycleObserver` | `agent_options%observe_lifecycle`, `lifecycle_observer` | partial | P2 |
| `agent.Options.Lifecycle` | `praxo_agent` + `praxo_otel_lifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `praxo_otel_w3c::otel_extract` | partial | P2 |
| `correlation.FormatTraceParent` | `praxo_otel_w3c::otel_inject` | partial | P2 |
| `correlation.ParseTraceState` | `praxo_otel_w3c::otel_tracestate_valid` | partial | P2 |

`tests/lifecycle.f90` is wired into `run-tests.py`; local lifecycle assertions passed native/governed scopes, denial without attempts, failure isolation, W3C/links, privacy and bounded adapter queue. Full Fortran gate was run with the existing gfortran/RE2 toolchain; native wall-clock precision is integer nanoseconds in the adapter.
