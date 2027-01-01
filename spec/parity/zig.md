# Zig Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source tag `zig/v0.24.0` (version `0.24.0`, source tag not created yet (staged in source metadata); no
central-registry publication inferred) binds
the Zig implementation to execution contract `SPEC_VERSION` 0.4.0. Public native
0.4.0 modules are exposed through `src/contract04.zig`: `contract04/spec.zig`,
`strict_json.zig`, `schema.zig`, `portable.zig`, and `delegation.zig`.

## Lifecycle Observation 0.5.0

| Go symbol | Language symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent.LifecycleKind` | `lifecycle.Kind` | partial | P2 |
| `agent.LifecyclePhase` | `lifecycle.Phase` | partial | P2 |
| `agent.LifecycleOutcome` | `lifecycle.Outcome` | partial | P2 |
| `agent.LifecycleError` | `lifecycle.outcomeFor` bounded mapping | partial | P2 |
| `agent.LifecycleEvent` | `lifecycle.Event` | partial | P2 |
| `agent.LifecycleObserver` | `lifecycle.Observer` | partial | P2 |
| `agent.Options.Lifecycle` | `options.lifecycle_observer`, `otel_lifecycle.LifecycleAdapter` | partial | P2 |
| `correlation.ParseTraceParent` | `correlation.propagation.validateTraceParent` | partial | P2 |
| `correlation.FormatTraceParent` | `correlation.propagation.formatTraceParent` | partial | P2 |
| `correlation.ParseTraceState` | `correlation.propagation.parseTraceState` | partial | P2 |

`src/lifecycle_test.zig` passes with allocator ownership and lifecycle/OTLP assertions; `src/otel_test.zig` and conformance also pass locally with Zig 0.17.0 and the API snapshot is current. No live collector is claimed.

## Execution Contract 0.4.0

Current package version `0.23.0`; API snapshot `api/0.23.0.txt`. Native SPEC 0.4.0
suites are `src/spec04_governance.zig`, `src/spec04_configuration.zig`,
`src/spec04_lifecycle.zig`, `src/spec04_delegation.zig`,
`src/spec04_delegation_agent.zig`, shared fixture support
`src/spec04_support.zig`, and aggregator `src/spec04_test.zig` wired into
`src/portable_shared_test.zig` (CI `zig test`) and
`tests/run_spec04_local_noexe.py` (local shared-library `ctypes`, no `.exe`).
`tests/run_spec04_artifact_consumer.py` stages the canonical package outside the
checkout with an omission negative control and defaults to native CI mode, with
`--no-exe` / `PRAXO_NO_EXE=1` local mode.

- **GOV4-01**: Zig surface and acceptance: Final tool target/arguments snapshot, scope check, and post-preparation authorization on the real `candidate.Candidate` path; nested mutation and tool-name-change vectors; parity; P1
- **GOV4-02**: Zig surface and acceptance: Approval callback mutation snapshot integrity (approved-original-once branch); HITL edit reauthorized; policy backend errors fail closed (`POLICY_ERROR` / `AGENT_POLICY_FAILED`); parity; P1
- **GOV4-03**: Zig surface and acceptance: Unmodified approval executes once, rejection has zero effects, history/result IDs/effects refer to final call; Go-only `on-tool-call` seam skipped with reason; parity; P1
- **GOV4 negatives**: Zig surface and acceptance: `negativeCases` recorded; recalled memory remains untrusted user-role data and denied tool prompt has zero effects; parity; P1
- **CONFIG4-01**: Zig surface and acceptance: Bounded UTF-8 strict JSON in `contract04.strict_json` rejects duplicate keys, trailing data, invalid UTF-8, non-finite/nested overflow numbers, unknown/null fields, invalid integer ranges; 40 `config-manifest.json` cases pass; parity; P1
- **CONFIG4-02**: Zig surface and acceptance: Exact installed contract binding (`CONFIG_CONTRACT_UNSUPPORTED` on mismatch/no downgrade) and trusted host model/policy/tool resolution; 8 `configuration.json` scenarios pass; parity; P1
- **CONFIG4-03**: Zig surface and acceptance: Explicit policy and `none`/`named`/`all-registered` scope retain 0.3.0 governance; declared tool identities frozen at assembly; allow/deny real runs; parity; P1
- **CONFIG4-04**: Zig surface and acceptance: Required dependencies/extension plans preflight before transport open; partial rollback preserves primary error with bounded cleanup diagnostics; revision pinned; closed handle rejects run; parity; P1
- **MCP4-01**: Zig surface and acceptance: Declarations allow only ID, `host-bound` transport, requiredness, capability names, binding IDs; inline commands/secrets rejected; parity; P1
- **MCP4-02**: Zig surface and acceptance: Required unresolved/mismatched/unsupported bindings reject; absent optional binding records explicit skip; present mismatched optional binding rejects; parity; P1
- **MCP4-03**: Zig surface and acceptance: All required MCP bindings resolved before opening transports; declared server grants no tool authority; composed tools still require binding/scope/policy/approval; borrowed resources untouched; candidate-owned transports closed once on failure/teardown with bounded cleanup; parity; P1
- **DELEG4-01**: Zig surface and acceptance: Child tools subset of parent delegable frozen scope and host ceiling; widening rejected; empty scope valid; later registration/replacement cannot widen; parity; P1
- **DELEG4-02**: Zig surface and acceptance: Every inherited parent policy mandatory; child policy only narrows; parent denial/error cannot be converted to allow; final child HITL edit reauthorized; parity; P1
- **DELEG4-03**: Zig surface and acceptance: Root-owned atomic shared ledger for `childRuns`/`modelCalls`/`toolCalls`; explicit non-negative integer limits; no copied/replenished ledger; 17 traces plus shared-budget real Agent runs; parity; P1
- **DELEG4-04**: Zig surface and acceptance: Admit before queue and debit `childRuns` once; reserve before dispatch and debit once; pre-dispatch release; started/failed operations and unknown-effect failures never refund; parity; P1
- **DELEG4-05**: Zig surface and acceptance: Root depth 0 and immutable `maxDepth`; trusted parent depth+1; overflow, unknown/foreign parent, and reset attempts rejected before effects; parity; P1
- **DELEG4-06**: Zig surface and acceptance: Queued cancellation prevents runner entry and effects; in-flight cancellation propagates without refunding dispatch debit; concurrent admission exact capacity without oversubscription (thread-based, 4 admitted/20 denied); parity; P1
- **Legacy isolation**: Zig surface and acceptance: Existing `portable_shared_config.load` accepts `0.3.0` documents and rejects `0.4.0` before model resolution; legacy `candidate.TARGET_SPEC_VERSION = "0.3.0"` kept isolated; parity; P1

Delegation concurrency uses native Zig threads (`std.Thread.spawn` + mutex/atomic
synchronization, `src/contract04/sync.zig`), not serial admission. Run revisions
use SHA-256 over the raw input and definition digest; MCP discovery does not grant
tool authority. Remaining gaps stay `partial` or `n/a`: live MCP transport
verification is outside the host-bound configuration scope, durable/distributed
budgets and exactly-once effects are not claimed, and full Go hook parity is not
claimed.

## Execution Contract 0.3.0

Released source tag `zig/v0.21.0` ships the core loop bound to execution contract
`SPEC_VERSION` 0.3.0. The formerly opt-in `candidate` module is now part of the
released API: governed entry validation, explicit tool scope, assembly-time scope
snapshotting, model and tool middleware seams, batch tool-result observation,
cancellation versus terminal commit ordering, primary-error precedence, effect
certainty, bounded metric labels, and completion delivery handling. The Core
passes all eleven active 0.3.0 vector groups, the native candidate and execution
contract tests, the released public API snapshot, and an isolated packaged
consumer. `partial` marks a surface that covers the vector behavior and common
path but not every optional Go hook or provider adapter. `n/a` marks a Go surface
with no Zig equivalent claim. Plugin hosts and durable effects remain application
responsibilities.

| Go symbol | Zig symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `models.Message` | parity | P1 |
| `model.Request` | `models.Request` | parity | P1 |
| `model.Response` | `models.Response` | parity | P1 |
| `model.Usage` | `models.Usage` | parity | P1 |
| `tool.Tool` | `agent.Tool` | parity | P1 |
| `tool.SpecProvider` | `agent.Tool.spec` | parity | P1 |
| `tool.Registry` | `agent.Registry` | parity | P1 |
| `event.Event` | `models.Event` | parity | P1 |
| `event.Sink` | `runtime.EventSink` | partial | P1 |
| `policy.Decision` | `models.Decision` | parity | P1 |
| `policy.PathChecker` | `runtime.PathChecker` | parity | P1 |
| `memory.Store` | `runtime.MemoryStore` | parity | P1 |
| `memory.Record` | `models.MemoryRecord` | parity | P1 |
| `checkpoint.Allowlist` | `runtime.CheckpointAllowlist` | parity | P1 |
| `agent/context.ContextBudget` | `runtime.ContextBudget` | parity | P1 |
| `agent/context.EstimateTokens` | `runtime.estimateTokens` | parity | P1 |
| `agent.Agent` | `agent.Agent` | parity | P1 |
| `agent.Options` | `agent.AgentOptions` / `candidate.Options` | parity | P1 |
| `agent.New` | `agent.Agent.init` / `candidate.Candidate.init` | parity | P1 |
| `agent/stream.StreamPart` | `models.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `parseToolCall` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `stripMarkup` | parity | P1 |
| `toolcall.ParseInputJSON` | `parseInputJson` | parity | P1 |
| `tool/jsonschema.Schema` | `validate` | partial | P1 |
| `plugin.ParseManifest` | `parseManifest` | parity | P1 |
| `pkg/plugin/host/process.Host` | `plugin_process.start` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `middleware.CallLimit` | parity | P1 |
| `agent/middleware.FallbackModel` | `middleware.Fallback` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `middleware.PiiRedactor` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `runtime.PiiRedactedSink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `middleware.StructuredOutput` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `middleware.ToolSelection` | parity | P1 |
| `agent/hitl.Interrupt` | `agent.Interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `agent.InterruptAction` | parity | P2 |
| `agent/hitl.InterruptDecision` | `agent.InterruptDecision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `agent.InterruptHandler` | parity | P2 |
| `agent.Options.OnInterrupt` | `AgentOptions.onInterrupt` / `onInterruptDecision` | parity | P2 |
| `agent.Options.Scope` | `candidate.ToolScope` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `candidate.Options.allow_no_policy` | parity | P2 |
| `agent.Options.RequirePolicy` | `candidate.Options.require_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `candidate.Candidate.init` snapshot | parity | P2 |
| `agent.NewGoverned` | `candidate.Candidate` | parity | P2 |
| `agent.Agent.Run` | `candidate.Candidate.run` | parity | P2 |
| `agent.Options.ModelMiddleware` | `candidate.Options.model_middleware` | parity | P2 |
| `agent/types.ModelMiddleware` | `candidate.ModelMiddleware` | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `candidate.Options.on_tool_result` | parity | P2 |
| `agent.StatusCancelled` | `candidate.CancelToken` | parity | P2 |

