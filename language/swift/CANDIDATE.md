# Swift Execution Contract 0.4.0

Swift package `0.23.0` releases execution contract `SPEC_VERSION` `0.4.0`. The
governed entry is `CandidateOptions` with `CandidateRunner`; `Agent(AgentOptions)`
remains the legacy permissive compatibility path. Metadata is coherent in
`language/swift/VERSION` (`0.23.0`), `Candidate.apiVersion` (`0.23.0`),
`Candidate.targetSpecVersion` (legacy `0.3.0` candidate target),
`PraxoCoreVersion`/`PraxoSpecVersion` (`0.4.0`), the conformance
`SPEC_VERSION` binding, and the released `language/swift/api/0.23.0.txt`
snapshot.

SPEC 0.4.0 adds public governance on `CandidateRunner`, public portable
configuration/MCP lifecycle (`Contract04Config`, `Contract04Bindings`,
`Contract04McpPlan`, `Contract04ExtensionInstaller`,
`Contract04AssemblyHandle`), and governed delegation (`Contract04Delegation`,
`Contract04Parent`, `Contract04Reservation`, `Contract04Task`). The legacy
`0.3.0` experimental loader (`PortableSharedConfig`) remains isolated: it
accepts `0.3.0` documents and rejects `0.4.0` documents before binding or model
resolution.

## Governed Entry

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

`CandidateOptions.allRegisteredTools()` snapshots registry names when called. A
runner assembled with `allowAllTools` and no explicit scope also snapshots
registry names at construction. Assembly also binds the tool instances present
for the authorized scope. Later same-name registry replacement does not change
the advertised specs or the executed tool instance, and later new-name
registrations do not expand authority, even if the snapshot was empty. Build
another runner to refresh the snapshot. A scope and the all-tools opt-out cannot
be combined. Scope names must be nonempty strings; an unregistered but
explicitly scoped name fails lookup with `TOOL_NOT_FOUND` when used.

## Compatibility And Freeze

`Agent(AgentOptions)` remains the shipped compatibility path: missing Policy and
an empty `allowedTools` list stay permissive, and the existing required-control
constructor checks remain unchanged. Adopting `CandidateOptions` and
`CandidateRunner` is explicit and can introduce earlier rejections. Candidate
controls do not infer scope from legacy `allowedTools`.

At candidate assembly the runner snapshots registry entries and binds the
authorized tool instances. At run entry the effective model, Policy/handler,
callbacks, event sink/emitter, middleware lists, limits, context budget, system
prompt, scope and advertised specs are copied into a value-type configuration
record. Mutating the source options or registry during or between runs cannot
swap those references, widen scope, replace bound registry entries or change the
copied values. Later runs take a new configuration copy and repeat validation.

Models, tools, policies, middleware, closures and sinks remain caller-owned
service objects. Their internal mutable state is not deep-cloned or made
thread-safe; these dependencies must enforce their own invariants. Batch tool
execution is a bounded observer over prepared calls, not a thread scheduler.

## Execution Semantics

`CandidateOptions` adds the declared execution seams:

- `modelMiddleware` applies the same ordered wrappers to streaming and
  non-streaming model calls.
- `onToolResult` observes every started batch outcome, including outcomes that
  follow an earlier failure in the same batch; the first error stays primary.
- `cancellation` is checked before each step, after model generation, before
  batch tools, and before terminal commit. An accepted pre-commit cancellation
  produces exactly one `run.failed`; a committed `run.completed` is not
  overwritten.
- `maxParallelTools` is a bounded batch marker; this Core does not create
  threads or own a parallel scheduler.

Tool middleware adds `beforeRun` and `afterRun` alongside `beforeTool`.
`afterRun` runs on success and failure; its failure is secondary when a primary
failure already exists, and reports when no primary failure exists. Reported
`run.failed` events use the allowlisted `{code, category, operation}` projection.
Failure delivering `run.completed` yields `SINK_DELIVERY_FAILED` without an
opposite `run.failed`.

The recorded assistant tool calls are rewritten to the final authorized
name/id/arguments, and tool results pair by the effective id. The original model
proposal is not mutated.

## Candidate Errors

`ExecutionFailure` is a released error with local native causes available
through `cause`. It is not a subclass of the legacy `PraxoError`.
`ExecutionErrorClassifier` provides a finite boundary table:

- `classify(_:operation:)` returns a stable `code`, `category` and `operation`,
  preserves trusted framework identity through wrapping, and retains the native
  cause locally.
- `call(_:body:)` applies an owning boundary and does not reclassify an existing
  `ExecutionFailure`.
- `project(_:)` exposes only `code`, `category` and `operation`. Multi-operation
  legacy codes are not guessed; unsupported or unknown classifications project
  as `EXECUTION_INTERNAL` at `run.execute`.

Covered unclassified failures receive catalog codes at validation, Policy
evaluation, model generation and provider streaming, tool lookup, invocation and
result serialization, middleware, approval hooks, event-sink emission and
stream-consumer delivery. Unsupported streaming reports
`MODEL_OPERATION_UNSUPPORTED`; it is distinct from `STREAM_DELIVERY_FAILED`.
Native timeouts and arbitrary values do not establish deadline or cancellation
identity.

`ExecutionFailure.outcome` and `ExecutionOutcome` keep execution state, reason
and effect certainty independent. `EffectEvidence` certainty is `committed`,
`no-effect` or `unknown`; retry is authorized only with explicit verified effect
or verified pre-effect plus explicit retry safety. A code never authorizes
retry. `ExecutionFailure.metricLabels` and `ExecutionMetricLabels` allow only
`code`, `category` and `operation`; correlation ids, messages, tool names, URLs,
arguments and causes are rejected.

## Verification And Boundaries

```powershell
python api-snapshot.py --check
python api-snapshot.py --candidate --check
```

The released API snapshot is `api/0.23.0.txt`; the default `--check` includes
the formerly candidate-only symbols. `--candidate` remains a compatibility alias
because `Candidate.apiVersion` equals `VERSION`.

`Tests/PraxoCoreTests/CandidateTests.swift` covers GOV-01 through GOV-05 and
ERR-01/02. `Tests/PraxoCoreTests/ExecutionContractTests.swift` adds named native
tests for EXEC-01 through EXEC-06, ERR-03 and OBS-01. Both are executed through a
native XCTest runner in this environment.

`examples/packaged-consumer` is an isolated SPM package with governed allow and
deny scenarios. The local Windows toolchain cannot build SwiftPM test or package
targets because the generated frontend cannot assemble the Windows SDK C module;
direct `swiftc` builds the library, conformance runner and XCTest runner, and the
isolated consumer compiled against the built module passes allow and deny. The
SPM consumer build remains blocked locally pending that toolchain fix.

Honest gaps: full exporter privacy for arbitrary application sinks,
execution-deadline integration, remote-framework-code handling, secondary-error
storage, SPEC-01 capability claims, live provider verification, thread-level
parallel tool execution, and the local SwiftPM build. No retries or zero-effects
guarantee can be inferred from any code.
