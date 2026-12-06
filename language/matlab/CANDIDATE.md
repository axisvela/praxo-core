# MATLAB/Octave Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not MATLAB or Octave acceptance of spec 0.3.0. The
MATLAB source version remains `0.11.0`, the shared wire contract remains
`SPEC_VERSION 0.2.0`, and the shipped conformance binding is unchanged. Do not
publish this working tree as the existing release.

Candidate functions live in `language/matlab/+praxo` and are loaded from the
same `praxo` package as the shared core. The released `api/0.11.0.txt` snapshot
is unchanged; the candidate snapshot is `api/candidate-0.12.0.txt`.

## Opt In

```matlab
addpath('language/matlab-octave-core');
addpath('language/matlab');

model = @(request) struct('content', 'No tools are available.');
options = praxo.candidate_options(model, 'allowNoPolicy', true, 'scope', {});
result = praxo.candidate_run(options, 'Hello');
disp(result.output);
```

For governed execution, provide a `policy` function handle and an explicit
`scope` list. A missing Policy rejects with `AGENT_POLICY_REQUIRED`; an omitted
`scope` rejects with `AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every
`candidate_run` entry, before model, Policy, callbacks, event delivery or tools.
Construction alone is not validation.

```matlab
options = praxo.candidate_options(model, ...
    'policy', @(action) struct('allowed', true, 'reason', 'ok'), ...
    'scope', {'read_document'});
```

`scope` may be `{}` or `[]` to advertise and permit no tools, including when
`requireToolScope` is set. An omitted `scope` is distinct from an explicit empty
one. `allowNoPolicy` and `allowAllTools` are independent explicit opt-outs.
Neither disables an existing Policy, approval, selector, cancellation or call
limit. `requirePolicy` still prevents a missing Policy even with the Policy
opt-out, and `requireToolScope` still prevents an omitted scope even with the
all-tools opt-out.

`praxo.candidate_options(model, 'allowAllTools', true, 'tools', tools)` snapshots
registry names when the options are assembled. Later registrations do not expand
that run's authority, even when the snapshot was empty. Build new options to
refresh the snapshot. A scope and the all-tools opt-out cannot be combined.
Scope names must be nonempty strings; an unregistered but explicitly scoped name
fails lookup with `TOOL_NOT_FOUND` when requested. This is a name snapshot, not a
permanent binding to tool object identities.

`praxo.candidate_all_registered_tools(options)` stores the current registry names
as an explicit scope snapshot.

## Compatibility And Freeze

`praxo.agent_run` with `praxo.agent_options` remains the shipped permissive path:
missing Policy and an empty `allowedTools` list stay permissive, and existing
error identities and `requirePolicy`/`requireToolScope` behavior are unchanged.
Adopting `candidate_run` is explicit and can introduce earlier rejections.

At candidate run entry, the effective option record, resolved scope names,
registry membership and specs, budgets, StructuredOutput configuration, approval
handlers, sink, streaming and cancellation handles are copied. MATLAB struct
value semantics mean mutating the source options during a run cannot swap these
references, widen scope, replace registry entries, or change the copied budgets.
`candidate_runner` revalidates on each invocation; pass a function handle
provider when the source options must be re-read per call.

Models, tools, policies, callbacks and sinks remain caller-owned service objects.
Their internal mutable state is not deep-cloned or made thread-safe; these
dependencies must enforce their own invariants. This limitation prevents claiming
complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

Validation failures throw an error whose identifier encodes the stable code and
owning operation, for example
`praxo:candidate:AGENT_POLICY_REQUIRED:run_validate`, where the trailing
operation segment replaces dots with underscores to stay a valid MATLAB error
identifier. Execution failures return a
result whose `failure` field contains `code`, `category`, `operation` and a local
`cause`. `praxo.candidate_project` returns only the allowlisted
`code`/`category`/`operation` projection; `run.failed` events use that projection,
never raw messages or causes.

The classifier uses a finite boundary table. Trusted framework error identities
such as `praxo:AGENT_CANCELLED` are preserved through wrapping; arbitrary message
text or unrelated user properties do not establish cancellation, deadline or
other identity. Native causes remain available in `result.failure.cause` locally.
Unsupported candidate streaming (`onDelta` without `streamingModel`) maps to
`MODEL_OPERATION_UNSUPPORTED` at `model.stream`, distinct from a
`STREAM_DELIVERY_FAILED` consumer callback at `stream.deliver`.

Event sink delivery failures map to `SINK_DELIVERY_FAILED`. A reporting failure
after a primary execution failure does not replace the primary failure, and a
failure delivering `run.completed` does not emit an opposite `run.failed` event.
These are limited safeguards, not an execution outcome/effect-certainty protocol.
Tool-call events and messages can still contain arguments under the existing
event contract; this change is not a blanket redaction of every event or adapter
exporter.

## Verification And Gaps

```powershell
& D:/dev/octave-11.3.0-w64/mingw64/bin/octave-cli.exe `
    --quiet --no-history --no-init-file --no-site-file `
    --path language/matlab-octave-core --path language/matlab `
    --path language/matlab/tests --eval candidate_tests
```

```powershell
python language/matlab/run-tests.py
python language/matlab/api-snapshot.py --check
python language/matlab/api-snapshot.py --candidate --check
```

The existing conformance run still executes the declared 0.2.0 vector groups.
Candidate regressions run separately and do not add fixture groups or release
declarations. Regenerate the candidate snapshot with
`python language/matlab/api-snapshot.py --candidate`.

MATLAB runtime verification remains pending; shared-runtime verification uses GNU
Octave 11.3.0 on Windows. Outstanding evidence includes final packaged-artifact
consumers and complete 0.3.0 acceptance records. Outstanding behavior includes
final authorized history reconciliation, stream model-middleware ordering, full
batch result observation, atomic cancellation/commit ordering, secondary-failure
storage, uniform middleware and hook propagation, complete legacy and adapter
mappings, and separate execution/delivery/effect outcomes. No retries or
zero-effects guarantee can be inferred from any code. Default error projection
alone does not establish metrics or exporter conformance or full ERR/OBS
acceptance.
