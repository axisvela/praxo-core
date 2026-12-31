# Erlang Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `erlang/v0.26.0` (version `0.26.0`, source tag not created yet (staged in source metadata)) ships the native core loop on Erlang/OTP 29
bound to execution contract `SPEC_VERSION` 0.4.0, with HITL interrupt decisions,
middleware/lifecycle authorization, cancellation, stream callbacks, a native SSE
parser, bounded parallel tools, run-scoped call limits, the governed
`praxo_candidate` entry, and public native `0.4.0` governance, portable
configuration/MCP, and governed delegation entries. The Core passes all eleven
active vector groups, the native core, candidate, execution, and SPEC04 tests,
the released public API snapshot, parity, and an isolated packaged consumer.
`partial` marks a surface that covers the vector behavior and common path but
not every optional Go hook or provider adapter. `n/a` marks a Go surface with no
Erlang equivalent claim. Built-in provider adapters live under `src/adapters/`;
plugin hosts and durable effects remain application responsibilities.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `praxo_lifecycle` kind atoms | partial | P2 |
| `agent.LifecyclePhase` | `phase => start / end` | partial | P2 |
| `agent.LifecycleOutcome` | `praxo_lifecycle:classify/2` outcome | partial | P2 |
| `agent.LifecycleError` | `praxo_lifecycle:classify/2` bounded labels | partial | P2 |
| `agent.LifecycleEvent` | lifecycle event map | partial | P2 |
| `agent.LifecycleObserver` | `lifecycle_observer` option | partial | P2 |
| `agent.Options.Lifecycle` | `praxo_lifecycle:with_options/2`, `praxo_otel_lifecycle` | partial | P2 |
| `correlation.ParseTraceParent` | `praxo_correlation_observation:decode_observation/1` | partial | P2 |
| `correlation.FormatTraceParent` | `praxo_correlation_observation:format_traceparent/3` | partial | P2 |
| `correlation.ParseTraceState` | `praxo_correlation_observation:validate_tracestate/1` | partial | P2 |

`tests/praxo_lifecycle_tests.erl` runs in the normal `run-tests.py` gate and covers real candidate runs, denial without attempts, provider retries, observer isolation, links, upstream observation context, privacy and bounded OTLP queue/export. Local full Erlang suite passed. No live collector is claimed.

## Execution Contract 0.4.0

Public native entries are `praxo_contract04_agent:new/1`, `new/2`, `run/3`,
`praxo_contract04_config:load/2`, `load/3`, `praxo_contract04_assembly:run/3`,
`release/1`, `options/1`, `praxo_contract04_delegation:start/2`, `run_child/6`,
`launch/3`, `reserve/6`, `dispatch/2`, `release/2`, `cancel/2`, `status/2`,
`snapshot/1`, `await/3`, and `praxo_models:spec_version/0` (`0.4.0`).
`praxo_candidate:released_spec_version/0` reports the `0.4.0` binding while
`praxo_candidate:target_spec_version/0` keeps the historical `0.3.0` candidate
surface. The legacy `praxo_portable_config:load/2,3` loader accepts only
`0.3.0` documents and rejects `0.4.0` with `CONFIG_CONTRACT_UNSUPPORTED`; the
generic `praxo_delegation:subagent_run/2` adapter remains unchanged and
ungoverned. `api/0.24.0.txt` inventories the public declarations.