Released execution acceptance for requirements without an additional Go symbol:

- GOV-01: missing Policy rejects with `AGENT_POLICY_REQUIRED` unless
  `allow_no_policy` is independently set. Status: parity. Phase: P1.
- GOV-02: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit empty
  scope allows zero tools. Status: parity. Phase: P1.
- GOV-03: `allow_all_registered_tools` snapshots registered names at assembly;
  later registration does not expand authority. Status: parity. Phase: P2.
- GOV-04: every `Candidate.run` entry revalidates and copies the effective
  configuration, including direct construction. Referenced service internals
  remain caller-owned. Status: partial. Phase: P2.
- GOV-05: independent Policy and tool-scope opt-outs do not disable each other,
  configured Policy, approvals, cancellation, or limits. Status: parity. Phase: P1.
- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to the
  final authorized name/id/arguments after tool middleware replacement and HITL
  edit/respond; the original proposal stays unmodified. Status: parity. Phase: P2.
- EXEC-02: streaming and non-streaming calls compose the same declared
  `model_middleware` ordering around one base model call. Status: parity.
  Phase: P2.
- EXEC-03: every started batch outcome reaches `on_tool_result`, including an
  outcome after an earlier failure; the first error stays primary. Status:
  parity. Phase: P2.
- EXEC-04: pre-commit cancellation prevents completion with exactly one terminal
  event; a committed completion is not overwritten by later cancellation.
  Status: parity. Phase: P2.
