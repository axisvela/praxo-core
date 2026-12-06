# R Parity

- Tier: core
- SPEC_VERSION: 0.2.0

`r/v0.2.0` ships the core loop. The Core passes all eleven vector groups and
checks its public API snapshot. `partial` marks a surface that covers the vector
behavior and common path but not every optional Go hook or provider adapter.

| Go symbol | R symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `message` | parity | P1 |
| `model.Request` | `request` | parity | P1 |
| `model.Response` | `response` | parity | P1 |
| `model.Usage` | `usage` | parity | P1 |
| `tool.Tool` | `tool_spec` | partial | P1 |
| `tool.Registry` | `agent_run` | partial | P1 |
| `tool.SpecProvider` | `tool_spec` parameters | parity | P1 |
| `event.Event` | `event` | parity | P1 |
| `event.Sink` | `sink_emit` | partial | P1 |
| `policy.Decision` | `path_check` | partial | P1 |
| `policy.PathChecker` | `path_checker` | parity | P1 |
| `memory.Store` | `memory_store` | parity | P1 |
| `memory.Record` | `memory_record` | parity | P1 |
| `checkpoint.Allowlist` | `checkpoint_allowlist` | parity | P1 |
| `agent/context.ContextBudget` | `context_budget` | parity | P1 |
| `agent/context.EstimateTokens` | `estimate_tokens` | parity | P1 |
| `agent.Agent` | `agent_run` | parity | P1 |
| `agent.Options` | `agent_run` | partial | P1 |
| `agent.New` | `agent_run` | parity | P1 |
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
| `agent/middleware.StructuredOutput` | `structured_output` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `tool_selection` | parity | P1 |
| `agent/hitl.Interrupt` | `interrupt` | parity | P2 |
| `agent/hitl.InterruptAction` | `interrupt_approve`, `interrupt_edit`, `interrupt_reject`, `interrupt_respond` | parity | P2 |
| `agent/hitl.InterruptDecision` | `interrupt_decision` | parity | P2 |
| `agent/hitl.InterruptHandler` | `on_interrupt_decision` | parity | P2 |
| `agent.Options.OnInterrupt` | `on_interrupt` | parity | P2 |
| `agent.Options.Scope` | `candidate_options(scope = )` / `praxo_candidate_options$scope` (opt-in candidate only) | partial | P2 |
| `agent.Options.AllowNoPolicy` | `candidate_options(allow_no_policy = )` / `praxo_candidate_options$allow_no_policy` (opt-in candidate only) | partial | P2 |
| `agent.ToolScopeAllRegistered` | `candidate_all_registered_tools` (assembly-time name snapshot) | partial | P2 |

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. R candidate API version
0.15.0 is opt-in through `language/r/R/candidate.R`, with coherent metadata in
`candidate_version` and `candidate_target_spec_version`. The additive
`language/r/api/candidate-0.15.0.txt` snapshot is separate from the released
`language/r/api/0.14.0.txt` snapshot. It is not a release or full acceptance.
Migration and remaining gaps: `language/r/CANDIDATE.md` and
`language/r/CHANGELOG.md`.

Candidate public symbol inventory beyond the rows above:

- `candidate_options` wraps the legacy option surface in a reference object,
  with omitted scope represented by `NULL`, explicit empty scope by
  `character()`, and independent `allow_no_policy` and `allow_all_tools` boolean
  opt-outs.
- `candidate_run` and `candidate_runner` revalidate and copy the effective
  configuration at every entry, including direct construction. They snapshot
  model, Policy and callback references, configuration containers, scoped tool
  bindings, and advertised specs. Referenced service internals remain
  caller-owned.
- `candidate_all_registered_tools` snapshots registry names at assembly time;
  `candidate_options(allow_all_tools = TRUE)` snapshots them when the options
  object is assembled.
- `candidate_classify` and `candidate_projection` expose the finite boundary
  catalog and an allowlisted `code`/`category`/`operation` projection used for
  `run.failed` events. Candidate errors retain a native `cause` locally.
  Unsupported streaming is distinct from provider stream and stream delivery
  failure.
- `candidate_version` and `candidate_target_spec_version` distinguish candidate
  API metadata and target contract from the unchanged released `SPEC_VERSION`.

Deterministic candidate protocol: `language/r/tests/helpers/candidate_tests.R`,
included by `language/r/tests/run_tests.R`, covers GOV-01 missing Policy before
access; GOV-02 omitted versus explicit empty scope; GOV-03 assembly-time name
snapshot; GOV-04 per-entry validation and configuration copying; GOV-05
independent opt-outs, configured denial, approvals and cancellation. ERR-01/02
coverage exercises stable boundary classification independent of message text,
native causes, trusted identity preservation, spoof rejection, and the
allowlisted failure-event projection. This is implementation evidence only, not
requirement acceptance or final-artifact consumer evidence.

EXEC-01 through EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy,
execution deadline integration, remote-code handling, secondary-error storage,
and final-artifact consumers remain incomplete or unverified. No 0.3.0 vector
groups or release bindings were added or changed.
