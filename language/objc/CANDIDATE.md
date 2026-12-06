# Objective-C Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Objective-C acceptance of spec 0.3.0. The pod
version remains 0.10.0 and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release.

## Opt In

```objc
#import "PraxoCandidate.h"

PXRCandidateOptions *options = [PXRCandidateOptions
    optionsWithModel:PXRModelCreateStatic(@"No tools are available.")];
options.allowWithoutPolicy = YES;
options.toolScope = @[];
PXRCandidateRunner *runner = [[PXRCandidateRunner alloc] initWithOptions:options];
NSError *error = nil;
NSDictionary *result = [runner runSession:PXRSessionCreate(@"example", @[])
                                  prompt:@"Hello"
                                   error:&error];
```

For normal governed execution, set `legacyOptions[@"policy"]` and an explicit
`toolScope`, for example `@[@"read_document"]`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks happen on every `runSession:prompt:error:` entry, before event sinks,
Policy, model calls or tools. Construction alone is not validation.

`toolScope == @[]` is valid and advertises and permits no tools, including when
`legacyOptions[@"requireToolScope"]` is set. `allowWithoutPolicy` and
`allowAllRegisteredTools` are independent explicit opt-outs. Neither disables an
existing Policy, approval, selector, cancellation or resource limit.
`legacyOptions[@"requirePolicy"]` still prevents a missing Policy even with the
Policy opt-out.

`allowAllRegisteredTools` snapshots registry names when the runner is assembled.
Later registrations do not expand this runner's authority, even if the snapshot
was empty. Build another runner to refresh the snapshot. A scope and the
all-tools opt-out cannot be combined. Scope names must be nonempty strings; an
unregistered but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND`
when used. This is a name snapshot, not a permanent binding to tool identities.

## Compatibility And Freeze

`PXRAgentRun` remains the shipped compatibility path: missing Policy and an empty
`allowedTools` list are permissive, and legacy required-control checks and error
identities remain unchanged. Adopting `PXRCandidateRunner` is explicit and can
introduce earlier rejections. Do not switch all consumers implicitly. Candidate
scope does not infer from legacy `allowedTools`; a nonempty legacy list only
further restricts candidate scope.

At candidate run entry, the effective option record, registry membership,
system prompt, budgets and request configuration are copied. Middleware lists,
limits, approval callbacks, model, Policy, sink and other dependency references
are selected before callbacks. Mutating the source options during a run cannot
swap these references, widen scope, replace registry entries, or change the
copied budgets or system prompt. Later runs take a new configuration copy and
repeat validation.

Models, tools, policies, middleware blocks and sinks remain caller-owned service
objects. Their internal mutable state is not deep-cloned or made thread-safe;
these dependencies must enforce their own invariants. This limitation prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

Candidate failures are `NSError` values in `PXRCandidateErrorDomain`. The stable
code remains available through `PXRCodeFromError` and `PXRCodeKey`; category and
operation are exposed through `PXRCandidateCategoryKey`,
`PXRCandidateOperationKey`, `PXRExecutionCategory`, and `PXRExecutionOperation`.
Native causes remain local under `NSUnderlyingErrorKey`. The existing
`PXRCoreError` identity and wire serialization are unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool invocation, tool-result serialization,
event-sink emission and stream-consumer delivery. Unsupported streaming has its
own candidate code, distinct from delivery failure. Native timeouts and arbitrary
error code properties do not establish deadline or cancellation identity.

`PXRExecutionClassify` preserves framework-owned `PXRCoreErrorDomain`
classifications rather than matching messages. Its boundary vocabulary is finite;
unknown boundary labels are rejected by `PXRExecutionFailureAtBoundary`.
`PXRExecutionProjection` exposes only `code`, `category`, and `operation`.
Projection preserves a finite subset of unambiguous legacy classifications;
unsupported or ambiguous classifications project as `EXECUTION_INTERNAL`. In
particular, multi-operation legacy codes are not guessed from messages. The
original `NSError` remains available locally.

Candidate `run.failed` events use this projection, never raw messages. Failure
reporting sink errors do not replace an existing primary failure. Failure
delivering `run.completed` does not emit an opposite `run.failed` event. These are
limited safeguards, not an execution outcome/effect-certainty protocol. Tool-call
events can still contain arguments under the existing event contract; this change
is not a blanket redaction of every event or adapter exporter.

## Verification And Gaps

```powershell
python language/objc/run-tests.py
python language/objc/api-snapshot.py --check
python language/objc/api-snapshot.py --check --candidate
```

`language/objc/tests/candidate.m` runs inside the existing native suite. The
existing conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions add no fixture groups and no published release
declarations. API candidate metadata in `CANDIDATE_VERSION` selects the
unreleased 0.11.0 snapshot, leaving released snapshots intact. Regenerate through
the existing generator:

```powershell
python language/objc/api-snapshot.py --candidate
```

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution/delivery/effect outcomes. No retries or zero-effects guarantee
can be inferred from any code. Default error projection alone does not establish
metrics/exporter conformance or full ERR/OBS acceptance.
