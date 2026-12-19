# OCaml Parity

- Tier: core
- SPEC_VERSION: 0.3.0

Released source tag `ocaml/v0.17.0` ships a native Core implementation bound to
the execution contract `0.3.0`. It passes all eleven active vector groups, the
core, candidate, and execution native tests, the released public API snapshot,
and an isolated staged consumer. `partial` marks a surface that covers the
vector behavior and common path but not every optional Go hook or provider
adapter. `n/a` marks a Go surface with no OCaml equivalent claim. Local
validation uses OCaml 4.14.2 bytecode; `ocamlopt` is not required by the declared
gate.

| Go symbol | OCaml symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo_core.core_message` | parity | P1 |
| `model.Request` | `Praxo_core.request` | parity | P1 |
| `model.Response` | `Praxo_core.response` | parity | P1 |
| `model.Usage` | `Praxo_core.usage` | parity | P1 |
| `tool.Tool` | `Praxo_core.tool` | parity | P1 |
| `tool.SpecProvider` | `Praxo_core.tool_spec` | parity | P1 |
| `tool.Registry` | `Praxo_core.agent_options` | partial | P1 |
| `event.Event` | `Praxo_core.core_event` | parity | P1 |
| `event.Sink` | `Praxo_core.sink` | parity | P1 |
| `policy.Decision` | `Praxo_core.decision` | parity | P1 |
| `policy.PathChecker` | `Praxo_core.path_checker` | parity | P1 |
| `memory.Store` | `Praxo_core.memory_store` | parity | P1 |
| `memory.Record` | `Praxo_core.memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `Praxo_core.checkpoint_allowlist` | parity | P1 |
| `agent/context.ContextBudget` | `Praxo_core.context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `Praxo_core.estimate_tokens` | parity | P1 |
| `agent.Agent` | `Praxo_core.run_agent` | parity | P1 |
| `agent.Options` | `Praxo_core.agent_options` | parity | P1 |
| `agent.New` | `Praxo_core.agent_options` | parity | P1 |
| `agent/stream.StreamPart` | `Praxo_core.stream_kinds` | partial | P1 |
| `toolcall.ParseToolCall` | `Praxo_core.parse_tool_call` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `Praxo_core.strip_tool_call_markup` | parity | P1 |
| `toolcall.ParseInputJSON` | `Praxo_core.parse_input_json` | parity | P1 |
| `tool/jsonschema.Schema` | `Praxo_core.validate_schema` | partial | P1 |
| `plugin.ParseManifest` | `Praxo_core.validate_manifest` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `Praxo_core.call_limit` | parity | P1 |
| `agent/middleware.FallbackModel` | `Praxo_core.fallback_model` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `Praxo_core.pii_redact` | parity | P1 |
| `agent/middleware.PIIRedactedSink` | `Praxo_core.pii_redacted_sink` | parity | P1 |
| `agent/middleware.StructuredOutput` | `Praxo_core.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo_core.tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `interrupt_approve` | parity | P2 |
| `agent/hitl.InterruptDecision` | `interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `interrupt_handler` | parity | P2 |
| `agent.Options.OnInterrupt` | `agent_options` | parity | P2 |
| `agent.Options.Scope` | `Praxo_candidate.options` `scope` (released) | parity | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo_candidate.allow_without_policy` (released) | parity | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo_candidate.all_registered_tools` (assembly-time name snapshot) | parity | P2 |
| `agent.Agent.Run` | `Praxo_candidate.run`, `Praxo_candidate.run_stream`, `Praxo_candidate.Execution_failure`, `Praxo_candidate.Boundary` (released) | parity | P2 |
| `agent.Options.ModelMiddleware` | `Praxo_candidate.model_middleware` (released) | parity | P2 |
| `agent/types.ModelMiddleware` | ordered `Praxo_candidate.model_middleware` wrappers composed around one base call | parity | P2 |

## Released Execution Contract 0.3.0

Package `0.15.0` releases contract `SPEC_VERSION` `0.3.0`. The governed entry
points are `Praxo_candidate.run` and `Praxo_candidate.run_stream`;
`Praxo_core.run_agent` remains the shipped permissive compatibility path. The
default `python language/ocaml/api-snapshot.py --check` verifies the released
`language/ocaml/api/0.15.0.txt` snapshot, which now includes the formerly
candidate-only declarations. Migration and remaining boundaries:
`language/ocaml/CANDIDATE.md` and `language/ocaml/CHANGELOG.md`.

Released public symbol inventory beyond the rows above:

- `Praxo_candidate.options` wraps the legacy option surface in a released record
  with omitted scope represented by `None`, explicit empty scope by `Some []`,
  independent `allow_no_policy` and `allow_all_tools` opt-outs, plus
  `model_middleware`, `tool_middleware`, `on_tool_result`, `cancellation`, and
  `cleanups` seams.
- `Praxo_candidate.run` and `Praxo_candidate.run_stream` revalidate and copy the
  effective configuration at every entry, including direct construction. They
  snapshot model, Policy and callback references, configuration containers,
  scoped tool bindings, middleware wrappers, outcome observers, and advertised
  specs. Referenced service internals remain caller-owned.
- `Praxo_candidate.candidate_version`, `Praxo_candidate.target_spec_version`, and
  `Praxo_candidate.released_spec_version` report the `0.15.0` API and the
  `0.3.0` contract binding.
- `Praxo_candidate.Boundary.classify`, `project`, `at`, and `call` expose the
  finite boundary catalog and an allowlisted `code`/`category`/`operation`
  projection used for `run.failed` events. Candidate failures retain a local
  native cause. Unsupported streaming is distinct from provider stream and
  stream delivery failure.
- `Praxo_candidate.effect_certainty_name`, `Praxo_candidate.effect_certainties`,
  `Praxo_candidate.effects`, `Praxo_candidate.execution_states`,
  `Praxo_candidate.execution_outcome`, and `Praxo_candidate.outcome` expose
  ERR-03 effect certainty as `committed`, `no-effect`, or `unknown`. Certainty
  defaults to `unknown`; retry requires verified effect certainty plus explicit
  retry safety.
- `Praxo_candidate.metric_fields`, `Praxo_candidate.metric_labels`, and
  `Praxo_candidate.metric_labels_from_error` expose OBS-01 bounded metric
  labels. Run/session identifiers, messages, tool names, URLs, arguments, and
  causes are rejected.

Requirement rows for the released execution contract:

- GOV-01: missing Policy rejects with `AGENT_POLICY_REQUIRED` unless
  `allow_no_policy` is independently set. Status: parity. Phase: P2.
- GOV-02: omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`; explicit
  `Some []` allows zero tools and still denies a requested tool. Status:
  parity. Phase: P2.
