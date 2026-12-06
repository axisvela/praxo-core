# D Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not D acceptance of spec 0.3.0. `VERSION` remains
`0.10.0`, `contract.d` keeps `praxoSpecVersion = "0.2.0"`, and the shipped
conformance binding still targets 0.2.0. `CANDIDATE_VERSION` (`0.11.0`) and the
`api/0.11.0.txt` snapshot identify only the candidate surface. Do not publish
this working tree as the existing release.

## Opt In

```d
import praxo.agent : StaticModel;
import praxo.candidate : Options, Runner;
import praxo.models : Session;

auto options = new Options(new StaticModel("No tools are available."));
options.allowNoPolicy = true;
options.toolScopeProvided = true;
options.toolScope = [];
auto result = (new Runner(options)).run(Session("example"), "Hello");
```

The existing `praxo.agent.Agent`, `praxo.agent.AgentOptions`, and
`praxo.agent.runAgent` path is unchanged and remains the shipped compatibility
path. It keeps permissive defaults, including an empty `allowedTools` list
meaning all tools. Do not pass legacy options to the candidate runner; the
candidate has its own `Options` type and validates it at run entry.

For normal governed execution, provide `options.policy` and an explicit
`toolScope`. A missing Policy rejects with `AGENT_POLICY_REQUIRED`; an omitted
scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every
`Runner.run` entry, before middleware, Policy callbacks, event sinks, model
calls, or tools. Constructing an `Options` or `Runner` is not validation.

## Governance Changes

- `toolScopeProvided = false` means omitted. `toolScopeProvided = true` with
  `toolScope = []` explicitly authorizes and advertises zero tools. A nonempty
  list authorizes only its names; a requested tool outside it fails with
  `AGENT_TOOL_NOT_ALLOWED`, including when the scope is empty.
- `allowNoPolicy = true` explicitly permits a missing Policy. Separately,
  `allowAllTools = true` with an omitted scope opts out of explicit scope. The
  two opt-outs are independent: neither implies the other, and neither disables
  a configured Policy, approval, selector, cancellation, or resource limit.
  `requirePolicy` and `requireToolScope` still enforce their own controls.
- `allRegisteredTools()` snapshots the current registry names immediately at
  assembly. Register intended tools first; later registration adds no permission,
  even when the snapshot was empty. The all-tools opt-out snapshots registry
  names at run entry. Explicit scope combined with the all-tools opt-out is
  rejected as ambiguous, and scope names must be nonempty strings.
- Every run revalidates and copies the effective configuration: scope names,
  tool bindings, interrupt lists, middleware lists, context budget, limits, and
  request-facing values are captured at entry; model, Policy, sink, callbacks,
  and tool objects remain bound references. Callback mutation of the source
  options during a run cannot widen scope or swap those references. Later runs
  take a new copy and repeat validation.
- Referenced models, tools, Policies, closures, middleware internals, and sinks
  stay application-owned. Their internal mutable state is not deep-cloned or
  made thread-safe; concurrency during entry/assembly requires caller
  synchronization. This limitation prevents claiming complete GOV-04 acceptance.

## Candidate Errors

`CandidateError` extends `praxo.errors.PraxoError` and exposes `category`,
`operation`, and `projection()`. The original native `Throwable` is retained
locally through `nativeCause`. Candidate consumers can catch both
`CandidateError` and legacy `PraxoError`. The existing error API and wire
serialization are unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool resolution/invocation/result,
middleware, approval, event-sink emission, and stream-consumer delivery. Trusted
framework failures preserve their original code and owning operation through
wrapping. The boundary vocabulary is finite; arbitrary exception `code`
properties are not trusted, and provider timeouts do not establish an execution
deadline or cancellation identity. Unsupported streaming raises
`MODEL_OPERATION_UNSUPPORTED` under `model.stream`, distinct from
`STREAM_DELIVERY_FAILED` for a failing delta/result consumer.

`projection()` and `CandidateError.classify` expose only `code`, `category`, and
`operation`. Candidate `run.failed` events use that projection instead of raw
messages or causes. Multi-operation legacy codes require explicit owning-boundary
context rather than message parsing; unsupported or unknown classifications
project as `EXECUTION_INTERNAL`. A failure-reporting sink does not replace an
existing primary failure, and a failed `run.completed` delivery does not emit an
opposite `run.failed` event. These are limited safeguards, not an execution
outcome/effect-certainty protocol.

## Verification And Gaps

```powershell
cd language/d
& D:/dev/DMD/D/dmd2/windows/bin64/dmd.exe -i -Isource -O -release source/tests.d -of=build/tests
./build/tests
& D:/dev/DMD/D/dmd2/windows/bin64/dmd.exe -i -Isource -O -release source/conformance.d -of=build/conformance
./build/conformance
python api-snapshot.py --check
python api-snapshot.py --candidate --check
```

Generate only the candidate snapshot with `python api-snapshot.py --candidate`;
do not overwrite released snapshots. The existing conformance command still runs
the released 0.2.0 fixture groups. Candidate regressions run inside the native
suite and add no conformance fixture groups.

GOV-01 through GOV-05 have deterministic candidate regression coverage, not an
acceptance claim. Final-artifact consumers and coordinated 0.3.0 conformance
evidence remain outstanding. EXEC-01 through EXEC-06 are not accepted: the
candidate loop still needs final-call/history reconciliation, declared model
middleware streaming ordering, full batch result observation, atomic
cancellation-versus-commit ordering, secondary-error storage, and
noncontradictory terminal delivery semantics. Deadline handling, remote
framework-code decoding, complete adapter/exporter integration, metrics, and
independent execution/delivery/effect outcomes remain unimplemented or
unverified. No code here authorizes retries or proves zero side effects.
