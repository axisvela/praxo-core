# MATLAB/Octave Governed Execution

The governed surface is bound to active `SPEC_VERSION` 0.4.0 at staged source
version `0.22.0` (`matlab/v0.22.0`). In addition to the existing `candidate_*`
symbols, the shared Core exposes `contract04_governance`, `config04_validate`,
`config04_validate_file`, `config04_load`, `delegation04_limits`,
`delegation04_root`, `delegation04_manager`, and `delegation04_trace`. The
experimental legacy portable-configuration loader remains `0.3.0`-only and
rejects `0.4.0` documents. Runtime verification uses GNU Octave 11.3.0; native
MATLAB execution remains unverified. The published source release remains on
the prior tag and File Exchange remains on its prior published version until the
staged source release is published.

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
registry names and binds those names to the tool instances present when the
options are assembled. Later registrations do not expand that run's authority,
even when the snapshot was empty, and replacing a same-name tool entry does not
change the advertised spec or invoked instance. Build new options to refresh the
snapshot. A scope and the all-tools opt-out cannot be combined. Scope names must
be nonempty strings; an unregistered but explicitly scoped name fails lookup
with `TOOL_NOT_FOUND` when requested. Advertised registry specs are sorted by
tool name.

`praxo.candidate_all_registered_tools(options)` stores the current registry names
and tool instances as an explicit scope snapshot.

## Execution Behavior

Tool middleware (`toolMiddleware`, a cell of `call = middleware(call)` wrappers)
and approval edits rewrite the recorded assistant tool calls to the final
authorized name, id and arguments, and tool results pair by the effective id
(EXEC-01). Model middleware (`modelMiddleware`, ordered wrappers that receive the
next handler and return a request handler) wraps the same base handler for
streaming and non-streaming calls (EXEC-02).

Every started tool in a batch executes and is reported through `onToolResult`
even after an earlier failure, while the first tool error stays primary (EXEC-03,
EXEC-05). Cancellation is checked before model calls and before completion;
accepted pre-commit cancellation emits only `run.failed`, a committed completion
emits only `run.completed`, and exactly one terminal event is produced (EXEC-04).
A failure delivering `run.completed` is reported as `SINK_DELIVERY_FAILED` and
emits no opposite `run.failed` (EXEC-06).

`praxo.candidate_outcome(value, evidence)` exposes `state`, `reason`,
`effectCertainty` in `committed`, `no-effect` or `unknown`, and
`retryAuthorized`. Certainty defaults to `unknown` for failures and never follows
from a code; it changes only from explicit evidence, and retry is never
authorized by a code alone (ERR-03). `praxo.candidate_metric_labels(value)` allows
only `code`, `category` and `operation`; correlation ids, messages, tool names,
URLs, arguments and causes are not labels (OBS-01).

## Compatibility And Freeze

`praxo.agent_run` with `praxo.agent_options` remains the shipped permissive path:
missing Policy and an empty `allowedTools` list stay permissive, and existing
error identities and `requirePolicy`/`requireToolScope` behavior are unchanged.
Adopting `candidate_run` is explicit and can introduce earlier rejections.

At candidate run entry, the effective option record, resolved scope names,
assembly tool-instance snapshot, registry membership and specs, budgets,
StructuredOutput configuration, approval handlers, sink, streaming, middleware,
observer, cleanup and cancellation handles are copied. MATLAB struct value semantics mean mutating the source options during
a run cannot swap these references, widen scope, replace registry entries, or
change the copied budgets. `candidate_runner` revalidates on each invocation;
pass a function handle provider when the source options must be re-read per call.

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
python language/matlab/run-tests.py `
    --octave D:/dev/octave-11.3.0-w64/mingw64/bin/octave-cli.exe
python language/matlab/api-snapshot.py --check
python language/matlab/api-snapshot.py --candidate --check
python language/matlab/tests/package_consumer.py `
    --octave D:/dev/octave-11.3.0-w64/mingw64/bin/octave-cli.exe
```

The conformance run still executes the declared eleven vector groups. Named
candidate regressions cover GOV-01 through GOV-05, ERR-01/02, EXEC-01 through
EXEC-06, ERR-03 and OBS-01. Regenerate the released snapshot with
`python language/matlab/api-snapshot.py` and the candidate snapshot with
`python language/matlab/api-snapshot.py --candidate`.

MATLAB runtime verification remains pending; shared-runtime verification uses GNU
Octave 11.3.0 on Windows. `tests/package_consumer.py` builds a ZIP of the merged
`+praxo` package, extracts it to a clean directory, and runs governance allow and
Policy-deny against the extracted package with no checkout load path under GNU
Octave. The MATLAB `.mltbx` install artifact remains unverified because MATLAB is
not installed. Other documented gaps stay partial: full exporter privacy for
arbitrary application sinks, execution-deadline integration, remote framework
code handling, secondary-error storage beyond the first cleanup result, and
external registry publication. No retries or zero-effects guarantee can be
inferred from any code.
