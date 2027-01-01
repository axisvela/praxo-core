# R Parity

- Tier: core
- SPEC_VERSION: 0.5.0

Source `0.28.1` (source tag `r/v0.28.1` source tag not created yet (staged in source metadata)) carries
the Core loop with execution contract 0.4.0 governance, native portable configuration/MCP assembly, and governed delegation.
The Core passes all eleven active vector
groups, its core, candidate, and execution tests, the released public API
snapshot, and an isolated packaged consumer. `partial` marks a surface that
covers the vector behavior and common path but not every optional Go hook or
provider adapter. `n/a` marks a Go surface with no R equivalent claim.

| Go symbol | R symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `message` | parity | P1 |
| `model.Request` | `request` | parity | P1 |
| `model.Response` | `response` | parity | P1 |
| `model.Usage` | `usage` | parity | P1 |
| `tool.Tool` | `tool_spec` | partial | P1 |
| `tool.Registry` | `agent_run` | partial | P1 |
| `tool.SpecProvider` | `tool_spec_for` | parity | P1 |
| `event.Event` | `event` | parity | P1 |
| `event.Sink` | `sink_emit` | partial | P1 |
| `policy.Decision` | `path_check` | partial | P1 |
| `policy.PathChecker` | `path_checker` | parity | P1 |
| `memory.Store` | `memory_store` | parity | P1 |
| `memory.Record` | `memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `checkpoint_allowlist` | parity | P1 |
| `agent/context.ContextBudget` | `context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimate_tokens` | parity | P1 |
| `agent.Agent` | `agent_run`, `candidate_run` | parity | P1 |
| `agent.Options` | `candidate_options` / `praxo_candidate_options` | parity | P1 |
| `agent.New` | `candidate_runner`, `config04_load`, legacy `portable_load` | parity | P1 |
| `agent/governeddelegation.Manager` | `governed_delegation`, `delegation04_submit` | partial | P2 |
| `agent/types.Session` | `session` | parity | P1 |
| `agent/types.SessionStore` | not implemented | planned | P2 |
| `agent/stream.StreamPart` | `stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `toolcall_parse` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `toolcall_strip` | parity | P1 |
| `toolcall.ParseInputJSON` | `toolcall_parse_input` | parity | P1 |
| `tool/jsonschema.Schema` | `schema_validate` | partial | P1 |
| `plugin.ParseManifest` | `plugin_parse_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `pii_redacted_sink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `interrupt_approve`, `interrupt_edit`, `interrupt_reject`, `interrupt_respond` | parity | P2 |
| `agent/hitl.InterruptDecision` | `interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `candidate_options(scope = )` / `praxo_candidate_options$scope` | parity | P2 |
| `agent.Options.AllowNoPolicy` | `candidate_options(allow_no_policy = )` / `praxo_candidate_options$allow_no_policy` | parity | P2 |
| `agent.ToolScopeAllRegistered` | `candidate_all_registered_tools` (assembly-time name snapshot) | parity | P2 |
| `agent.Options.ModelMiddleware` | `candidate_options(model_middleware = )` / `praxo_candidate_options$model_middleware` | parity | P2 |
| `agent/types.ModelMiddleware` | ordered `model_middleware` wrappers composed around one base model call | parity | P2 |
| `agent/types.Hooks.OnToolResult` | `candidate_options(on_tool_result = )` / `praxo_candidate_options$on_tool_result` | parity | P2 |

Released execution acceptance for requirements without an additional Go symbol:

- GOV-01: missing Policy rejects with `AGENT_POLICY_REQUIRED` unless
  `allow_no_policy` is independently set. Status: parity. Phase: P2.
- GOV-02: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit
  `character()` allows zero tools. Status: parity. Phase: P2.
- GOV-03: `candidate_all_registered_tools` and `allow_all_tools` snapshot names
  at assembly. Status: parity. Phase: P2.
- GOV-04: every `candidate_run`/`candidate_runner` entry revalidates and copies
  the effective configuration. Status: partial. Phase: P2.
- GOV-05: independent Policy and tool-scope opt-outs do not disable each other,
  Policy denial, approvals, cancellation, or limits. Status: parity. Phase: P2.
- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to
  the final authorized name/id/arguments after middleware replacement, HITL
  edit, and HITL respond; the original proposal is not mutated. Status: parity.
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
- ERR-03: execution state, reason code, and effect certainty stay independent;
  certainty defaults to `unknown` and a code never authorizes retry. Status:
  parity. Phase: P2.
- OBS-01: `candidate_metric_labels` accepts only `code`, `category`, and
  `operation` and rejects correlation ids, messages, tool names, URLs,
  arguments, and causes. Status: partial. Phase: P2.
- SPEC-01: no optional capability beyond the listed surface is claimed. Status:
  n/a. Phase: P1.

## Execution Contract 0.4.0

Source version `0.28.1` (source tag `r/v0.28.1` source tag not created yet (staged in source metadata));
r-universe `0.27.0` publication is recorded separately. `spec_version()` and `candidate_released_spec_version` report `0.4.0`.
The historical candidate target remains `0.3.0`; legacy `portable_load` accepts
only `0.3.0` and rejects `0.4.0`. The generic `subagent_run` remains ungoverned.

- GOV4-01/02/03: `candidate_options` / `candidate_runner` / `candidate_run`
  execute all 11 common vectors and a reference-alias approval edge. Approval
  snapshots execute the original once; explicit edits reauthorize; history and
  result IDs match final execution. The Go-only hook is skipped (1), not passed.
- CONFIG4-01/02/03/04 and MCP4-01/02/03: `config04_load` uses strict bounded
  parsing, trusted bindings, frozen declared tool identities, exact contracts,
  preflighted extension plans and MCP identities/capabilities, optional-absent
  skip reports, owned reverse rollback, borrowed-resource preservation, and
  pinned revisions. `run` and idempotent `release` own the assembly lifecycle.
- DELEG4-01/02/03/04/05/06: `governed_delegation` owns a private ledger and opaque
  parent handles; `delegation04_submit` queues real Agent runs with inherited
  policies and narrowed frozen scope. Native methods implement launch, reserve,
  dispatch, call, release, and recursive cancel. Admission is cumulative;
  started model/tool calls never refund. Single-thread event-loop check/debit
  is atomic; queue admission is bounded and precedes execution.
- Acceptance: `Rscript language/r/tests/spec04.R` runs 40 manifest cases,
  8 configuration cases, 17 native-manager traces, 12 real Agent/queue scenarios,
  governance and MCP lifecycle. `python language/r/tests/run_spec04_concurrency.py`
  sends 24 simultaneous loopback requests to one native R coordinator: 5 admitted
  and completed, 19 denied, 10 model effects and 5 tool effects.
- `python language/r/tests/run_spec04_artifact_consumer.py` builds an R archive,
  installs it outside the checkout with isolated `R_LIBS`, verifies installed
  origin, repeats all suites and concurrent admission, deletes lazy-load runtime
  `R/praxocore.rdb` for a mandatory nonzero omission control, then reruns the
  intact installation. Fixtures and suite files are staged into the archive.
  Pure-R packaging rejects native sources, build hooks and executable payloads;
  installation disables byte compilation and checks for generated `.exe` files.
- Runtime boundary: Windows R 4.6.1 verified; Linux/macOS unverified. MCP tests
  exercise the real MCP client over a caller-supplied JSON-lines loopback seam,
  not native persistent stdio or socket HTTP. The queue serializes Agent runs;
  no cross-process shared-memory ledger or parallel Agent execution is claimed.
  Governed delegation rejects streaming options before admission rather than
  silently switching execution paths.

## Execution Contract 0.3.0

R package `0.17.0` releases contract `SPEC_VERSION` `0.3.0`. `candidate_run` and
`candidate_runner` are the released governed entry points; `agent_run` remains
the shipped permissive compatibility path. The default
`Rscript language/r/api-snapshot.R --check` verifies the released
`language/r/api/0.17.0.txt` snapshot, which now includes the formerly
candidate-only symbols. `--candidate` remains coherent at the same version and
verifies `language/r/api/candidate-0.17.0.txt`. Migration and remaining
boundaries: `language/r/CANDIDATE.md` and `language/r/CHANGELOG.md`.

Released public symbol inventory beyond the rows above:

- `candidate_version`, `candidate_target_spec_version`, and
  `candidate_released_spec_version` report the `0.17.0` API and the `0.3.0`
  contract binding.
- `candidate_options` wraps the legacy option surface in a reference object,
  with omitted scope represented by `NULL`, explicit empty scope by
  `character()`, independent `allow_no_policy` and `allow_all_tools` opt-outs,
  plus `model_middleware` and `on_tool_result` seams.
- `candidate_run` and `candidate_runner` revalidate and copy the effective
  configuration at every entry, including direct construction. They snapshot
  model, Policy, callback references, configuration containers, scoped tool
  bindings, model middleware wrappers, tool-result observers, and advertised
  specs. Referenced service internals remain caller-owned.
- `candidate_all_registered_tools` snapshots registry names at assembly time;
  `candidate_options(allow_all_tools = TRUE)` snapshots them when the options
  object is assembled.
- `candidate_classify` and `candidate_projection` expose the finite boundary
  catalog and an allowlisted `code`/`category`/`operation` projection used for
  `run.failed` events. Candidate errors retain a native `cause` locally.
  Unsupported streaming is distinct from provider stream and stream delivery
  failure.
- `candidate_effects`, `candidate_outcome`, `candidate_execution_outcome`,
  `candidate_effect_certainty`, and `candidate_execution_states` expose ERR-03
  effect certainty as `committed`, `no-effect`, or `unknown`. Certainty defaults
  to `unknown`; retry requires verified effect certainty plus explicit retry
  safety.
- `candidate_metric_fields`, `candidate_metric_labels`, and
  `candidate_metric_labels_from_error` expose OBS-01 bounded metric labels.
  Run/session identifiers, messages, tool names, URLs, arguments, and causes are
  rejected.
- `candidate_wrap_model_middleware` and `candidate_wrap_observer` are the
  released wrappers used for the model middleware ordering and batch outcome
  observation seams.

Deterministic native protocol: `language/r/tests/helpers/candidate_tests.R`
covers GOV-01 through GOV-05 and ERR-01/02. `language/r/tests/helpers/execution_tests.R`,
run by `language/r/tests/run_tests.R`, adds named native tests:
`exec01_effective_call_history`, `exec02_model_middleware_order`,
`exec03_batch_outcome_observation`, `exec04_cancellation_commit_ordering`,
`exec05_primary_error_precedence`, `exec06_completion_delivery_failure`,
`err03_effect_certainty`, and `obs01_metric_labels`.

Packaged consumer: `language/r/tests/package_consumer.R` installs the package
into an isolated temporary library with `R CMD INSTALL`, then runs governed
allow and Policy-deny scenarios from the installed namespace with no checkout
source fallback.

Honest gaps remain `partial` or `n/a` rather than accepted: exporter-specific
metrics emission, durable effects or an effect ledger, execution-deadline
integration, remote framework code handling, secondary-error storage, full Go
hook parity, live provider verification, and external registry publication.
R parallel tool execution uses `parallel::mclapply` or a PSOCK cluster; caller
tool closures must be serializable to worker processes. The Go reference tests
remain reference evidence; the native R tests above establish the R behavior.
