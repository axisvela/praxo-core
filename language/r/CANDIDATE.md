# R Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not R acceptance of spec 0.3.0. The package
version remains 0.14.0 and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release.

## Opt In

```r
source("language/r/R/core.R")
source("language/r/R/candidate_errors.R")
source("language/r/R/candidate.R")

options <- candidate_options(
  function(request) response(message(roles$assistant, "No tools are available.")),
  scope = character(),
  allow_no_policy = TRUE
)
result <- candidate_run(options, "Hello")
cat(result$output)
```

`candidate_options` returns a reference object (an environment) so a runner
observes later explicit mutations. `candidate_run(options, prompt, session,
session_id)` is the direct entry; `candidate_runner(options)` returns a closure
that revalidates the same options on every call.

For normal governed execution, provide `policy` and an explicit
`scope = c("read_document")`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks happen on every `candidate_run` entry, before middleware, Policy,
events, model calls or tools. Construction alone is not validation.

`scope = character()` is valid and advertises and permits no tools, including
when `require_tool_scope = TRUE`. `allow_no_policy` and `allow_all_tools` are
independent explicit opt-outs. Neither disables an existing Policy, approval,
selector, cancellation or resource limit. `require_policy` still prevents a
missing Policy even with the Policy opt-out, and `require_tool_scope` still
prevents an omitted scope even with the all-tools opt-out.

`candidate_all_registered_tools(options)` snapshots the current tool names into
`options$scope` at assembly time. Supplying `allow_all_tools = TRUE` to
`candidate_options` snapshots the same names when the options object is
assembled. Later registrations do not expand this candidate's authority, even if
the snapshot was empty. Build another options object to refresh the snapshot. A
scope and the all-tools opt-out cannot be combined. Scope names must be nonempty
strings; an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. A nonempty legacy `allowed_tools` value only further
restricts candidate scope.

`agent_run` remains the shipped compatibility path: missing Policy and an empty
`allowed_tools` vector are permissive, and its existing limits, approvals and
error identities are unchanged. Candidate controls do not infer scope from
legacy `allowed_tools`.

## Compatibility And Freeze

At candidate run entry, the effective option record, scoped tool bindings,
advertised specs, limits, callback references, model, Policy, sink and event
dependencies are selected before middleware callbacks. Mutating the options
environment during a run cannot swap those references, widen scope, replace
boundary tools, or change the copied limits. Later runs take a new configuration
copy and repeat validation.

Configuration containers are copied; caller-owned service objects (models,
tools, policies, middleware, selectors, redactors, closures and sinks) are not
deep-cloned or made thread-safe. Their internal mutable state remains their own
responsibility. This prevents claiming complete GOV-04 acceptance or a general
immutable runtime.

The candidate loop reuses `agent_run` with two additive, default-null seams:
`tool_serializer` classifies tool-result serialization and `error_projector`
provides the allowlisted `run.failed` projection. Default `agent_run` behavior is
unchanged. `candidate_run` wraps Policy evaluation, model generation and
streaming, tool invocation, approval handlers, middleware callbacks, event-sink
emission and stream-consumer delivery in a finite boundary classifier.

## Candidate Errors

Candidate errors are conditions that also inherit `praxo_error`, with `code`,
`category`, `operation`, and a native `cause` retained locally. Existing
`praxo_error` handling still works, and the established API and wire output are
unchanged.

Covered unclassified failures receive stable catalog codes at Policy evaluation,
model generation, provider streaming, tool invocation, tool-result
serialization, middleware callbacks, event-sink emission and stream-consumer
delivery. Unsupported streaming (`MODEL_OPERATION_UNSUPPORTED`) is distinct from
provider stream failure and stream delivery failure. Native timeouts and
arbitrary condition properties do not establish deadline or cancellation
identity; only trusted framework classifications retain their code and owning
operation.

`candidate_classify(error, operation)` preserves known framework identity and
classifies otherwise unknown failures at the immediate boundary.
`candidate_projection(error)` exposes only `code`, `category`, and `operation`.
Candidate `run.failed` events use this projection, never raw messages or causes.
Failure reporting through a sink does not replace an existing primary failure.
Unknown or untrusted classifications fall back to `EXECUTION_INTERNAL`.

## Verification And Gaps

```powershell
& D:/dev/R/bin/Rscript.exe language/r/tests/run_tests.R
& D:/dev/R/bin/Rscript.exe language/r/conformance/run.R
& D:/dev/R/bin/Rscript.exe language/r/api-snapshot.R --check
& D:/dev/R/bin/Rscript.exe language/r/api-snapshot.R --candidate --check
```

The candidate snapshot is additive at `language/r/api/candidate-0.15.0.txt`;
released snapshots are untouched and `--check` continues to validate
`api/0.14.0.txt`. Candidate regressions live in
`language/r/tests/helpers/candidate_tests.R` and run within
`language/r/tests/run_tests.R`. The eleven conformance groups remain the shipped
0.2.0 baseline; no new fixture groups or release declarations are implied.

Outstanding evidence includes final packaged-artifact consumers and complete
0.3.0 acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, secondary-failure storage, uniform
hook/error propagation, complete legacy and adapter mappings, and separate
execution/delivery/effect outcomes. Completion-delivery safeguards are limited;
a failing `run.completed` delivery can still surface the loop's failure path.
No retries or zero-effects guarantee can be inferred from any code. Default
error projection alone does not establish metrics/exporter conformance or full
ERR/OBS acceptance.
