# Haskell Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Haskell acceptance of spec 0.3.0. The Cabal
package version remains 0.12.1, the released API snapshot remains
`api/0.12.1.txt`, and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release.

## Opt In

```haskell
import qualified Praxo.Agent as A
import qualified Praxo.Candidate.Options as CO
import qualified Praxo.Candidate.Runner as CR
import Praxo.Json (Json(..))

main :: IO ()
main = do
    let base = A.AgentOptions
            { A.generate = \_ -> pure (Right (A.Response "No tools are available." [] 0 0))
            , A.invoke = \_ -> pure (Right JNull)
            , A.emit = \_ -> pure (Right ())
            , A.maxSteps = 8
            , A.maxTokens = 0
            , A.policy = Nothing
            , A.allowedTools = []
            , A.requirePolicy = False
            , A.requireToolScope = False
            , A.runId = "example"
            , A.sessionId = "example"
            , A.interruptOn = []
            , A.onInterruptDecision = Nothing
            , A.onInterrupt = Nothing
            , A.beforeTool = Nothing
            , A.onDelta = Nothing
            , A.generateStream = Nothing
            }
        options = (CO.defaultOptions base)
            { CO.candidateAllowWithoutPolicy = True
            , CO.candidateScope = Just []
            }
    result <- CR.runCandidate (CR.newRunner options) [] "Hello"
    print result
```

For normal governed execution, provide `A.policy` and an explicit
`candidateScope = Just ["read_document"]`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks happen on every `runCandidate` entry, before middleware, Policy,
event sinks, model calls or tools. Constructing a `Runner` alone is not
validation.

`candidateScope = Just []` is valid and advertises and permits no tools,
including when `A.requireToolScope` is set. `candidateAllowWithoutPolicy` and
`candidateAllowAllRegisteredTools` are independent explicit opt-outs. Neither
disables an existing Policy, approval, selector, cancellation or resource
limits. `A.requirePolicy` still prevents a missing Policy even with the Policy
opt-out.

`candidateAllowAllRegisteredTools = True` snapshots
`candidateRegisteredTools` when the options value is assembled. Later registry
changes do not expand this Runner's authority, even if the snapshot was empty.
Build another options value to refresh the snapshot. `CO.allRegisteredTools`
records an explicit name snapshot. A scope and the all-tools opt-out cannot be
combined. Scope names must be nonempty strings; an explicitly scoped but
unregistered name still fails lookup with `TOOL_NOT_FOUND` when used. This is a
name snapshot, not a binding to tool object identities.

The required typed `generate` function is unchanged; no nullable-model API or
missing-model classification is introduced.

## Compatibility And Freeze

`A.runAgent` with `A.AgentOptions` remains the shipped compatibility path:
missing Policy and an empty `A.allowedTools` list are permissive; legacy
`requirePolicy` and `requireToolScope` behavior remains unchanged. Adopting
`Praxo.Candidate.Runner` is explicit and can introduce earlier rejections. Do
not switch all consumers implicitly.

Candidate controls do not infer scope from legacy `A.allowedTools`; a nonempty
legacy list only further restricts candidate scope. The candidate also gates
tool invocation directly so an explicit empty scope cannot rely on the legacy
empty-list-means-unrestricted behavior.

At candidate run entry the effective option record, scope names, registry name
snapshot, legacy restrictions, model/Policy/callback references and middleware
list are selected and copied. Haskell values are immutable, so rebinding a
source value after construction cannot swap these references or widen scope.
Each `runCandidate` call revalidates the captured value and builds a fresh
effective record. Mutating referenced service state through `IORef` or other
caller-owned effects is outside the framework boundary; such dependencies must
enforce their own invariants. This prevents claiming complete GOV-04 acceptance
or a general immutable runtime.

## Candidate Errors

`Praxo.Candidate.Errors.ClassifiedError` is a candidate-only classification
record with `classifiedCode`, `classifiedCategory`, `classifiedOperation`, and
local `classifiedAgentCause` / `classifiedExceptionCause`. It is not the legacy
`Praxo.Agent.AgentError`; candidate consumers should handle both. The existing
`AgentError` API and conformance vectors are unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation/provider streaming, tool invocation, tool-result serialization,
event-sink emission and stream-consumer delivery. Unsupported streaming has its
own candidate code, distinct from delivery failure. Native timeouts and arbitrary
exception text do not establish deadline or cancellation identity.

`classifyAgentError`, `classifyException`, and `classifyAt` preserve existing
framework values and their trusted identities rather than classifying by
message. The boundary vocabulary is finite; unsupported boundary labels cannot
be constructed. `projection` exposes only `code`, `category`, and `operation`.
Projection preserves a finite subset of unambiguous legacy classifications;
unsupported or unknown classifications project as `EXECUTION_INTERNAL`. In
particular, multi-operation legacy codes are not guessed from messages. Native
causes remain available locally and are not part of the projection.

Candidate `run.failed` events use this projection through
`candidateFailureSink`, never raw exception messages. Failure-reporting sink
errors do not replace an existing primary failure. Failure delivering
`run.completed` does not emit an opposite `run.failed` event. These are limited
safeguards, not an execution outcome/effect-certainty protocol. Tool-call events
can still contain arguments under the existing event contract; this change is
not a blanket redaction of every event or adapter exporter.

The classifier does not catch exceptions thrown by the pure `A.policy`
function. Such a failure is classified at the run boundary rather than as
`policy.authorize`; Policy denial is covered. Approval handler exceptions are
wrapped at `hook.invoke`. Internal limit failures that never pass a wrapped
boundary do not carry a captured projection.

## Verification And Gaps

```powershell
$env:PATH = "D:\dev\ghc-9.12.2-x86_64-unknown-mingw32\bin;" + $env:PATH
python language/haskell/run-tests.py
python language/haskell/api-snapshot.py --check
```

The existing conformance command still runs the same 0.2.0 fixture groups.
Candidate regressions run inside `tests/Main.hs` through `run-tests.py`; no new
fixture groups or published release declarations are implied. The released
`api/0.12.1.txt` snapshot is untouched because candidate modules live under
`src/Praxo/Candidate/`; the established `api-snapshot.py` convention still
checks that released snapshot and the parity inventory.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, pure
Policy exception classification, and separate execution/delivery/effect
outcomes. No retries or zero-effects guarantee can be inferred from any code.
Default error projection alone does not establish metrics/exporter conformance
or full ERR/OBS acceptance.
