# Erlang Execution Contract 0.3.0

This document describes the historical `0.3.0` compatibility surface and
experimental loader. Staged source `erlang/v0.24.0` declares `SPEC_VERSION`
`0.4.0` through the public native `praxo_contract04_*` entries documented in
README.md. `praxo_candidate:target_spec_version/0` remains `0.3.0`, while
`praxo_models:spec_version/0` and `praxo_candidate:released_spec_version/0`
report `0.4.0`.

Erlang 0.13.0 historically released execution contract `SPEC_VERSION` 0.3.0. The governed
`praxo_candidate` modules are part of the API snapshot; the historical
`praxo_candidate:target_spec_version/0` stays `0.3.0` while
`praxo_candidate:released_spec_version/0` now reports `0.4.0`. The shipped
`praxo_agent` entry remains the permissive compatibility path. This document
describes the historical `0.3.0` scope and the boundaries that remain.

## Governed Entry

```erlang
Model = praxo_agent:static_model(<<"No tools are available.">>),
Options0 = praxo_candidate:new_options(Model),
Options1 = praxo_candidate:allow_no_policy(Options0, true),
Options = praxo_candidate:set_scope(Options1, []),
{ok, Result, _} = praxo_candidate:run(
    Options,
    praxo_models:session(<<"example">>),
    <<"Hello">>
),
io:format("~s~n", [maps:get(output, Result)]).
```

For normal governed execution, provide a Policy in the option map and an explicit
scope:

```erlang
Options = praxo_candidate:set_scope(
    (praxo_candidate:new_options(Model))#{policy => Policy, tools => Tools},
    [<<"read_document">>]
).
```

A missing Policy rejects with `AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `praxo_candidate:run/3`
entry, before middleware, Policy, event sinks, model calls or tools. Construction
alone is not validation, so a directly built option map is still validated.

An explicit empty scope (`[]`) is valid and advertises and permits no tools,
including when `require_tool_scope` is set. `allow_no_policy` and
`allow_all_tools` are independent explicit opt-outs. Neither disables an existing
Policy, approval, selector, cancellation or resource limit. `require_policy`
still prevents a missing Policy even with the Policy opt-out, and
`require_tool_scope` still prevents an omitted scope even with the all-tools
opt-out.

`praxo_candidate:all_registered_tools/1` snapshots registry names and binds the
corresponding tool instances at assembly time. `set_scope/2` and
`allow_all_tools/2` also bind the present tool instances for their assembly
scope. Later same-name replacement does not change advertised specs or the
executed tool instance, and later registrations do not expand the run's
authority, even if the snapshot was empty. Build another option map to refresh
the snapshot. A scope and the all-tools opt-out cannot be combined. Scope names
must be nonempty binaries; an unregistered but explicitly scoped name still
fails lookup with `TOOL_NOT_FOUND` when used.

## Execution Behavior

The governed path implements the active execution requirements:

- EXEC-01: the recorded assistant tool calls and tool-result ids are rewritten
  to the final authorized name, id and arguments after middleware replacement,
  HITL edit and HITL respond. The original model proposal is not mutated.
- EXEC-02: `model_middleware/2` declares ordered model middleware factories.
  Streaming and non-streaming calls compose the same ordering around one base
  model call.
- EXEC-03: `on_tool_result/2` observes every started tool outcome, including an
  outcome after an earlier failure in the same batch. The first error remains
  primary.
- EXEC-04: an accepted pre-commit cancellation prevents completion and leaves
  exactly one terminal event. A committed completion is not overwritten.
- EXEC-05: the first primary tool error survives secondary cleanup and reporting
  failures.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED`
  without rollback or an opposite `run.failed`.
- ERR-03: `effects/1`, `outcome/1`, `effect_certainties/0` and
  `execution_states/0` keep execution state, reason code and effect certainty
  independent. Certainty defaults to `unknown`, is never inferred from a code,
  and a code never authorizes retry.
- OBS-01: `metric_labels/1` accepts only `code`, `category` and `operation`.
  Run/session identifiers, messages, tool names, URLs, arguments and causes are
  rejected, so unique run identifiers do not create metric series.

A model middleware factory receives the next handler and returns a
`fun(Kind, Request) -> Result` handler where `Kind` is `generate` or `stream`:

```erlang
Factory = fun(Next) ->
    fun(Kind, Request) ->
        Next(Kind, Request)
    end
end,
Options = praxo_candidate:model_middleware(Options, [Factory]).
```

