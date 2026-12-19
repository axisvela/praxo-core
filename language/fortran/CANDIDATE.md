# Fortran Execution Candidate

Superseded by the `0.15.0` release. The released execution contract 0.3.0 entry
is `execution_run` in `praxo_execution_run`; its primitives live in
`praxo_execution`, and both are part of the released `api/0.15.0.txt` snapshot.
This file documents the earlier opt-in `praxo_candidate` runner, which remains
available but is outside the released declaration inventory. `VERSION` is now
0.15.0 and the released contract is `SPEC_VERSION` 0.3.0.

The candidate surface lives in `src/praxo_candidate.f90` and
`src/praxo_candidate_errors.f90`. `api-snapshot.py --candidate` produces
`api/candidate-0.15.0.txt`; the default API check includes the classification
module and excludes only `praxo_candidate.f90`.

## Opt In

```fortran
use praxo_types
use praxo_interfaces
use praxo_agent
use praxo_candidate
use praxo_candidate_errors

type(candidate_options) :: options
type(candidate_runner) :: runner
type(candidate_failure) :: failure
type(session) :: state
type(run_result) :: result

options%base%provider => model
options%base%gate => policy
options%allow_all_tools = .true.
options%base%tools => registry
call runner%init(options)
call runner%run(state, 'Hello', 'run-1', result, failure)
if (failure%failed()) then
  print '(a)', candidate_projection(failure)
end if
```

For governed execution, provide `options%base%gate` and either an explicit
`options%scope` with `options%scope_provided = .true.` or
`options%allow_all_tools = .true.` with `options%base%tools`. A missing Policy
rejects with `AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `candidate_run`,
`candidate_runner%run` entry, before middleware, Policy, event emission, model
calls or tools.

An explicit empty `options%scope` is valid and permits zero tools, including when
`options%base%require_tool_scope` is set. A requested tool is still denied with
`AGENT_TOOL_NOT_ALLOWED`. `allow_no_policy` and `allow_all_tools` are independent
explicit opt-outs. Neither disables an existing Policy, approval, selector,
cancellation or resource limit; `options%base%require_policy` still rejects a
missing Policy even with the Policy opt-out. A scope and the all-tools opt-out
cannot be combined.

`candidate_runner%init` snapshots registry names when `allow_all_tools` is set at
assembly, without invoking tool implementations. It also snapshots the registry
tool entries at assembly so later same-name replacement cannot change advertised
tool specs or the invoked tool instance, and later registration does not widen
that runner's authority, even if the snapshot was empty. A new runner observes
new registrations. `candidate_options%all_registered_tools()` performs the
explicit name snapshot and marks the scope provided. A nonempty legacy
`allowed_tools` list only further restricts candidate scope.

## Compatibility And Freeze

`run_agent` and `agent_options` keep the shipped permissive behavior: missing
Policy and an unallocated `allowed_tools` remain permissive. The candidate adds a
separate entry and copies the effective `agent_options` record at each entry.
Allocatable scope, prompt, interrupt names and other value components are copied;
provider, registry, Policy, sink and middleware references are pinned to the
copied record. Mutating the source options after runner assembly or between runs
cannot swap those references or widen the copied scope. Later runs take a new
copy and repeat validation.

Models, tools, Policies, middleware, handlers and sinks remain caller-owned
service objects. Their internal mutable state is not deep-cloned or made
thread-safe. They must enforce their own invariants; this prevents claiming
complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`candidate_failure` retains the original classification input locally in `cause`
and exposes `code`, `category` and `operation`. `candidate_boundary` maps a
finite boundary vocabulary to a stable catalog classification.
`candidate_classify` preserves known catalog code identity, requires explicit
operation context for multi-operation codes, and classifies otherwise
unclassified failures at their immediate owning boundary. Unknown boundaries and
multi-operation codes without usable operation context fall back to
`EXECUTION_INTERNAL` and report `.false.`.

`candidate_projection` emits only `code`, `category` and `operation`.
`candidate_run_failed_event` builds a `run.failed` event whose arguments are that
allowlist projection; it never contains the local cause, messages, arguments,
credentials or provider bodies. The candidate model wrapper classifies
`model.generate` failures and provider `model.stream` failures, keeps the native
`TEST_MODEL_FAILURE`-style code locally, and preserves known framework codes.

Unsupported streaming, provider stream failure and consumer delivery failure
remain distinct classes: `MODEL_OPERATION_UNSUPPORTED`, `MODEL_STREAM` and
`STREAM_DELIVERY_FAILED`. Native timeout strings and arbitrary code strings do
not establish a deadline or cancellation identity.

## Limits And Gaps

- `sdk_error` carries only a code string and has no trusted native type or cause
  chain. A provider, tool or callback that sets a known catalog code is treated
  as that code; arbitrary properties cannot be distinguished from trusted
  identities. The local `cause` is a bounded code string, not a preserved native
  exception chain.
- Policy callbacks return a decision with no error channel, event sinks cannot
  raise, and registry tool entries are private. Tool invocation/result, sink
  emission, middleware and hook failures are available through
  `candidate_classify` for callers that own those boundaries, but the current
  runtime loop cannot raise them directly.
- The legacy agent loop advertises every registered tool spec to the model.
  Candidate scope and all-registered snapshots gate authorization but do not
  filter the advertised spec list because `agent_options%tools` is a concrete
  `registry` pointer with no tool getter. Explicit empty scope still invokes no
  tools; it does not suppress the model-side spec advertisement.
- The model type always supplies a default streaming path, so an unsupported
  streaming condition is not represented at runtime. The classifier still keeps
  `MODEL_OPERATION_UNSUPPORTED` distinct from provider and delivery failures.
- No execution deadline, native cancellation mapping, full EXEC-01 through
  EXEC-06 behavior, secondary-failure storage, uniform middleware/hook/error
  propagation, complete legacy/adapter mappings, metrics/exporter privacy, or
  packaged-artifact consumer evidence is added. No code authorizes retries or
  proves zero effects.

These limits mean this is implementation and native-test evidence toward spec
0.3.0, not requirement acceptance.

## Verification

```powershell
python language/fortran/run-tests.py
python language/fortran/api-snapshot.py --check
python language/fortran/api-snapshot.py --check --candidate
```

`tests/candidate.f90` is compiled and run by `run-tests.py` as
`candidate-tests`. It covers GOV-01 missing Policy and independent opt-outs,
GOV-02 omitted versus explicit empty scope, GOV-03 assembly-time name snapshots,
GOV-04 entry revalidation and effective-configuration freeze, GOV-05 independent
opt-outs, trusted identity preservation, multi-operation context rejection,
cause-local projection, run.failed projection, model/provider-stream
classification, distinct unsupported/provider/delivery errors, and the unchanged
legacy `run_agent` permissive default. The eleven 0.2.0 conformance groups,
released API snapshot, `SPEC_VERSION`, and Go package are unchanged.