- **GOV4-01**: Erlang native mapping: `praxo_contract04_agent:run/3`, final `praxo_agent` tool authorization; parity
- **GOV4-02**: Erlang native mapping: Immutable approval snapshots; explicit HITL edit decisions reauthorize; parity
- **GOV4-03**: Erlang native mapping: Effective history calls and tool result IDs match execution; parity
- **CONFIG4-01**: Erlang native mapping: `praxo_contract04_json`, `praxo_contract04_schema` strict validation; parity
- **CONFIG4-02**: Erlang native mapping: `praxo_contract04_config:load/3` exact `0.4.0` release binding; parity
- **CONFIG4-03**: Erlang native mapping: Frozen declared tool identities and explicit scope/policy; parity
- **CONFIG4-04**: Erlang native mapping: `praxo_contract04_assembly` revision pins and bounded owned cleanup; parity
- **MCP4-01**: Erlang native mapping: Host-bound-only declaration schema; parity
- **MCP4-02**: Erlang native mapping: Required resolution, present mismatch rejection, absent optional skip; parity
- **MCP4-03**: Erlang native mapping: Preflight and native stdio/HTTP ownership lifecycle; parity
- **DELEG4-01**: Erlang native mapping: Opaque parent handles, frozen child bindings, scope intersection; parity
- **DELEG4-02**: Erlang native mapping: Mandatory inherited policies and final argument authorization; parity
- **DELEG4-03**: Erlang native mapping: `praxo_contract04_delegation` process-owned atomic shared ledger; parity
- **DELEG4-04**: Erlang native mapping: Admission-before-queue and reserve/dispatch/release boundaries; parity
- **DELEG4-05**: Erlang native mapping: Root-owned immutable depth and budget reset rejection; parity
- **DELEG4-06**: Erlang native mapping: Queued cancellation, descendant propagation, concurrent admission; parity

`python language/erlang/run-tests.py` compiles all sources with `erlc`, checks
the API snapshot and parity, then runs the existing suites and
`tests/praxo_spec04_*.erl`: 11 common governance vectors (one Go-only seam
explicitly skipped), 40 configuration manifests, 8 MCP scenarios, 17 native
manager traces, 8 real-Agent scenarios, one 24-request concurrent admission
test, 9 invalid-root checks and 6 lifecycle cases. Real MCP stdio and loopback
HTTP fake-server tests cover allow/deny, reverse rollback, reaping and DELETE
session teardown. `tests/run_spec04_artifact_consumer.py` stages the packaged
runtime and fixtures in an isolated directory outside the checkout, runs the
full native suites from installed code only, and requires omitting
`praxo_contract04_config.beam` to fail. Windows Erlang/OTP 29 is verified;
other operating systems and runtime versions are unverified. No new `.exe` file
is generated; all builds produce `.beam` only.

| Go symbol | Erlang symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo_models.message/2` | parity | P1 |
| `model.Request` | `praxo_models.request/2` | parity | P1 |
| `model.Response` | `praxo_models.response/2` | parity | P1 |
| `model.Usage` | `praxo_models.usage/2` | parity | P1 |
| `tool.Tool` | `praxo_agent.new_tool/3` | parity | P1 |
| `tool.SpecProvider` | `praxo_agent.new_tool/4` | parity | P1 |
| `tool.Registry` | `praxo_agent.new_agent_options/1` | partial | P1 |
| `event.Event` | `praxo_models.event/4` | parity | P1 |
| `event.Sink` | `praxo_sink.new/0` | parity | P1 |
| `policy.Decision` | `praxo_models.decision/2` | parity | P1 |
| `policy.PathChecker` | `praxo_runtime.path_checker/1` | parity | P1 |
| `memory.Store` | `praxo_memory.new/0` | parity | P1 |
| `memory.Record` | `praxo_models.memory_record/4` | parity | P1 |
| `checkpoint.Allowlist` | `praxo_checkpoint.new/0` | parity | P1 |
| `agent/context.ContextBudget` | `praxo_models.context_budget/2` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo_runtime.estimate_tokens/1` | parity | P1 |
| `agent.Agent` | `praxo_agent.run_agent/3` | parity | P1 |
| `agent.Options` | `praxo_candidate.new_options/1` | parity | P1 |
| `agent.New` | `praxo_candidate.new_options/1` | parity | P1 |
| `agent/stream.StreamPart` | `praxo_models.stream_part/5` | parity | P2 |
| `toolcall.ParseToolCall` | `praxo_toolcall.parse_tool_call/1` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo_toolcall.strip_tool_call_markup/1` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo_toolcall.parse_input_json/1` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo_jsonschema.validate/2` | partial | P1 |
| `plugin.ParseManifest` | `praxo_plugin.parse_manifest/1` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo_middleware.call_limit/2` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo_agent.fallback_model/2` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo_middleware.pii_redact/1` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo_sink.pii_redacted/1` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo_middleware.structured_output/3` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo_middleware.tool_selection/1` | parity | P1 |
| `agent/hitl.Interrupt` | `praxo_agent.run_agent/3` | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo_agent.run_agent/3` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo_agent.run_agent/3` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo_candidate.new_options/1` | parity | P2 |
| `agent.Options.Scope` | `praxo_candidate.set_scope/2` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `praxo_candidate.allow_no_policy/2` | parity | P2 |
| `agent.Options.AllowedTools` | `praxo_candidate.allow_all_tools/2` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `praxo_candidate.all_registered_tools/1` | parity | P2 |
| `agent.NewGoverned` | `praxo_candidate.new_options/1` | parity | P2 |
| `agent.Agent.Run` | `praxo_candidate.run/3` | parity | P2 |
| `agent.Options.Policy` | `praxo_candidate.new_options/1` | parity | P2 |
| `agent.Options.RequirePolicy` | `praxo_candidate.allow_no_policy/2` | parity | P2 |
| `agent.Options.ModelMiddleware` | `praxo_candidate.model_middleware/2` | parity | P2 |
| `agent/types.ModelMiddleware` | `praxo_candidate.model_middleware/2` | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `praxo_candidate.on_tool_result/2` | parity | P2 |

