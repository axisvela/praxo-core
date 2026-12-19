# R Execution Contract 0.3.0

R releases execution contract `SPEC_VERSION` 0.3.0 in package version `0.16.0`.
The governed path is `candidate_options`, `candidate_run`, and `candidate_runner`;
the shipped `agent_run` function remains the permissive compatibility path. The
released API snapshot `language/r/api/0.16.0.txt` includes the former
candidate-only symbols.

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

`candidate_options` returns a reference object (an environment) so the direct
`candidate_run` entry observes later explicit mutations.
`candidate_run(options, prompt, session, session_id)` validates the supplied
options on every call. `candidate_runner(options)` snapshots the effective
options, registered tool instances and advertised specs when the runner is
assembled and revalidates that retained copy on every call, so later same-name
tool replacement or source mutations cannot remove Policy, widen scope, change
advertised specs, or replace the executed tool instance. Build another runner
to adopt a changed source. Registry specs are sorted deterministically by name.

For normal governed execution, provide `policy` and an explicit
`scope = c("read_document")`. A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with `AGENT_TOOL_SCOPE_REQUIRED`.
Both checks happen before middleware, Policy, events, model calls or tools.
Options construction alone is not validation.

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
the snapshot was empty. Enabling `allow_all_tools` after construction does not
create a snapshot; the candidate resolves to zero tools instead of reading later
registrations. Build another options object to refresh the snapshot. A scope and
the all-tools opt-out cannot be combined. Scope names must be nonempty strings;
an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. A nonempty legacy `allowed_tools` value only further
restricts candidate scope.

`agent_run` remains the shipped compatibility path: missing Policy and an empty
`allowed_tools` vector are permissive, and its existing limits, approvals and
error identities are unchanged. Candidate controls do not infer scope from
legacy `allowed_tools`.

## Execution Behavior

- `candidate_options(model_middleware = )` declares ordered model middleware.
  Both streaming and non-streaming calls compose the same wrappers around one
  base model call.
- `candidate_options(on_tool_result = )` observes every started batch outcome,
  including outcomes that follow an earlier failure. The first error stays
  primary.
- The recorded assistant tool calls and tool-result ids are rewritten to the
  final authorized name/id/arguments after middleware replacement, HITL edit, and
  HITL respond. The original proposal is not mutated.
- Pre-commit cancellation prevents completion with exactly one terminal event; a
  committed completion is not overwritten.
- The first primary error survives secondary cleanup and reporting failures.
- A failed `run.completed` delivery is reported as `SINK_DELIVERY_FAILED` without
  rollback or an opposite `run.failed`.

## Compatibility And Freeze

Policy presence, tool scope, registered tool instances and advertised specs are
resolved when `candidate_runner` is assembled; the direct `candidate_run` entry
resolves and snapshots them from the supplied options on every call. At
candidate run entry, the effective option record, scoped tool bindings,
advertised specs, limits, callback references, model, Policy, sink, model
middleware wrappers and tool-result observer are selected before middleware
callbacks. Mutating the options environment or tool registry during a run cannot
swap those references, widen scope, replace boundary tools, or change the copied
limits. A retained runner reuses its assembly snapshot; a direct `candidate_run`
takes a new configuration copy and repeats validation.

Configuration containers are copied; caller-owned service objects (models,
tools, policies, middleware, selectors, redactors, closures and sinks) are not
deep-cloned or made thread-safe. Their internal mutable state remains their own
responsibility. This prevents claiming complete GOV-04 acceptance or a general
immutable runtime.

The candidate loop reuses `agent_run` with additive, default-null seams including
`model_middleware`, `on_tool_result`, `tool_serializer`, and `error_projector`.
Default `agent_run` behavior is unchanged. `candidate_run` wraps Policy
evaluation, model generation and streaming, tool invocation, approval handlers,
middleware callbacks, event-sink emission and stream-consumer delivery in a
finite boundary classifier.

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

`candidate_effects`, `candidate_outcome`, and `candidate_execution_outcome`
expose execution state, reason code, and effect certainty as independent fields.
Certainty is `committed`, `no-effect`, or `unknown` and defaults to `unknown`; a
code never authorizes retry. Retry requires verified effect certainty plus
explicit retry safety. `candidate_metric_labels` and
`candidate_metric_labels_from_error` allow only `code`, `category`, and
`operation`.

## Verification

```powershell
& D:/dev/R/bin/Rscript.exe language/r/tests/run_tests.R
& D:/dev/R/bin/Rscript.exe language/r/conformance/run.R
& D:/dev/R/bin/Rscript.exe language/r/api-snapshot.R --check
& D:/dev/R/bin/Rscript.exe language/r/api-snapshot.R --candidate --check
& D:/dev/R/bin/Rscript.exe language/r/tests/package_consumer.R
```

The named execution regressions live in
`language/r/tests/helpers/execution_tests.R` and run within
`language/r/tests/run_tests.R`. `language/r/tests/package_consumer.R` installs
the package into an isolated temporary library and runs allow plus Policy-deny
governance from the installed namespace.

## Remaining Gaps

Not claimed here: exporter-specific metrics emission, durable effects or an
effect ledger, execution-deadline integration, remote framework code handling,
secondary-error storage, full Go hook parity, live provider verification, and
external registry publication. R parallel tool execution uses
`parallel::mclapply` or a PSOCK cluster; caller tool closures must be
serializable to worker processes. The Go reference tests remain reference
evidence; the native R tests establish the R behavior.
