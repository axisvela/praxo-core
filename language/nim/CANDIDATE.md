# Nim Execution Contract Surface

This documents the governed execution contract 0.3.0 surface for praxo-core
(praxocore). It was developed as an opt-in candidate and is released in the
Nimble package `0.12.0` with `SPEC_VERSION` `0.3.0`. The legacy
`runAgent(options, session, prompt)` entry point remains the permissive
compatibility path.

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
Assembling a `CandidateAgent` also binds the matching tool instances. Later
registration or same-name replacement does not expand the candidate's authority
or change advertised specs or the executed tool instance, even if the name
snapshot was empty; build another candidate to refresh it. A scope and the
all-tools opt-out cannot be combined. Scope names must be nonempty strings; an
unregistered but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND`
when used.

## Governed Execution Surface

- `CandidateOptions.modelMiddleware` declares the model middleware factories.
  Both streaming and non-streaming calls compose the same ordered wrappers, so a
  wrapper cannot silently disappear in stream mode.
- `CandidateOptions.onToolResult` observes every started tool outcome, including
  outcomes after an earlier failure in the same batch. The first error stays
  primary.
- `CandidateOptions.cancellation` supplies pre-commit cancellation checks. A
  cancelled run emits exactly one terminal `run.failed` with `AGENT_CANCELLED`; a
  committed `run.completed` is not overwritten.
- `CandidateOptions.maxParallelTools` bounds tool batches; later outcomes are
  still observed after an earlier failure.
- Recorded assistant tool calls are rewritten to the final authorized
  name/id/arguments, and result messages use the effective id. The original model
  proposal is not mutated.
- A failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` without an
  opposite `run.failed`. Secondary cleanup, observation and reporting failures do
  not replace the first primary error.
- `CandidateError.outcome`/`newExecutionOutcome` expose execution state, reason
  and effect certainty in `committed`, `no-effect` or `unknown`. Certainty
  defaults to `unknown`; no code alone proves zero effects or authorizes retry.
- `metricLabels` accepts only `code`, `category` and `operation`; run/session
  identifiers, messages, tool names, URLs, arguments and causes are rejected.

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

`CandidateError` is a `CatchableError` exposing `code`, `category`, `operation`,
and a local native `cause`. It is not the legacy `PraxoError`, so a consumer
should handle both or catch `CatchableError`. The existing `PraxoError` API and
wire serialization are unchanged.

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
Tool-call events can still contain arguments under the existing event contract;
this change is not a blanket redaction.

## Verification

```powershell
$env:PATH = "D:\dev\winlibs\mingw64\bin;" + $env:PATH
D:\dev\nim-2.2.12_x64\nim-2.2.12\bin\nim.exe c --path:language/nim/src --hints:off --out:build/praxo-nim-tests language/nim/tests/run_tests.nim
./build/praxo-nim-tests
D:\dev\nim-2.2.12_x64\nim-2.2.12\bin\nim.exe c --path:language/nim/src --hints:off --out:build/praxo-nim-conformance language/nim/conformance/run.nim
./build/praxo-nim-conformance
python language/nim/api-snapshot.py --check
python language/nim/api-snapshot.py --candidate --check
```

The named execution-contract tests live in `language/nim/tests/run_tests.nim`:
`testExec01EffectiveCallHistory`, `testExec02ModelMiddlewareOrdering`,
`testExec03BatchOutcomeObservation`, `testExec04CancellationTerminalOrdering`,
`testExec05PrimaryErrorPrecedence`, `testExec06CompletionDeliveryNoOpposite`,
`testErr03EffectCertainty` and `testObs01BoundedMetricLabels`. The API metadata is
`0.12.0` in `VERSION`, `CANDIDATE_VERSION` and `api/0.12.0.txt`.

Outstanding evidence includes complete legacy and adapter mappings, full
exporter privacy for arbitrary application sinks, execution-deadline
integration, remote framework code handling, and secondary-error storage. No
retries or zero-effects guarantee can be inferred from any code. Default error
projection alone does not establish metrics/exporter conformance for arbitrary
sinks.
