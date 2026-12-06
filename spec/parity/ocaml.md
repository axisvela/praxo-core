# OCaml Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `ocaml/v0.13.0` ships a native Core implementation. It passes
all eleven vector groups, its tests, and its public API snapshot. The agent
integrates opt-in PII redaction, structured output, call limits, and tool
selection; fallback models are supported. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter. Local validation uses OCaml 4.14.2 bytecode; `ocamlopt` is not required
by the declared gate.

| Go symbol | OCaml symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `Praxo_core.core_message` | parity | P1 |
| `model.Request` | `Praxo_core.request` | parity | P1 |
| `model.Response` | `Praxo_core.response` | parity | P1 |
| `model.Usage` | `Praxo_core.usage` | parity | P1 |
| `tool.Tool` | `Praxo_core.tool` | parity | P1 |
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
| `agent/middleware.StructuredOutput` | `Praxo_core.structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `Praxo_core.tool_selection` | parity | P1 |

| `agent/hitl.Interrupt` | `interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `interrupt_approve` | parity | P2 |
| `agent/hitl.InterruptDecision` | `interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `interrupt_handler` | parity | P2 |
| `agent.Options.OnInterrupt` | `agent_options` | parity | P2 |
| `agent.Options.Scope` | `Praxo_candidate.options` `scope` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `Praxo_candidate.allow_without_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `Praxo_candidate.all_registered_tools` (assembly-time name snapshot) | partial | P2 |
| `agent.Agent.Run` | `Praxo_candidate.run`, `Praxo_candidate.run_stream`, `Praxo_candidate.Execution_failure`, `Praxo_candidate.Boundary` (opt-in candidate only) | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. OCaml candidate API version
0.14.0 is opt-in through `Praxo_candidate`, with metadata in
`Praxo_candidate.candidate_version` and `Praxo_candidate.target_spec_version`.
The candidate module is included in the built library and is not re-exported
through `Praxo_core`; released API snapshots are untouched. It is not a release
or full acceptance. Migration and remaining gaps: `language/ocaml/CANDIDATE.md`
and `language/ocaml/CHANGELOG.md`.

Candidate public symbol inventory beyond the rows above:

- `Praxo_candidate.options` wraps the legacy option surface in a candidate record,
  with omitted scope represented by `None`, explicit empty scope by `Some []`,
  and independent `allow_no_policy` and `allow_all_tools` boolean opt-outs.
  `allow_without_policy` and `allow_all_registered_tools` set the opt-outs.
- `Praxo_candidate.all_registered_tools` snapshots registry names into an explicit
  scope at assembly time.
- `Praxo_candidate.run` and `Praxo_candidate.run_stream` revalidate and copy the
  effective configuration at every entry, including direct construction. They
  snapshot model, Policy and callback references, configuration containers,
  scoped tool bindings and advertised specs. Referenced service internals remain
  caller-owned.
- `Praxo_candidate.Execution_failure` adds `failure_code`, `failure_category`,
  `failure_operation` and a local native `failure_cause`.
  `Praxo_candidate.Boundary.classify`, `project`, `at` and `call` expose the
  finite boundary catalog and an allowlisted `code`/`category`/`operation`
  projection used for `run.failed` events. Unsupported streaming is distinct from
  provider stream and stream delivery failure.
- `Praxo_candidate.candidate_version` and
  `Praxo_candidate.target_spec_version` distinguish candidate API metadata and
  target contract from the unchanged released `SPEC_VERSION`.

Deterministic candidate protocol: `language/ocaml/tests/praxo_tests.ml` via
`python language/ocaml/run-tests.py` covers GOV-01 missing Policy before access;
GOV-02 omitted versus explicit empty scope; GOV-03 assembly-time name snapshot;
GOV-04 per-entry validation and configuration copying; GOV-05 independent
opt-outs, configured denial and retained safety checks. ERR-01/02 coverage
exercises stable boundary classification independent of message text, native
causes, trusted identity preservation, spoof rejection, allowlisted failure-event
projection, reporting-failure precedence, completion-delivery safeguards,
unsupported streaming and stream delivery classification. This is implementation
evidence only, not requirement acceptance or final-artifact consumer evidence.

The default `api-snapshot.py --check` still verifies the untouched released
`api/0.13.0.txt`; candidate modules live outside that snapshot. EXEC-01 through
EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy, execution deadline and
cancellation integration, remote-code handling, secondary-error storage,
middleware/hook propagation parity, and final-artifact consumers remain
incomplete or unverified. No 0.3.0 vector groups or release bindings were added
or changed.