- GOV-03: `all_registered_tools` and `allow_all_tools` snapshot names at
  assembly; later registration does not expand authority. Status: parity.
  Phase: P2.
- GOV-04: every `run`/`run_stream` entry revalidates and copies the effective
  configuration. Status: partial. Phase: P2.
- GOV-05: independent Policy and tool-scope opt-outs do not disable each other,
  Policy denial, approvals, cancellation, or resource limits. Status: parity.
  Phase: P2.
- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to the
  final authorized name/id/arguments after middleware replacement and HITL edit;
  the original proposal is not mutated. Status: parity. Phase: P2.
- EXEC-02: streaming and non-streaming calls compose the same declared
  `model_middleware` ordering around one base model call. Status: parity.
  Phase: P2.
- EXEC-03: every started batch outcome reaches `on_tool_result`, including an
  outcome after an earlier failure; the first error stays primary. Status:
  parity. Phase: P2.
- EXEC-04: pre-commit cancellation prevents completion with exactly one
  terminal event; a committed completion is not overwritten. Status: parity.
  Phase: P2.
- EXEC-05: the first primary tool error survives secondary cleanup and
  reporting failures. Status: parity. Phase: P2.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED`
  without rollback or an opposite `run.failed`. Status: parity. Phase: P2.
- ERR-01: boundaries expose stable catalog codes independent of message text.
  Status: parity. Phase: P2.
- ERR-02: native causes are retained locally and excluded from the default
  `code`/`category`/`operation` projection. Status: parity. Phase: P2.
- ERR-03: execution state, reason code, and effect certainty stay independent;
  certainty defaults to `unknown` and no code authorizes retry. Status: parity.
  Phase: P2.
- OBS-01: `metric_labels` accepts only `code`, `category`, and `operation` and
  rejects correlation ids, messages, tool names, URLs, arguments, and causes.
  Status: parity. Phase: P2.
- SPEC-01: no optional capability beyond the listed surface is claimed. Status:
  n/a. Phase: P1.

Deterministic native protocol: `language/ocaml/tests/praxo_tests.ml` via
`python language/ocaml/run-tests.py` covers GOV-01 through GOV-05 and ERR-01/02
in `test_candidate`, and adds named execution tests
`test_exec_01_effective_call_history`, `test_exec_02_model_middleware_order`,
`test_exec_03_batch_outcome_observation`,
`test_exec_04_cancellation_commit_ordering`,
`test_exec_05_primary_error_precedence`,
`test_exec_06_completion_delivery_failure`, `test_err_03_effect_certainty`, and
`test_obs_01_metric_labels`.

Packaged consumer: `language/ocaml/tests/package-consumer/run.py` stages the
released source modules into an isolated temporary directory, compiles them with
the local bytecode compiler, and runs governed allow and Policy-deny scenarios
from the staged artifact with no checkout source fallback. Dune is not installed
locally, so the staging harness uses `ocamlc` directly rather than `dune exec`.

Honest gaps remain `partial` or `n/a` rather than accepted: full exporter-native
metrics emission, durable effects or an effect ledger, execution-deadline
integration, remote framework code handling, secondary-error storage, every
optional Go hook, live provider verification, and external registry publication.
The Go reference tests remain reference evidence; the native OCaml tests above
establish the OCaml behavior.