- EXEC-05: the first primary tool error survives secondary cleanup failure; the
  secondary error is stored separately. Status: parity. Phase: P2.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` with
  committed effect certainty, without rollback or an opposite `run.failed`.
  Status: parity. Phase: P2.
- ERR-01: boundaries expose stable catalog codes independent of message text.
  Status: parity. Phase: P1.
- ERR-02: native causes are retained locally and excluded from the default
  `code`/`category`/`operation` projection. Status: parity. Phase: P2.
- ERR-03: execution state, reason code and effect certainty stay independent;
  certainty defaults to `unknown` and a code never authorizes retry. Status:
  parity. Phase: P2.
- OBS-01: metric labels accept only `code`, `category` and `operation` and reject
  correlation ids, messages, tool names, URLs, arguments and causes. Status:
  parity. Phase: P2.
- SPEC-01: no optional capability beyond the listed surface is claimed. Status:
  n/a. Phase: P1.

## Execution Contract 0.3.0

Zig package `0.13.0` releases contract `SPEC_VERSION` 0.3.0. `src/candidate.zig`,
`src/contract.zig`, `src/options.zig` and `src/execution.zig` are part of the
released API snapshot; `praxo.zig` and `agent.Agent` remain the shipped permissive
compatibility path. The default
`python language/zig/api-snapshot.py --check` verifies `language/zig/api/0.13.0.txt`,
which includes the formerly candidate-only symbols. `--candidate` stays coherent
at the same version and resolves to the same released snapshot.

Released execution symbols beyond the base table:

- `candidate.Options.model_middleware` declares ordered model middleware shared by
  streaming and non-streaming calls.
- `candidate.Options.tool_middleware` can replace or skip a tool call before
  execution; the final call is reauthorized and recorded in history.
- `candidate.Options.on_tool_result` observes every started tool outcome.
- `candidate.Options.on_cleanup` reports secondary cleanup failures without
  replacing the primary error.
- `candidate.Options.completion_sink` reports `run.completed` delivery failure
  separately from the committed execution outcome.
- `candidate.CancelToken` and `candidate.Options.cancel` order cancellation
  against the terminal commit point.
- `candidate.EffectCertainty`, `candidate.ExecutionState`,
  `candidate.retryAuthorized` and `candidate.Failure.effect` expose ERR-03:
  certainty is `committed`, `no-effect` or `unknown`, defaults to `unknown`, and
  retry requires explicit retry safety plus `no-effect`.
- `candidate.MetricLabels`, `candidate.metricLabels` and
  `candidate.metricLabelAllowed` expose OBS-01 bounded metric labels.

Deterministic native protocol: `language/zig/src/execution_test.zig` adds named
regressions:

- `EXEC-01 middleware replacement rewrites recorded calls and result ids`
- `EXEC-01 hitl edit rewrites recorded arguments and keeps proposal intact`
- `EXEC-02 streaming and non-streaming share model middleware ordering`
- `EXEC-03 every started batch outcome is observed after an earlier failure`
- `EXEC-04 cancellation versus terminal commit yields a single terminal event`
- `EXEC-05 first primary error survives secondary cleanup failure`
- `EXEC-06 completion delivery failure keeps committed outcome without run.failed`
- `ERR-03 effect certainty is independent of code and never authorizes retry`
- `OBS-01 metric labels are bounded to code, category and operation`

`language/zig/src/candidate_test.zig` retains the GOV-01 through GOV-05 and
ERR-01/02 candidate regressions. `language/zig/src/conformance.zig` runs the
eleven `SPEC_VERSION` 0.3.0 vector groups.

Packaged consumer: release preparation staged `language/zig/src/*.zig` in an
isolated temporary directory outside the checkout, compiled a consumer importing
the staged `candidate.zig`, and ran governed allow and Policy-deny scenarios with
no checkout source fallback.

Remaining gaps stay `partial` or `n/a` rather than accepted: full exporter privacy
for arbitrary application sinks, durable effects or an effect ledger, execution
deadline integration, remote framework code handling, full Go hook parity, live
provider verification, and external registry publication. The Go reference tests
remain reference evidence; the native Zig tests above establish the Zig behavior.
The repository release binding and `spec/languages.md` matrix are updated by the
release operator.
