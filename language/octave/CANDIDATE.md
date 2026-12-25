# Octave Execution Contract 0.4.0

Octave package `0.22.0` is bound to active `SPEC_VERSION` `0.4.0` and reports
`sdk_version` `0.22.0` and `spec_version` `0.4.0`. The Octave layer is placed
over the shared `matlab-octave-core` runtime, which exposes the `0.4.0` public
governance, portable configuration/MCP, and governed delegation entry points.
`praxo.agent_run` remains the shipped permissive compatibility path; the
governed surface is `praxo.candidate_agent` and `praxo.candidate_run`. The
experimental `0.3.0` portable-configuration loader remains `0.3.0`-only.

The released layer is confined to `language/octave/+praxo`. Put both the shared
Core and the Octave layer on the path; Octave merges the two `+praxo` folders.

## Governed Entry

```octave
addpath('<repo>/language/octave');
addpath('<repo>/language/matlab-octave-core');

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
with the Policy opt-out, and `options.requireToolScope` keeps the all-registered
opt-out from standing in for an explicit scope.

`praxo.candidate_agent` snapshots registered tool names and binds authorized
names to the tool instances present in `options.tools` when the agent is
assembled. Later tool registration does not expand this agent's authority, even
when the snapshot was empty, and replacing a same-name tool entry does not
change the advertised spec or invoked instance. Mutating the assembled agent's
`options.tools` with a new name does not grant it. A scope and the all-tools
opt-out cannot be combined, and scope names must be nonempty strings. An
unregistered but explicitly scoped name still fails lookup with `TOOL_NOT_FOUND`
when used. Advertised registry specs are sorted by tool name.

## Execution Semantics

- `options.middleware` is a cell array of structs with optional `beforeRun`,
  `afterRun`, and `beforeTool` function handles. A `beforeTool` handler receives
  a call and returns the effective call; it may set `skip` and `result` to
  provide a synthetic outcome. The final authorized call rewrites the recorded
  assistant tool calls and the tool-result id, and the original proposal is not
  mutated.
- `options.modelMiddleware` is an ordered cell array of factories. Each factory
  receives the next model call and returns a wrapper `@(request) response`. The
  declared order is composed around one base call and applies to both
  non-streaming and `options.streamModel` streaming calls.
- `options.onToolResult` is called as `@(call, value, error)` for every started
  batch outcome, including an outcome after an earlier failure. The first tool
  failure stays primary after all started outcomes are observed.
- `options.cancellation` is a predicate checked before the run, each step,
  before completion commit, and again after `afterRun` callbacks. Pre-commit
  cancellation produces one `run.failed` terminal event. Once `run.completed`
  delivery is attempted, cancellation does not rewrite the outcome.
- Completion delivery failure reports `SINK_DELIVERY_FAILED` without rollback
  and without emitting an opposite `run.failed`. The first primary execution
  error survives secondary cleanup and reporting failures.

## Errors, Effects, And Metrics

`praxo.candidate_failure` is the error seam:

- `praxo.candidate_failure('throw', code, category, operation, cause)` raises a
  classified candidate failure.
- `praxo.candidate_failure('at', operation, err)` classifies a native failure at
  its owning boundary and preserves an already-classified candidate identity.
- `praxo.candidate_failure('info', err)` returns
  `struct('code', ..., 'category', ..., 'operation', ..., 'cause', ...)` locally.
- `praxo.candidate_failure('project', err)` returns only `code`, `category` and
  `operation`.

Native causes are retained in a local in-process registry keyed by an opaque
token, never in the default projection. Projection never parses message text.

`praxo.candidate_effects`, `praxo.candidate_outcome`,
`praxo.candidate_execution_outcome`, `praxo.candidate_effect_certainty`, and
`praxo.candidate_execution_states` expose effect certainty as `committed`,
`no-effect`, or `unknown`. Certainty defaults to `unknown`; cancellation,
deadline, and timeout never imply zero effects, and no code authorizes retry.
Retry requires verified effect certainty plus explicit retry safety.

`praxo.candidate_metric_fields`, `praxo.candidate_metric_labels`,
`praxo.candidate_metric_labels_from_error`, and `praxo.candidate_catalog`
accept only `code`, `category`, and `operation`. Correlation ids, messages, tool
names, URLs, arguments, and causes are rejected. No metrics exporter emission is
claimed.

Streaming is specified by `options.streamModel` as `@(request, emit) response`.
Without it, streaming rejects with `MODEL_OPERATION_UNSUPPORTED`; an `emit`
failure is `STREAM_DELIVERY_FAILED` under `stream.deliver`; a provider failure
is `AGENT_MODEL_FAILED` under `model.stream`. Streaming composes the same
`modelMiddleware` ordering as non-streaming calls.

## Compatibility And Freeze

`praxo.agent_run` remains the shipped compatibility path: missing Policy and an
empty `allowedTools` list are permissive and legacy error identities are
unchanged. Candidate controls do not infer scope from legacy `allowedTools`; a
nonempty legacy list only further restricts candidate scope.

Octave option structs are values, so `praxo.candidate_agent` stores a copy and
`praxo.candidate_run` validates and copies it again at entry. Mutating the
source options, or mutating the assembled agent's options between runs, cannot
change a run that is already in progress; later runs take a new configuration
copy and repeat validation while retaining the assembly tool-instance binding
snapshot. Models, tools, policies, gates, selectors,
redactors, middleware, callbacks, observers and sinks remain caller-owned
function handles whose internal state is not deep-cloned or made thread-safe.
That limitation keeps GOV-04 `partial` rather than claiming a general immutable
runtime.

## Verification And Gaps

```powershell
$env:Path = "D:\dev\octave-11.3.0-w64\mingw64\bin;" + $env:Path
python language/octave/run-tests.py --octave octave-cli
python language/octave/api-snapshot.py --check
python language/octave/api-snapshot.py --check-candidate
python language/octave/consumer-test.py
```

`language/octave/tests/test_candidate.m` includes the named native tests
`test_exec01_effective_call_history`, `test_exec02_model_middleware_order`,
`test_exec03_batch_outcome_observation`,
`test_exec04_cancellation_commit_ordering`,
`test_exec05_primary_error_precedence`,
`test_exec06_completion_delivery_failure`, `test_err03_effect_certainty`, and
`test_obs01_metric_labels`. The released snapshot is
`language/octave/api/0.12.0.txt`; the candidate snapshot remains coherent at
`language/octave/api/candidate-0.12.0.txt`.

Honest gaps remain partial or n/a rather than accepted: exporter-specific
metrics emission, durable effects or an effect ledger, execution-deadline
integration, remote framework code handling, secondary-error storage, complete
legacy and provider adapter mappings, live provider verification, and external
registry publication. No retries or zero-effects guarantee can be inferred from
any code.
