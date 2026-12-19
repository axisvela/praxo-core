# Haskell Execution Contract 0.3.0

This is the released execution-contract 0.3.0 integration for praxo-core
(praxocore). It ships in Cabal package version 0.13.0 with `SPEC_VERSION` 0.3.0
and the generated `api/0.13.0.txt` snapshot, which includes the
`Praxo.Candidate.*` modules. The eleven vector groups remain identical to the
0.2.0 inventory.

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
unregistered name still fails lookup with `TOOL_NOT_FOUND` when used. Scope
snapshots are deduplicated and sorted deterministically by name. Because
`AgentOptions` exposes one invoke function rather than a tool registry, the
candidate surface remains a name snapshot; `Praxo.PortableConfig.Assembly`
resolves and binds its `ToolBinding` map at assembly.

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
`run.completed` does not emit an opposite `run.failed` event. Effect certainty
is carried separately as `committed`, `no-effect` or `unknown` and is set only
from explicit evidence: cancellation, deadline and generic timeout remain
`unknown`, scope rejection is `no-effect`, and a tool-result failure after a
successful invocation is `committed`. Metric labels are bounded to `code`,
`category` and `operation`; messages, run/session IDs and arbitrary properties
are rejected. Tool-call events can still contain arguments under the existing
event contract; this change is not a blanket redaction of every event or
adapter exporter.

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

The conformance command runs the same eleven vector groups; the 0.3.0 inventory
matches the 0.2.0 content. Native execution-contract regressions run inside
`tests/Main.hs` through `run-tests.py`, covering EXEC-01 through EXEC-06, ERR-03
and OBS-01 in addition to GOV-01 through GOV-05. The generated
`api/0.13.0.txt` snapshot includes the promoted `Praxo.Candidate.*` modules and
the parity inventory is validated by `api-snapshot.py --check`.

Remaining gaps include the isolated packaged Cabal consumer, complete legacy and
adapter mappings, and pure Policy exception classification. The consumer harness
under `language/haskell/consumer/` reports BLOCKED because `cabal-install` is not
available in the local toolchain; it does not report a false pass. No retries or
zero-effects guarantee can be inferred from any code.
