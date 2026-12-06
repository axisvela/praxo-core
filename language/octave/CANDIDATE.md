# Octave Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Octave acceptance of spec 0.3.0. The shared
`matlab-octave-core` implementation and the released `0.2.0` binding are
unchanged, `VERSION` remains `0.11.0`, and `SPEC_VERSION` remains `0.2.0`. Do
not publish this working tree as the existing release.

The candidate is confined to `language/octave/+praxo`. Put both the shared Core
and the Octave layer on the path; Octave merges the two `+praxo` folders.

## Opt In

```octave
addpath('<repo>/language/matlab-octave-core');
addpath('<repo>/language/octave');

model = @(request) struct('content', 'No tools are available.');
options = praxo.agent_options(model);
controls = praxo.execution_controls('toolScope', {}, 'allowWithoutPolicy', true);
agent = praxo.candidate_agent(options, controls);
result = praxo.candidate_run('Hello', agent);
disp(result.output);
```

For normal governed execution, provide `options.policy` and an explicit
`'toolScope', {'read_document'}`. Missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `praxo.candidate_run`
entry, before callbacks, Policy evaluation, event delivery, model calls or
tools. Assembly alone is not validation.

`'toolScope', {}` is valid and advertises and permits no tools. Omitted scope
and explicit empty scope are different: the omitted case is the default `[]`
control value, while an explicit scope is any cell array, including `{}`.
`allowWithoutPolicy` and `allowAllRegisteredTools` are independent explicit
opt-outs. Neither disables an existing Policy, approval, cancellation or
resource limit. `options.requirePolicy` still prevents a missing Policy even
with the Policy opt-out.

`'allowAllRegisteredTools', true` snapshots registered tool names when
`praxo.candidate_agent` assembles the run. Later tool registration does not
expand this agent's authority, even when the snapshot was empty. Mutating the
assembled agent's `options.tools` with a new name does not grant it. A scope and
the all-tools opt-out cannot be combined, and scope names must be nonempty
strings. An unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used.

## Compatibility And Freeze

`praxo.agent_run` remains the shipped compatibility path: missing Policy and an
empty `allowedTools` list are permissive and legacy error identities are
unchanged. Candidate controls do not infer scope from legacy `allowedTools`; a
nonempty legacy list only further restricts candidate scope.

Octave option structs are values, so `praxo.candidate_agent` stores a copy and
`praxo.candidate_run` validates and copies it again at entry. Mutating the
source options, or mutating the assembled agent's options between runs, cannot
change a run that is already in progress; later runs take a new configuration
copy and repeat validation. Models, tools, policies, gates, selectors,
redactors, callbacks and sinks remain caller-owned function handles whose
internal state is not deep-cloned or made thread-safe. That limitation prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`praxo.candidate_failure` is the candidate error seam:

- `praxo.candidate_failure('throw', code, category, operation, cause)` raises a
  classified candidate failure.
- `praxo.candidate_failure('at', operation, err)` classifies a native failure at
  its owning boundary and preserves an already-classified candidate identity.
- `praxo.candidate_failure('info', err)` returns
  `struct('code', ..., 'category', ..., 'operation', ..., 'cause', ...)` locally.
- `praxo.candidate_failure('project', err)` returns only `code`, `category` and
  `operation`.

Covered unclassified failures receive stable catalog codes at Policy evaluation
(`AGENT_POLICY_FAILED`), model generation and provider streaming
(`AGENT_MODEL_FAILED`), tool invocation (`TOOL_INVOCATION_FAILED`),
tool-result serialization (`TOOL_RESULT`), event-sink emission
(`SINK_DELIVERY_FAILED`) and stream-consumer delivery
(`STREAM_DELIVERY_FAILED`). Unsupported streaming has its own code,
`MODEL_OPERATION_UNSUPPORTED`, distinct from delivery failure. Native causes are
retained in a local in-process registry keyed by an opaque token, never in the
default projection. Native timeouts and arbitrary identifiers do not establish
deadline or cancellation identity.

A finite table of framework-owned `praxo:` identifiers keeps its code and
owning operation through wrapping; unknown or ambiguous identifiers fail closed
at their boundary. Projection never parses message text. Candidate `run.failed`
events use `praxo.candidate_failure('project', err)`, never raw exception
messages. Failure-reporting sink errors do not replace an existing primary
failure, and failure delivering `run.completed` does not emit an opposite
`run.failed` event. These are limited safeguards, not a full
outcome/effect-certainty protocol.

Streaming is candidate-specific: pass a callback as the third
`praxo.candidate_run` argument and provide `options.streamModel` as
`@(request, emit) response`. Without it, streaming rejects with
`MODEL_OPERATION_UNSUPPORTED`; an `emit` failure is `STREAM_DELIVERY_FAILED`
under `stream.deliver`; a provider failure is `AGENT_MODEL_FAILED` under
`model.stream`.

## Verification And Gaps

```powershell
$env:Path = "D:\dev\octave-11.3.0-w64\mingw64\bin;" + $env:Path
python language/octave/run-tests.py --octave octave-cli
python language/octave/api-snapshot.py --check
python language/octave/api-snapshot.py --check-candidate
```

The existing conformance command still runs exactly the declared 0.2.0 vector
groups. Candidate regressions run separately from `language/octave/tests/
test_candidate.m`; no new fixture groups or published release declarations are
implied. The candidate snapshot is `language/octave/api/candidate-0.12.0.txt`;
released snapshots are untouched. Regenerate through the existing generator:

```powershell
python language/octave/api-snapshot.py --candidate
```

Outstanding evidence includes a packaged-artifact consumer and complete 0.3.0
acceptance records. Outstanding behavior includes full batch tool result
observation, general middleware and lifecycle-hook execution, context-budget
compaction, atomic cancellation/commit ordering, execution-deadline evidence,
secondary-failure storage, remote-code handling, complete legacy and provider
adapter mappings, and separate execution/delivery/effect outcomes. No retries or
zero-effects guarantee can be inferred from any code, and default projection
alone does not establish metrics or exporter conformance.
