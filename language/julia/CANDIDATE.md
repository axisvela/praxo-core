# Julia Execution Release 0.3.0

Julia package `0.13.0` releases execution contract `SPEC_VERSION` 0.3.0 for
praxo-core (praxocore). `PraxoCore.Candidate` is the stable governed entry point;
the shipped `Agent`/`AgentOptions` path remains the legacy permissive
compatibility path. This is per-SDK Julia acceptance, not a claim about other
languages or the shared release bindings.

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
time. `Candidate.Runner(options)` also snapshots registered tool instances and
advertised specs for the authorized scope at assembly. Later same-name registry
replacement does not change the advertised specs or the executed tool instance,
and later registrations do not expand this candidate's authority, even if the
snapshot was empty. Build another `Options`/`Runner` to refresh the snapshot. A
scope and the all-tools opt-out cannot be combined. Scope names must be nonempty
strings; an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. Registry specs are sorted deterministically by name.

## Compatibility And Freeze

`Agent(AgentOptions(model))` and `PraxoCore.run_agent` remain the shipped
compatibility path: missing Policy and an empty `allowed_tools` list are
permissive; legacy core limits, approvals and error identities remain unchanged.
Adopting `PraxoCore.Candidate` is explicit and can introduce earlier rejections.
Candidate controls do not infer scope from legacy `allowed_tools`; a nonempty
legacy list only further restricts candidate scope.

At candidate runner assembly, registered tool instances and their advertised
specs are snapshotted. At candidate run entry, the effective option record,
scoped registry membership, advertised specs, `ContextBudget`, response-format
data and `StructuredOutput` configuration are copied. Middleware lists, limits,
approval callbacks, model, Policy, sink and other dependency references are
selected before callbacks. Mutating the source options or registry during or
between runs cannot swap these references, widen scope, replace bound registry
entries, or change the copied budgets/request configuration. Later runs take a
new configuration copy and repeat validation.

Configuration containers are copied; caller-owned service objects (models,
tools, policies, middleware, selectors, redactors, closures and sinks) are not
deep-cloned or made thread-safe. Their internal mutable state remains their own
responsibility. This prevents claiming a general immutable runtime or complete
GOV-04 acceptance.

## Execution Behavior

- EXEC-01 final authorized tool calls are recorded in conversation history and
  result messages pair by the effective id. HITL edit and middleware replacement
  rewrite history without mutating the original model proposal.
- EXEC-02 streaming and non-streaming calls share the declared model middleware
  ordering.
- EXEC-03 every started tool in a batch runs and every outcome reaches
  `on_tool_result`, even after an earlier failure; the first error stays primary.
- EXEC-04 `Cancellation` (`request!`) is checked before each step and before the
  terminal commit. Accepted pre-commit cancellation yields one `run.failed`
  terminal event and never a lost completion.
- EXEC-05 the first primary error survives cleanup and reporting callback
  failures.
- EXEC-06 a failed `run.completed` delivery is `SINK_DELIVERY_FAILED` and does
  not emit an opposite `run.failed`.
- ERR-03 `effects`, `outcome`, `with_effect`, `effect_certainty` and
  `retry_authorized` keep execution state, reason code and effect certainty
  independent. `committed`, `no-effect` and `unknown` are never inferred from a
  code; retry requires explicit safety.
- OBS-01 `metric_labels` accepts only `code`, `category` and `operation` and
  rejects correlation ids, messages, tool names, URLs, arguments and causes.

## Errors

`PraxoCore.Candidate.ExecutionFailure` is a released exception with a native
`cause` field retained locally plus independent `effect_certainty` and
`retry_authorized` fields. It is not a subclass of `PraxoError`; candidate
consumers should handle both or catch generally. The existing `PraxoError` API
and wire serialization are unchanged.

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
`run.failed` event. Tool-call events can still contain arguments under the
existing event contract.

## Verification

```powershell
julia --project=language/julia language/julia/test/runtests.jl
julia --project=language/julia language/julia/conformance/run.jl
julia --project=language/julia language/julia/api-snapshot.jl --check
julia --project=language/julia language/julia/api-snapshot.jl --candidate --check
julia --project=language/julia language/julia/examples/consumer/package_consumer.jl
```

The conformance command runs the eleven active 0.3.0 fixture groups. Named
execution regressions for EXEC-01 through EXEC-06, ERR-03 and OBS-01 run through
`test/execution.jl`, included by `test/runtests.jl`. The released snapshot
`api/0.13.0.txt` includes the stable `Candidate.*` symbols; the separate
`api/candidate-0.13.0.txt` inventory remains regenerable with
`--candidate`.

## Remaining Gaps

- The shared `spec/implementation-bindings.json` and `spec/languages.md` release
  binding still maps Julia to `julia/v0.12.0` under 0.2.0. Updating those shared
  files is a release-operator step outside this per-SDK change (BLOCKED here).
- The candidate observes batch outcomes sequentially; it does not own a parallel
  tool scheduler.
- Service objects remain caller-owned mutable dependencies.
- No exporter-specific metrics pipeline, durable effect ledger, exactly-once
  execution, execution-deadline integration, remote-code handling or full Go
  hook/adapter parity is claimed.
- The General Registry entry remains pending.
