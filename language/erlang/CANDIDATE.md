# Erlang Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Erlang acceptance of spec 0.3.0. The Hex
package version remains 0.12.0 and the shipped conformance binding remains 0.2.0.
Do not publish this working tree as the existing release.

## Opt In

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

`praxo_candidate:all_registered_tools/1` snapshots registry names at assembly
time. Later registrations do not expand the run's authority, even if the snapshot
was empty. Build another option map to refresh the snapshot. A scope and the
all-tools opt-out cannot be combined. Scope names must be nonempty binaries; an
unregistered but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND`
when used. This is a name snapshot, not a permanent binding to tool identities.

## Compatibility And Freeze

`praxo_agent:new_agent_options/1` and `praxo_agent:run_agent/3` remain the
shipped compatibility path: missing Policy and an empty `allowed_tools` list are
permissive; legacy limits, approvals and error identities are unchanged.
Adopting `praxo_candidate` is explicit and can introduce earlier rejections.
Candidate scopes are separate from the legacy `allowed_tools` list; a nonempty
legacy list only further restricts the candidate scope.

At candidate run entry, the effective option map, resolved scope, scoped tool
bindings, advertised specs, `ContextBudget`, response-format data and
`StructuredOutput` configuration are copied into a new map. Middleware lists,
limits, approval callbacks, model, Policy, sink and other dependency references
are selected before callbacks. Because Erlang values are immutable, later
validation uses a new option value; mutating the source during a run cannot swap
these references, widen scope, replace registry entries, or change the copied
budgets. Later runs take a new configuration copy and repeat validation.

Configuration containers are copied; caller-owned service terms (models,
policies, tools, middleware, selectors, redactors, closures and sinks) are not
made thread-safe. Their internal mutable state remains their own responsibility.
This limitation prevents claiming complete GOV-04 acceptance or a general
immutable runtime.

## Candidate Errors

Candidate failures are maps with `code`, `category`, `operation` and a local
`cause`. They are returned as `{error, Failure, Options}` by
`praxo_candidate:run/3` and are not the legacy binary error codes. Candidate
consumers should handle both shapes. The existing `praxo_agent` error codes and
wire behavior are unchanged.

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
primary failure. These are limited safeguards, not a complete execution
outcome/effect-certainty protocol. Tool-call events can still contain arguments
under the existing event contract. Native causes for parallel tool invocations
run in worker processes and are not read back into the caller's failure map.

## Verification And Gaps

```powershell
python language/erlang/run-tests.py
python language/erlang/api-snapshot.py --check
python language/erlang/api-snapshot.py --candidate --check
```

The existing conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions run through `tests/praxo_candidate_tests.erl` inside the
native suite; no new fixture groups or published release declarations are
implied. The additive candidate snapshot `api/candidate-0.13.0.txt` leaves
released snapshots intact and is regenerated with:

```powershell
python language/erlang/api-snapshot.py --candidate
```

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution/delivery/effect outcomes. No retries or zero-effects guarantee
can be inferred from any code. Default error projection alone does not establish
metrics/exporter conformance or full ERR/OBS acceptance.
