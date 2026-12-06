# Erlang Parity

- Tier: core
- SPEC_VERSION: 0.2.0

Released source tag `erlang/v0.12.0` ships a native core loop on Erlang/OTP 29
with HITL interrupt decisions, middleware/lifecycle authorization, cancellation,
stream callbacks, a native SSE parser, bounded parallel tools, and run-scoped
call limits. The Core
passes all eleven vector groups, native tests, and the public API snapshot. The
agent integrates opt-in PII redaction, structured output, call limits, and tool
selection; fallback models are supported. `partial` marks a surface that covers
the vector behavior and common path but not every optional Go hook or provider
adapter. Built-in provider configuration and plugin hosts are not provided. A
synchronous function can serve as a consumer-supplied model and participate in
fallback.

| Go symbol | Erlang symbol | Status | Phase |
| --- | --- | --- | --- |
| `model.Message` | `praxo_models.message/2` | parity | P1 |
| `model.Request` | `praxo_models.request/2` | parity | P1 |
| `model.Response` | `praxo_models.response/2` | parity | P1 |
| `model.Usage` | `praxo_models.usage/2` | parity | P1 |
| `tool.Tool` | `praxo_agent.new_tool/3` | parity | P1 |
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
| `agent.Options` | `praxo_agent.new_agent_options/1` | parity | P1 |
| `agent.New` | `praxo_agent.new_agent_options/1` | parity | P1 |
| `agent/stream.StreamPart` | `praxo_models.stream_part/5` | parity | P2 |
| `toolcall.ParseToolCall` | `praxo_toolcall.parse_tool_call/1` | parity | P1 |
| `toolcall.StripToolCallMarkup` | `praxo_toolcall.strip_tool_call_markup/1` | parity | P1 |
| `toolcall.ParseInputJSON` | `praxo_toolcall.parse_input_json/1` | parity | P1 |
| `tool/jsonschema.Schema` | `praxo_jsonschema.validate/2` | partial | P1 |
| `plugin.ParseManifest` | `praxo_plugin.parse_manifest/1` | parity | P1 |
| `agent/middleware.CallLimitMiddleware` | `praxo_middleware.call_limit/2` | parity | P1 |
| `agent/middleware.FallbackModel` | `praxo_agent.fallback_model/2` | parity | P1 |
| `agent/middleware.PIIMiddleware` | `praxo_middleware.pii_redact/1` | parity | P1 |
| `agent/middleware.StructuredOutput` | `praxo_middleware.structured_output/3` | parity | P1 |
| `agent/middleware.ToolSelectionMiddleware` | `praxo_middleware.tool_selection/1` | parity | P1 |
| `agent/hitl.Interrupt` | `praxo_agent.run_agent/3` | parity | P2 |
| `agent/hitl.InterruptDecision` | `praxo_agent.run_agent/3` | parity | P2 |
| `agent/hitl.InterruptHandler` | `praxo_agent.run_agent/3` | parity | P2 |
| `agent.Options.OnInterrupt` | `praxo_agent.new_agent_options/1` | parity | P2 |
| `agent.Options.Scope` | `praxo_candidate.set_scope/2` | partial | P2 |
| `agent.Options.AllowNoPolicy` | `praxo_candidate.allow_no_policy/2` | partial | P2 |
| `agent.Options.AllowedTools` | `praxo_candidate.allow_all_tools/2` | partial | P2 |
| `agent.ToolScopeAllRegistered` | `praxo_candidate.all_registered_tools/1` | partial | P2 |
| `agent.NewGoverned` | `praxo_candidate.new_options/1` | partial | P2 |
| `agent.Agent.Run` | `praxo_candidate.run/3` | partial | P2 |
| `agent.Options.Policy` | `praxo_candidate_errors.classify/2` | partial | P2 |
| `agent.Options.RequirePolicy` | `praxo_candidate_errors.projection/1` | partial | P2 |

Cancellation uses the `cancellation` agent option and `praxo_agent.run_agent/3`;
stream callbacks use `on_stream` with `praxo_models.stream_part/5`. Parallel
tools use spawned processes inside `praxo_agent`; tool functions remain
responsible for their own process safety. `praxo_sse.parse/1` rejects truncated
and malformed half-packet streams with `MODEL_STREAM`.

## Execution 0.3.0 Candidate

The released contract binding above remains 0.2.0. Erlang candidate API version
0.13.0 is opt-in through `praxo_candidate`, with coherent metadata in
`language/erlang/CANDIDATE_VERSION`, `praxo_candidate.version/0`, and
`praxo_candidate.target_spec_version/0`. The additive
`language/erlang/api/candidate-0.13.0.txt` snapshot is separate from the
released API snapshots. It is not a release or full acceptance. Migration and
remaining gaps: `language/erlang/CANDIDATE.md` and
`language/erlang/CHANGELOG.md`.

Candidate public symbol inventory beyond the rows above:

- `praxo_candidate.new_options/1` wraps the legacy option map. Omitted scope is
  `undefined`, explicit empty scope is `[]`, and `praxo_candidate.allow_no_policy/2`
  and `praxo_candidate.allow_all_tools/2` are independent boolean opt-outs.
- `praxo_candidate.run/3` revalidates and copies the effective configuration at
  every entry, including direct construction. It snapshots model, Policy and
  callback references, the resolved scope, scoped tool bindings, and advertised
  specs. Referenced service internals remain caller-owned.
- `praxo_candidate.all_registered_tools/1` snapshots registry names at assembly
  time. A scope and the all-tools opt-out cannot be combined; scope names must be
  nonempty binaries.
- `praxo_candidate_errors.classify/2` and `praxo_candidate_errors.projection/1`
  expose the finite boundary catalog and an allowlisted
  `code`/`category`/`operation` projection used for `run.failed` events.
  Candidate error maps retain a native `cause` locally. Unsupported streaming is
  distinct from provider stream and stream delivery failure.

Deterministic candidate protocol: `language/erlang/tests/praxo_candidate_tests.erl`,
run by `language/erlang/run-tests.py`, covers GOV-01 missing Policy before
access; GOV-02 omitted versus explicit empty scope; GOV-03 assembly-time name
snapshot; GOV-04 per-entry validation and effective configuration selection;
GOV-05 independent opt-outs with Policy, approval, cancellation and
`AGENT_TOOL_NOT_ALLOWED`. ERR-01/02 coverage exercises stable boundary
classification independent of message text, trusted identity preservation,
spoof rejection, native causes, and the allowlisted failure-event projection.
This is implementation evidence only, not requirement acceptance or
final-artifact consumer evidence.

EXEC-01 through EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy,
parallel tool-failure cause retention, execution deadline integration,
remote-code handling, secondary-error storage, and final-artifact consumers
remain incomplete or unverified. No 0.3.0 vector groups or release bindings were
added or changed.