Released execution acceptance for requirements without an additional Go symbol:

- GOV-01: missing Policy rejects with `AGENT_POLICY_REQUIRED` unless
  `allow_no_policy` is independently set. Status: parity. Phase: P2.
- GOV-02: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit `[]`
  allows zero tools. Status: parity. Phase: P2.
- GOV-03: `all_registered_tools/1` and `allow_all_tools/2` snapshot names at
  assembly. Status: parity. Phase: P2.
- GOV-04: every `praxo_candidate:run/3` entry revalidates and copies the
  effective configuration, including direct construction. Status: partial.
  Phase: P2.
- GOV-05: independent Policy and tool-scope opt-outs do not disable each other,
  Policy denial, approvals, cancellation, or limits. Status: parity. Phase: P2.
- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to
  the final authorized name/id/arguments after middleware replacement, HITL
  edit and HITL respond; the original proposal is not mutated. Status: parity.
  Phase: P2.
- EXEC-02: streaming and non-streaming calls compose the same declared
  `model_middleware` ordering around one base model call. Status: parity.
  Phase: P2.
- EXEC-03: every started batch outcome reaches `on_tool_result`, including an
  outcome after an earlier failure; the first error stays primary. Status:
  parity. Phase: P2.
- EXEC-04: pre-commit cancellation prevents completion with exactly one terminal
  event; a committed completion is not overwritten. Status: parity. Phase: P2.