The tool-result observer receives the final call, the raw value (or `undefined`)
and an error failure map (or `undefined`):

```erlang
Options = praxo_candidate:on_tool_result(Options, fun(Call, Value, Error) ->
    io:format("~s ~p ~p~n", [maps:get(name, Call), Value, Error])
end).
```

## Compatibility And Freeze

`praxo_agent:new_agent_options/1` and `praxo_agent:run_agent/3` remain the
shipped compatibility path: missing Policy and an empty `allowed_tools` list are
permissive; legacy limits, approvals and error identities are unchanged.
Adopting `praxo_candidate` is explicit and can introduce earlier rejections.
Candidate scopes are separate from the legacy `allowed_tools` list; a nonempty
legacy list only further restricts the candidate scope.

At candidate run entry, the effective option map, resolved scope, scoped tool
bindings, advertised specs, `ContextBudget`, model middleware wrappers,
tool-result observer, response-format data and `StructuredOutput` configuration
are copied into a new map. Middleware lists, limits, approval callbacks, model,
Policy, sink and other dependency references are selected before callbacks.
Because Erlang values are immutable, later validation uses a new option value;
mutating the source during a run cannot swap these references, widen scope,
replace registry entries, or change the copied budgets. Later runs take a new
configuration copy and repeat validation.

Configuration containers are copied; caller-owned service terms (models,
policies, tools, middleware, selectors, redactors, closures and sinks) are not
made thread-safe. Their internal mutable state remains their own responsibility.
This limitation prevents claiming complete GOV-04 acceptance or a general
immutable runtime.

## Candidate Errors

Candidate failures are maps with `code`, `category`, `operation`, a local
`cause`, `effect_certainty` and `retry_authorized`. They are returned as
`{error, Failure, Options}` by `praxo_candidate:run/3` and are not the legacy
binary error codes. Candidate consumers should handle both shapes. The existing
`praxo_agent` error codes and wire behavior are unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation, provider streaming, tool invocation, tool-result serialization,
middleware and hook callbacks, event-sink emission and stream-consumer delivery.
Model operation unsupported is distinct from stream delivery failure. Native
timeouts and arbitrary exception terms do not establish deadline or cancellation
identity; only a trusted `{praxo_error, Code}` classification preserves catalog
identity. A spoofed `#{code => ...}` term is not trusted.

`praxo_candidate_errors:classify/2` preserves trusted framework classifications
through wrapping and its boundary vocabulary is finite.
`praxo_candidate_errors:projection/1` exposes only `code`, `category` and
`operation`. Candidate `run.failed` events use that projection, never raw
messages or causes. Failure-reporting sink errors do not replace an existing
primary failure. `praxo_candidate_errors:effects/1` and
`praxo_candidate_errors:outcome/1` expose effect certainty and retry
authorization without deriving either from a code. `metric_labels/1` validates
against the finite catalog. Tool-call events can still contain arguments under
the existing event contract.

## Verification

```powershell
python language/erlang/run-tests.py
python language/erlang/api-snapshot.py --check
python language/erlang/api-snapshot.py --candidate --check
python language/erlang/packaged-consumer.py
```

The conformance command still runs exactly eleven 0.3.0 fixture groups. The
default `api/0.13.0.txt` snapshot includes the formerly candidate-only symbols;
`api/candidate-0.13.0.txt` remains the candidate-surface view at the same
version. Regenerate both with:

```powershell
python language/erlang/api-snapshot.py
python language/erlang/api-snapshot.py --candidate
```

Named native execution tests live in
`tests/praxo_execution_tests.erl`: `exec01_effective_history`,
`exec01_hitl_history`, `exec01_batch_history`,
`exec02_model_middleware_order`, `exec03_batch_outcome_observation`,
`exec04_cancellation_commit_ordering`, `exec05_primary_error_precedence`,
`exec06_completion_delivery_failure`, `err03_effect_certainty` and
`obs01_metric_labels`.

The packaged consumer builds the OTP application with `rebar3 compile`, stages
the compiled `praxo_core` application outside the checkout, and runs governed
allow and Policy-deny scenarios without a source load fallback.

## Remaining Boundaries

Exporter-specific metrics emission, durable effects or an effect ledger,
execution-deadline integration, remote framework code handling, secondary-error
storage, complete Go hook parity, live provider verification, and external
registry publication remain outside the released claim. No code authorizes
retry or proves zero effects.
