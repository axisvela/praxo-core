# Julia Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Julia acceptance of spec 0.3.0. The package
version remains 0.12.0 and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release.

## Opt In

```julia
using PraxoCore

const Candidate = PraxoCore.Candidate

options = Candidate.Options(StaticModel("No tools are available."))
options.allow_no_policy = true
options.scope = String[]

result = Candidate.run(Candidate.Runner(options), Session("example"), "Hello")
println(result.output)
```

For normal governed execution, provide `options.base.policy` and an explicit
`options.scope = ["read_document"]`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks happen on every `run` entry, before middleware, Policy, events,
model calls or tools. Construction alone is not validation.

`scope = String[]` is valid and advertises and permits no tools, including when
`require_tool_scope` is set. `allow_no_policy` and `allow_all_tools` are
independent explicit opt-outs. Neither disables an existing Policy, approval,
selector, cancellation or resource limit. `require_policy` still prevents a
missing Policy even with the Policy opt-out, and `require_tool_scope` still
prevents an omitted scope even with the all-tools opt-out.

`Candidate.all_registered_tools!(options)` snapshots registry names at assembly
time. Later registrations do not expand this candidate's authority, even if the
snapshot was empty. Build another `Options` to refresh the snapshot. A scope and
the all-tools opt-out cannot be combined. Scope names must be nonempty strings;
an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. This is a name snapshot, not a permanent binding to
tool object identities.

## Compatibility And Freeze

`Agent(AgentOptions(model))` and `PraxoCore.run_agent` remain the shipped
compatibility path: missing Policy and an empty `allowed_tools` list are
permissive; legacy core limits, approvals and error identities remain unchanged.
Adopting `PraxoCore.Candidate` is explicit and can introduce earlier rejections.
Candidate controls do not infer scope from legacy `allowed_tools`; a nonempty
legacy list only further restricts candidate scope.

At candidate run entry, the effective option record, scoped registry membership,
advertised specs, `ContextBudget`, response-format data and
`StructuredOutput` configuration are copied. Middleware lists, limits, approval
callbacks, model, Policy, sink and other dependency references are selected
before callbacks. Mutating the source options during a run cannot swap these
references, widen scope, replace registry entries, or change the copied
budgets/request configuration. Later runs take a new configuration copy and
repeat validation.

Configuration containers are copied; caller-owned service objects (models,
tools, policies, middleware, selectors, redactors, closures and sinks) are not
deep-cloned or made thread-safe. Their internal mutable state remains their own
responsibility. This prevents claiming complete GOV-04 acceptance or a general
immutable runtime.

## Candidate Errors

`PraxoCore.Candidate.ExecutionFailure` is a candidate-only exception with a
native `cause` field retained locally. It is not a subclass of `PraxoError`;
candidate consumers should handle both or catch generally. The existing
`PraxoError` API and wire serialization are unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation, provider streaming, tool resolution, tool invocation,
tool-result serialization, middleware and hook callbacks, event-sink emission
and stream-consumer delivery. Model operation unsupported is distinct from
stream delivery failure. Native timeouts and arbitrary exception properties do
not establish deadline or cancellation identity; `CandSpoofError`-style values
are not trusted.

`classify` preserves trusted framework classifications through wrapping and its
boundary vocabulary is finite. `projection` exposes only `code`, `category` and
`operation`. Candidate `run.failed` events use that projection, never raw
messages or causes. Failure-reporting sink errors do not replace an existing
primary failure. Failure delivering `run.completed` does not emit an opposite
`run.failed` event. These are limited safeguards, not a full execution
outcome/effect-certainty protocol. Tool-call events can still contain arguments
under the existing event contract.

## Verification And Gaps

```powershell
julia --project=language/julia language/julia/test/runtests.jl
julia --project=language/julia language/julia/conformance/run.jl
julia --project=language/julia language/julia/api-snapshot.jl --check
julia --project=language/julia language/julia/api-snapshot.jl --candidate --check
```

The existing conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions run separately through `test/candidate.jl` and
`test/candidate_errors.jl`; no new fixture groups or published release
declarations are implied. The additive candidate
snapshot `api/candidate-0.13.0.txt` leaves released snapshots intact and is
regenerated with:

```powershell
julia --project=language/julia language/julia/api-snapshot.jl --candidate
```

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes cancellation and
deadline integration, final authorized history reconciliation, stream
model-middleware ordering, full batch result observation, atomic
cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution/delivery/effect outcomes. No retries or zero-effects
guarantee can be inferred from any code.
