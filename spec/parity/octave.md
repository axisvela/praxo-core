# Octave Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source `0.24.0` (source tag `octave/v0.24.0` source tag not created yet (staged in source metadata)) binds
the shared MATLAB/Octave Core to active `SPEC_VERSION` 0.4.0. It adds public approval-integrity governance on the
Agent path, strict portable configuration/MCP preflight and lifecycle, and
governed delegation with shared root budgets, frozen scope, inherited policy,
cancellation, and real Agent execution. The Octave layer passes all eleven
active vector groups, its core/candidate/execution tests, the 11 common `0.4.0`
governance vectors, 40-case configuration manifest, 8 shared configuration
scenarios, MCP lifecycle and loopback transport-seam cases, 17 delegation
traces, real Agent tests, native serial admission boundary tests, the released
public API snapshot, and isolated packaged consumers under GNU Octave 11.3.0.
Native MATLAB is outside this package and remains unverified. `partial` marks
a surface that covers the vector behavior and common path but not every
optional Go hook or provider adapter. `n/a` marks a Go surface with no Octave
equivalent claim.

| Go symbol | Octave symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo.message` | parity | P1 |
| `model.Request` | `praxo.request` | parity | P1 |
| `model.Response` | `praxo.response` | parity | P1 |
| `model.Usage` | `praxo.usage` | parity | P1 |
| `tool.Tool` | `praxo.tool` | parity | P1 |
| `tool.SpecProvider` | `praxo.provided_spec` | parity | P1 |
| `tool.Registry` | `praxo.agent_options` | partial | P1 |
| `event.Event` | `praxo.event` | parity | P1 |
| `event.Sink` | `praxo.event_new` | parity | P1 |
| `policy.Decision` | `praxo.decision` | parity | P1 |
| `policy.PathChecker` | `praxo.path_checker` | parity | P1 |
| `memory.Store` | `praxo.memory_store` | parity | P1 |
| `memory.Record` | `praxo.memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `praxo.checkpoint_new` | parity | P1 |
| `agent/context.ContextBudget` | `praxo.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `praxo.estimate_tokens` | parity | P1 |
| `agent.Agent` | `praxo.agent_run` | parity | P1 |
| `agent.Options` | `praxo.agent_options` | parity | P1 |
| `agent.New` | `praxo.candidate_agent` | parity | P1 |
| `agent/stream.StreamPart` | `praxo.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `praxo.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo.validate_schema` | partial | P1 |
| `plugin.ParseManifest` | `praxo.validate_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo.pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `praxo.pii_redacted_sink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo.tool_selection` | parity | P1 |

| Go symbol | Octave symbol | Status | Phase |
| --- | --- | --- | --- |
| `agent/hitl.Interrupt` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptAction` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo.agent_run` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo.agent_run` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo.agent_options` | parity | P2 |

Released execution acceptance for requirements without an additional Go symbol:

- GOV-01: missing Policy rejects with `AGENT_POLICY_REQUIRED` unless
  `allowWithoutPolicy` is independently set. Status: parity. Phase: P2.
- GOV-02: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; an explicit
  empty scope allows zero tools. Status: parity. Phase: P2.
- GOV-03: all-registered scope snapshots names when `candidate_agent` assembles
  the run. Status: parity. Phase: P2.
- GOV-04: every `candidate_run` entry revalidates and copies the effective
  configuration; referenced function-handle internals remain caller-owned.
  Status: partial. Phase: P2.
- GOV-05: independent Policy and tool-scope opt-outs do not disable each other,
  Policy denial, approvals, cancellation, or call limits. Status: parity. Phase:
  P2.
- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to
  the final authorized name/id/arguments after middleware replacement, HITL
  edit, and HITL respond; the original proposal is not mutated. Status: parity.
  Phase: P2.
- EXEC-02: streaming and non-streaming calls compose the same declared
  `modelMiddleware` ordering around one base model call. Status: parity. Phase:
  P2.
- EXEC-03: every started batch outcome reaches `onToolResult`, including an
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
- ERR-03: execution state, reason code, and effect certainty stay independent;
  certainty defaults to `unknown` and a code never authorizes retry. Status:
  parity. Phase: P2.
- OBS-01: `candidate_metric_labels` accepts only `code`, `category`, and
  `operation` and rejects correlation ids, messages, tool names, URLs,
  arguments, and causes. Status: parity. Phase: P2.
- SPEC-01: no optional capability beyond the listed surface is claimed. Status:
  n/a. Phase: P1.

## Execution Contract 0.3.0

Octave package `0.13.0` releases contract `SPEC_VERSION` `0.3.0`.
`candidate_run` and the controlled `candidate_agent` entry are the governed
surface; `agent_run` remains the shipped permissive compatibility path. The
default `python language/octave/api-snapshot.py --check` verifies the released
`language/octave/api/0.13.0.txt` snapshot, which now includes the formerly
candidate-only symbols. `--check-candidate` remains coherent at the same version
and verifies `language/octave/api/candidate-0.13.0.txt`. Migration and remaining
boundaries: `language/octave/CANDIDATE.md` and `language/octave/CHANGELOG.md`.

Released public symbol inventory beyond the rows above:

- `candidate_version` reports the `0.13.0` API, the `0.3.0` target contract,
  and the released `0.3.0` contract binding.
- `execution_controls` and `candidate_agent` carry independent Policy and
  tool-scope opt-outs, assembly-time all-registered name snapshots, and a frozen
  configuration copy.
- `candidate_run` and `candidate_execute` revalidate and copy the effective
  configuration at every entry. They support ordered `middleware` (`beforeRun`,
  `afterRun`, `beforeTool`), ordered `modelMiddleware` wrappers, and an
  `onToolResult` observation seam.
- `candidate_failure` keeps stable boundary classification, local native-cause
  retention, and the allowlisted `code`/`category`/`operation` projection used
  for `run.failed` events. Unsupported streaming is distinct from provider
  stream and stream delivery failure.
- `candidate_effects`, `candidate_outcome`, `candidate_execution_outcome`,
  `candidate_effect_certainty`, and `candidate_execution_states` expose ERR-03
  effect certainty as `committed`, `no-effect`, or `unknown`. Certainty defaults
  to `unknown`; retry requires verified effect certainty plus explicit retry
  safety.
- `candidate_metric_fields`, `candidate_metric_labels`, `candidate_metric_labels_from_error`,
  and `candidate_catalog` expose OBS-01 bounded metric labels. Run/session
  identifiers, messages, tool names, URLs, arguments, and causes are rejected.

Deterministic native protocol: `language/octave/tests/test_candidate.m` covers
GOV-01 through GOV-05 and ERR-01/02. It also adds named native tests:
`test_exec01_effective_call_history`, `test_exec02_model_middleware_order`,
`test_exec03_batch_outcome_observation`, `test_exec04_cancellation_commit_ordering`,
`test_exec05_primary_error_precedence`, `test_exec06_completion_delivery_failure`,
`test_err03_effect_certainty`, and `test_obs01_metric_labels`.

Packaged consumer: `language/octave/consumer-test.py` builds the Octave package
archive, extracts it into an isolated temporary directory, and runs governed
allow and Policy-deny scenarios from the packaged `inst` path with no checkout
source fallback.

Honest gaps remain `partial` or `n/a` rather than accepted: exporter-specific
metrics emission, durable effects or an effect ledger, execution-deadline
integration, remote framework code handling, secondary-error storage, full Go
hook parity, live provider verification, and external registry publication.
The Go reference tests remain reference evidence; the native Octave tests above
establish the Octave behavior.

## Active Execution Contract 0.4.0

Octave `0.22.0` shares the public `0.4.0` entry points implemented in
`language/matlab-octave-core/+praxo`.

Public entry points beyond the rows above (not additional Go symbols):

- Governance: `praxo.contract04_governance` drives the 11 common active
  governance vectors through the public Octave candidate Agent path
  (`praxo.agent_options`, `praxo.execution_controls`, `praxo.candidate_agent`,
  `praxo.candidate_run`); the Go-only `on-tool-call` seam is explicitly
  skipped with reason and not counted as passed.
- Configuration/MCP: `praxo.config04_validate`, `praxo.config04_validate_file`,
  and `praxo.config04_load` implement bounded strict JSON validation, schema and
  semantic diagnostics, exact `0.4.0` binding, MCP preflight/ownership,
  extension preflight/activation, reverse cleanup, and idempotent release.
- Delegation: `praxo.delegation04_limits`, `praxo.delegation04_root`,
  `praxo.delegation04_manager`, and `praxo.delegation04_trace` implement strict
  root limits, frozen scope, inherited policy, shared root ledger, reservation
  semantics, cancellation, real Agent child runs, and native serial admission.

Acceptance evidence (status `parity` on the shared native core, Phase P2):
`GOV4-01`..`GOV4-03`, `CONFIG4-01`..`CONFIG4-04`, `MCP4-01`..`MCP4-03`, and
`DELEG4-01`..`DELEG4-06` are covered by
`language/matlab-octave-core/tests/test_contract04_*.m` and
`language/octave/tests/`. The legacy `portable_config` `0.3.0` loader remains
`0.3.0`-only and rejects `0.4.0` documents; the generic subagent manager does
not acquire governed delegation automatically. GNU Octave 11.3.0 is
single-threaded, so admission is verified at the native serial boundary, not
as thread concurrency. MCP lifecycle/transport tests use caller-supplied
loopback transport seams and real MCP client framing, not native socket
interoperability. An isolated `pkg install -nodeps` consumer and omission
negative control verify the packaged artifact; native MATLAB remains
unverified.

## Optional Process Host

`praxo.PluginProcess` is a Java-backed text-payload host. Windows Octave tests
cover echo, remote denial, timeout termination, and stop. Cancel-before-kill,
binary payloads, and concurrent calls are not implemented; this is partial
process-host support, not full protocol parity.
