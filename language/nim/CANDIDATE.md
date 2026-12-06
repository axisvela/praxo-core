# Nim Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Nim acceptance of spec 0.3.0. The Nimble
package version remains `0.11.0` and the shipped conformance binding remains
`0.2.0`. Do not publish this working tree as the existing release.

## Opt In

```nim
import std/options

import praxo
import praxo/candidate

var candidate = newCandidateOptions(staticModel("No tools are available."))
candidate.allowNoPolicy = true
candidate.toolScope = some(newSeq[string]())
let result = runCandidate(candidate, newSession("example"), "Hello")
echo result.output
```

For normal governed execution, provide `candidate.options.policy` and an explicit
`candidate.toolScope = some(@["read_document"])`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks run on every `runCandidate` entry, before middleware, Policy, event
sinks, model calls, or tools. Construction alone is not validation.

`toolScope = some(newSeq[string]())` is valid and advertises and permits no
tools, including when `requireToolScope` is set. `allowNoPolicy` and
`allowAllTools` are independent explicit opt-outs. Neither disables an existing
Policy, approval, selector, cancellation, or resource limit. `requirePolicy`
still rejects a missing Policy even with the Policy opt-out.

`allRegisteredTools(candidate)` snapshots the current registry names at assembly.
Later registration does not expand this candidate's authority, even if the
snapshot was empty; build another candidate to refresh it. A scope and the
all-tools opt-out cannot be combined. Scope names must be nonempty strings; an
unregistered but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND`
when used. This is a name snapshot, not a permanent binding to tool identity.

## Compatibility And Freeze

`runAgent(options, session, prompt)` remains the shipped compatibility path:
missing Policy and an empty `allowedTools` list are permissive, and legacy error
identities are unchanged. Adopting `runCandidate` is explicit and can introduce
earlier rejections. Do not switch all consumers implicitly.

At candidate run entry, the effective record is revalidated and copied: scope
names, the tool registry sequence, the middleware list, `interruptOn`, copied
budget/limit values, selected model, Policy, sink, structured-output
configuration, and approval callbacks are selected before the loop. Later
mutation of the source options during a run cannot swap these references, widen
scope, replace registry entries, or change the copied limits. Each run takes a
fresh copy and repeats validation. `onDelta`, `onInterrupt`, and
`onInterruptDecision` are wrapped once at snapshot time so their boundary stays
fixed for the run.

Models, tools, policies, middleware, selectors, and sinks remain caller-owned
service objects. Their internal mutable state is not deep-cloned or made
thread-safe; those dependencies must enforce their own invariants. This
limitation prevents claiming complete GOV-04 acceptance or a general immutable
runtime.

## Candidate Errors

`CandidateError` is a candidate-only `CatchableError` exposing `code`, `category`,
`operation`, and a local native `cause`. It is not the legacy `PraxoError`, so a
consumer should handle both or catch `CatchableError`. The existing `PraxoError`
API and wire serialization are unchanged.

Covered unclassified failures receive stable catalog codes at `run.validate`,
`policy.authorize`, `model.generate`, `model.stream`, `tool.resolve`,
`tool.validate`, `tool.invoke`, `tool.result`, `middleware.invoke`, `hook.invoke`,
`sink.emit`, `stream.deliver`, and `approval.decide`. Classification uses a finite
boundary table, not message text. Trusted framework classifications keep their
original code and owning operation through wrapping; arbitrary error properties
do not establish identity. Unknown remote codes fall back to
`EXECUTION_INTERNAL` without turning failure into success.

Unsupported declared streaming is `MODEL_OPERATION_UNSUPPORTED`, distinct from
`STREAM_DELIVERY_FAILED`. Native timeouts and unrelated nested failures do not
establish deadline or cancellation identity.

`projection(error)` and `project(error)` expose only `code`, `category`, and
`operation`; raw messages, causes, credentials, arguments, and provider bodies
are excluded. Candidate `run.failed` events use this projection. A failure while
reporting `run.failed` does not replace an existing primary failure, and a
failure delivering `run.completed` does not emit an opposite `run.failed` event.
These are limited safeguards, not a full execution outcome or effect-certainty
protocol. Tool-call events can still contain arguments under the existing event
contract; this change is not a blanket redaction.

## Verification And Gaps

```powershell
$env:PATH = "D:\dev\winlibs\mingw64\bin;" + $env:PATH
D:\dev\nim-2.2.12_x64\nim-2.2.12\bin\nim.exe c --path:language/nim/src --hints:off --out:build/praxo-nim-tests language/nim/tests/run_tests.nim
./build/praxo-nim-tests
D:\dev\nim-2.2.12_x64\nim-2.2.12\bin\nim.exe c --path:language/nim/src --hints:off --out:build/praxo-nim-conformance language/nim/conformance/run.nim
./build/praxo-nim-conformance
python language/nim/api-snapshot.py --check
python language/nim/api-snapshot.py --candidate --check
```

The existing conformance command still runs exactly the same 0.2.0 fixture
groups. Candidate regressions run separately and within the native test suite;
no new fixture groups or published release declarations are implied. Candidate
API metadata lives in `CANDIDATE_VERSION` and `api/0.12.0.txt`; released snapshots
are not overwritten. Regenerate through the existing script:

```powershell
python language/nim/api-snapshot.py --candidate
```

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes native cancellation and
deadline outcome mapping, final authorized history reconciliation, stream
model-middleware ordering, full batch result observation, atomic
cancellation/commit ordering, secondary-failure storage, uniform hook/error
propagation, complete legacy and adapter mappings, and separate
execution/delivery/effect outcomes. No retries or zero-effects guarantee can be
inferred from any code. Default error projection alone does not establish
metrics/exporter conformance or full ERR/OBS acceptance.
