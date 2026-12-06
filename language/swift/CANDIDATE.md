# Swift Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Swift acceptance of spec 0.3.0. The package
version remains 0.12.0 and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release.

## Opt In

```swift
import PraxoCore

let options = CandidateOptions(StaticModel("No tools are available."))
options.allowNoPolicy = true
options.allowedTools = []
let result = try CandidateRunner(options)
    .run(Session(id: "example"), "Hello")
print(result.output)
```

For normal governed execution, set `options.policy` or `options.policyHandler`
and provide an explicit `allowedTools` list. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; an omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `CandidateRunner.run`
entry, before events, middleware, Policy, model calls or tools. Constructing the
runner alone is not validation.

`allowedTools = []` is valid and advertises and permits no tools, including when
`requireToolScope` is set. Omitted scope is `nil`. `allowNoPolicy` and
`allowAllTools` are independent explicit opt-outs. Neither disables an existing
Policy, approval, selector or resource limit. `requirePolicy` still prevents a
missing Policy even with the Policy opt-out.

`CandidateOptions.allRegisteredTools()` snapshots registry names when called.
A runner assembled with `allowAllTools` and no explicit scope also snapshots
registry names at construction. Later registrations do not expand that runner's
authority, even if the snapshot was empty. Build another runner to refresh the
snapshot. A scope and the all-tools opt-out cannot be combined. Scope names must
be nonempty strings; an unregistered but explicitly scoped name fails lookup
with `TOOL_NOT_FOUND` when used. This is a name snapshot, not a permanent binding
to tool object identities.

## Compatibility And Freeze

`Agent(AgentOptions)` remains the shipped compatibility path: missing Policy and
an empty `allowedTools` list stay permissive, and the existing required-control
constructor checks remain unchanged. Adopting `CandidateOptions` and
`CandidateRunner` is explicit and can introduce earlier rejections. Candidate
controls do not infer scope from legacy `allowedTools`.

At candidate run entry the effective model, Policy/handler, callbacks, event
sink/emitter, middleware list, limits, context budget, system prompt, scope,
registry entries and advertised specs are copied into a value-type configuration
record. Mutating the source options during a run cannot swap those references,
widen scope, replace registry entries or change the copied values. Later runs
take a new configuration copy and repeat validation.

Models, tools, policies, middleware, closures and sinks remain caller-owned
service objects. Their internal mutable state is not deep-cloned or made
thread-safe; these dependencies must enforce their own invariants. This
limitation prevents claiming complete GOV-04 acceptance or a general immutable
runtime.

## Candidate Errors

`ExecutionFailure` is a candidate-only error with local native causes available
through `cause`. It is not a subclass of the shipped `PraxoError`.
`ExecutionErrorClassifier` provides a finite boundary table:

- `classify(_:operation:)` returns a stable `code`, `category` and `operation`,
  preserves trusted framework identity through wrapping, and retains the native
  cause locally.
- `call(_:body:)` applies an owning boundary and does not reclassify an existing
  `ExecutionFailure`.
- `project(_:)` exposes only `code`, `category` and `operation`. Multi-operation
  legacy codes are not guessed; unsupported or unknown classifications project
  as `EXECUTION_INTERNAL` at `run.execute`.

Covered unclassified failures receive candidate catalog codes at validation,
Policy evaluation, model generation and provider streaming, tool lookup,
invocation and result serialization, middleware, approval hooks, event-sink
emission and stream-consumer delivery. Unsupported streaming reports
`MODEL_OPERATION_UNSUPPORTED`; it is distinct from `STREAM_DELIVERY_FAILED`.
Native timeouts and arbitrary values do not establish deadline or cancellation
identity.

Candidate `run.failed` events use this projection, never raw exception messages
or causes. A failure while reporting an existing primary failure does not
replace it. Failure delivering `run.completed` does not emit an opposite
`run.failed` event. These are limited safeguards, not an execution
outcome/effect-certainty protocol. Tool-call events can still contain arguments
under the existing event contract; this change is not a blanket redaction.

## Verification And Gaps

```powershell
cd language/swift
swift test
swift run praxo-conformance
python api-snapshot.py --check
python api-snapshot.py --candidate --check
```

The released API snapshot is `api/0.12.0.txt`; the unreleased candidate snapshot
is `api/0.13.0.txt` and still declares the shipped `SPEC_VERSION` 0.2.0. The
default `api-snapshot.py --check` excludes `Sources/PraxoCore/Candidate` and
remains unchanged; `--candidate` selects the additive snapshot.

Candidate regressions live in `Tests/PraxoCoreTests/CandidateTests.swift` and
cover GOV-01 missing Policy before access, GOV-02 omitted versus explicit empty
scope, GOV-03 assembly-time name snapshots, GOV-04 per-entry revalidation and
configuration freezing, and GOV-05 independent opt-outs with Policy denial. They
also exercise stable boundary classification, native cause retention, trusted
identity preservation, privacy projection, tool/result boundaries, unsupported
streaming versus delivery failure, approval hooks, sink primary preservation and
completion-delivery safeguards.

Local Windows full `swift test` remains blocked by the pre-existing
SwiftPM-generated test-runner toolchain limit documented in `PUBLISHING.md`: the
generated `Testing` entry point cannot build against the assembled Windows SDK.
The XCTest sources themselves compile, and the fifteen candidate regressions were
executed through a native XCTest runner with a clean result. `swift build` links
the library and products, `swift run praxo-conformance` passes the eleven 0.2.0
vector groups (including the policy group after Windows drive-letter path
resolution was fixed), and both API snapshots check clean.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution/delivery/effect outcomes. No retries or zero-effects guarantee
can be inferred from any code.