- EXEC-05: the first primary tool error survives secondary cleanup and reporting
  failures. Status: parity. Phase: P2.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED`
  without rollback or an opposite `run.failed`. Status: parity. Phase: P2.
- ERR-01: boundaries expose stable catalog codes independent of message text.
  Status: parity. Phase: P2.
- ERR-02: native causes are retained locally and excluded from the default
  `code`/`category`/`operation` projection. Status: parity. Phase: P2.
- ERR-03: execution state, reason code and effect certainty stay independent;
  certainty defaults to `unknown` and a code never authorizes retry. Status:
  parity. Phase: P2.
- OBS-01: `metric_labels/1` accepts only `code`, `category` and `operation` and
  rejects correlation ids, messages, tool names, URLs, arguments and causes.
  Status: parity. Phase: P2.
- SPEC-01: no optional capability beyond the listed surface is claimed. Status:
  n/a. Phase: P1.

## Historical Execution Contract 0.3.0

Erlang package `0.14.0` historically released contract `SPEC_VERSION` 0.3.0.
The `praxo_candidate` modules are part of the released API snapshot;
`praxo_agent` remains the shipped permissive compatibility path. Current
`python language/erlang/api-snapshot.py --check` verifies
`language/erlang/api/0.24.0.txt`, and `--candidate` verifies
`language/erlang/api/candidate-0.24.0.txt`. Migration notes and remaining
boundaries: `language/erlang/CANDIDATE.md` and `language/erlang/CHANGELOG.md`.

Released public symbol inventory beyond the rows above:

- `released_spec_version/0` reports the `0.4.0` released contract binding;
  `version/0` and `target_spec_version/0` report the `0.24.0` API and the
  historical `0.3.0` candidate target respectively.
- `new_options/1` wraps the legacy option map. Omitted scope is `undefined`,
  explicit empty scope is `[]`, and `allow_no_policy/2` and `allow_all_tools/2`
  are independent boolean opt-outs.
- `run/3` revalidates and copies the effective configuration at every entry,
  including direct construction. It snapshots model, Policy and callback
  references, the resolved scope, scoped tool bindings, model middleware
  wrappers, tool-result observers and advertised specs. Referenced service
  internals remain caller-owned.
- `model_middleware/2` declares ordered model middleware factories shared by
  streaming and non-streaming calls. Each factory receives the next handler and
  returns a `fun(Kind, Request) -> Result` handler for `generate` or `stream`.
- `on_tool_result/2` observes every started tool outcome as
  `fun(Call, Value, Error)`.
- `effects/1`, `outcome/1`, `effect_certainties/0` and `execution_states/0`
  expose ERR-03 effect certainty as `committed`, `no-effect` or `unknown`.
  Certainty defaults to `unknown`; retry requires verified effect certainty plus
  explicit retry safety.
- `metric_labels/1` exposes OBS-01 bounded metric labels. Run/session
  identifiers, messages, tool names, URLs, arguments and causes are rejected.
- `praxo_candidate_errors` retains a native `cause` locally and its
  `classify/2` and `projection/1` provide the finite boundary catalog and the
  allowlisted `code`/`category`/`operation` projection used for `run.failed`
  events. Unsupported streaming is distinct from provider stream and stream
  delivery failure.

Deterministic native protocol: `language/erlang/tests/praxo_candidate_tests.erl`
covers GOV-01 through GOV-05 and ERR-01/02.
`language/erlang/tests/praxo_execution_tests.erl`, run by
`language/erlang/run-tests.py`, adds named native tests:
`exec01_effective_history`, `exec01_hitl_history`, `exec01_batch_history`,
`exec02_model_middleware_order`, `exec03_batch_outcome_observation`,
`exec04_cancellation_commit_ordering`, `exec05_primary_error_precedence`,
`exec06_completion_delivery_failure`, `err03_effect_certainty` and
`obs01_metric_labels`.

Packaged consumer: `language/erlang/packaged-consumer.py` builds the OTP
application with `rebar3 compile`, stages `_build/default/lib/praxo_core` in an
isolated temporary directory outside the checkout, and runs governed allow and
Policy-deny scenarios from the staged artifact with no source load fallback.
SPEC 0.4.0 artifact consumer: `language/erlang/tests/run_spec04_artifact_consumer.py`
stages sources, tests and active fixtures outside the checkout, compiles `.beam`
files in the isolated install, verifies module origins, version and contract,
runs all native SPEC04 suites, and runs the omission negative control.

Remaining gaps stay `partial` or `n/a` rather than accepted: full exporter
privacy for arbitrary application sinks, durable effects or an effect ledger,
execution-deadline integration, remote framework code handling, secondary-error
storage, full Go hook parity, live provider verification, and external registry
publication. The Go reference tests remain reference evidence; the native
Erlang tests above establish the Erlang behavior.
