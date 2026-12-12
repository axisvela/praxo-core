# Objective-C Execution Release

Objective-C Core `0.11.0` releases execution contract `0.3.0` through
`PraxoCandidate.h`. The governed entry is `PXRCandidateRunner`; `PXRAgentRun`
remains the permissive legacy compatibility path. The pod version is `0.11.0`
and `PXRSpecVersion` is `0.3.0`. CocoaPods publication is a separate step.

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
Policy presence and tool scope are resolved when `PXRCandidateRunner` is
assembled, and that frozen record is revalidated on every
`runSession:prompt:error:` entry before event sinks, Policy, model calls or
tools. A later source-option change requires a new runner.

`toolScope == @[]` is valid and advertises and permits no tools, including when
`legacyOptions[@"requireToolScope"]` is set. `allowWithoutPolicy` and
`allowAllRegisteredTools` are independent explicit opt-outs. Neither disables an
existing Policy, approval, selector, cancellation or resource limit.
`legacyOptions[@"requirePolicy"]` still prevents a missing Policy even with the
Policy opt-out, and `legacyOptions[@"requireToolScope"]` still rejects the
all-tools opt-out.

`allowAllRegisteredTools` snapshots registry names when the runner is assembled.
Later registrations do not expand this runner's authority, even if the snapshot
was empty. Named and explicit-empty scopes are frozen at the same point. Build
another runner to refresh the snapshot. A scope and the all-tools opt-out cannot
be combined. Scope names must be nonempty strings; an unregistered but
explicitly scoped name still fails lookup with `TOOL_NOT_FOUND` when used. A
nonempty legacy `allowedTools` list further restricts the frozen scope. This is
a name snapshot, not a permanent binding to tool identities.

## Execution Contract

`PXRCandidateRunner` reconciles the recorded assistant `toolCalls` with the final
authorized ids, names and arguments after HITL and middleware edits, and pairs
each tool result with the final id (EXEC-01). The original proposal is not
mutated.

`PXRCandidateOptions.modelMiddleware` receives `(kind, request, onDelta, next)`
and applies one declared chain to both streaming and non-streaming calls
(EXEC-02). A wrapper cannot silently disappear in stream mode.

`PXRCandidateOptions.onToolResult` observes every outcome of a started batch when
`maxParallelTools` is greater than one. The Core does not create threads; it runs
a bounded sequential batch, attempts every started entry, and keeps the first
error primary (EXEC-03).

`PXRCandidateOptions.cancellation` is checked before model access and before
terminal commit. Pre-commit cancellation prevents `run.completed` and delivers
exactly one terminal event (EXEC-04). `afterRun` cleanup and sink reporting
failures cannot replace a primary failure (EXEC-05). A `run.completed` delivery
failure reports `SINK_DELIVERY_FAILED` without emitting an opposite `run.failed`
event or claiming rollback (EXEC-06).

## Compatibility And Freeze

`PXRAgentRun` remains the shipped compatibility path: missing Policy and an empty
`allowedTools` list are permissive, and legacy required-control checks and error
identities remain unchanged. Adopting `PXRCandidateRunner` is explicit and can
introduce earlier rejections. Do not switch all consumers implicitly. Candidate
scope does not infer from legacy `allowedTools`; a nonempty legacy list only
further restricts candidate scope.

Policy presence and the resolved tool scope are frozen when the runner is
assembled. At candidate run entry, the effective option record, registry
membership, system prompt, budgets and request configuration are copied.
Middleware lists, limits, approval callbacks, model, sink and other dependency
references are selected before callbacks. Mutating the source options during or
after assembly cannot remove the retained Policy, widen the frozen scope, swap
these references, replace registry entries, or change the copied budgets or
system prompt. Later runs reuse the frozen governance and take a new copy of the
remaining configuration.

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
event-sink emission, stream-consumer delivery, middleware and hooks. Unsupported
streaming has its own candidate code, distinct from delivery failure. Native
timeouts and arbitrary error code properties do not establish deadline or
cancellation identity.

`PXRExecutionClassify` preserves framework-owned `PXRCoreErrorDomain`
classifications rather than matching messages. Its boundary vocabulary is finite;
unknown boundary labels are rejected by `PXRExecutionFailureAtBoundary`.
`PXRExecutionProjection` exposes only `code`, `category`, and `operation`.
Projection preserves a finite subset of unambiguous legacy classifications;
unsupported or ambiguous classifications project as `EXECUTION_INTERNAL`. In
particular, multi-operation legacy codes are not guessed from messages. The
original `NSError` remains available locally.

`PXRCandidateAssessEffects` and `PXRCandidateOutcomeCreate` keep execution state,
reason code and effect certainty independent (ERR-03). Effect certainty is
`committed`, `no-effect` or `unknown`; it is never inferred from a code alone,
and retry requires verified evidence plus explicit retry safety.
`PXRCandidateMetricLabels` accepts only `code`, `category` and `operation`
(OBS-01); run/session ids, messages, tool names, URLs, arguments and causes are
rejected.

Candidate `run.failed` events use the execution projection, never raw messages.
Failure reporting sink errors do not replace an existing primary failure. Failure
delivering `run.completed` does not emit an opposite `run.failed` event. Tool-call
events can still contain arguments under the existing event contract; this change
is not a blanket redaction of every event or adapter exporter.

## Verification And Gaps

```powershell
python language/objc/run-tests.py
python language/objc/api-snapshot.py --check
python language/objc/examples/consumer/packaged_test.py
```

`language/objc/tests/candidate.m` covers GOV-01 through GOV-05, including
assembly-frozen Policy and scope, and ERR-01/ERR-02.
`language/objc/tests/execution.m` adds named native tests for EXEC-01 through
EXEC-06, ERR-03 and OBS-01. The conformance command runs the eleven `0.3.0`
vector groups. Default `api-snapshot.py --check` verifies the released
`api/0.11.0.txt`; `--candidate` remains available for the same coherent version.

Honest gaps: the Core does not create threads and runs parallel tools as a
bounded batch observer. It does not implement an exporter-specific metrics
pipeline, durable effects, an effect ledger, exactly-once execution,
secondary-error storage, execution-deadline integration, native remote-code
handling, SPEC-01, or full Go hook parity. No retries or zero-effects guarantee
can be inferred from any code. `objc/v0.11.0` is source-prepared; CocoaPods
publication is a separate step.
