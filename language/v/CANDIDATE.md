# V Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not V acceptance of spec 0.3.0. The `praxo` module
stays at the released 0.10.0 surface, `VERSION` remains `0.10.0`, the published
API snapshot `api/0.10.0.txt` is unchanged, and the conformance binding keeps
`SPEC_VERSION` `0.2.0`. The candidate lives in a separate V module so the shipped
`praxo` API and permissive default are untouched.

## Opt In

```v
import candidate
import praxo

model := praxo.static_model('No tools are available.')
base := praxo.agent_options(model)
controls := candidate.candidate_controls([]string{}, true, false)
governed := candidate.assemble_candidate(base, controls)!
result := governed.run(praxo.session('example', []praxo.Message{}), 'Hello')!
println(result.output)
```

For normal governed execution, provide `base.policy` or `base.policy_action` and
an explicit `candidate_controls(['read_document'], false, false)` scope. A missing
Policy returns `AGENT_POLICY_REQUIRED`; an omitted scope (`none`) returns
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `Candidate.run` entry before
middleware, Policy, event sinks, model calls or tools. Assembly alone snapshots
names but does not enforce required controls.

`[]string{}` is a valid explicit scope and advertises and permits no tools.
`allow_no_policy` and `allow_all_tools` are independent explicit opt-outs. Neither
disables an existing Policy, approval, selector, cancellation or resource limit.
`require_policy` still rejects a missing Policy even with the Policy opt-out.
`allow_all_tools` with an explicit scope is rejected with `AGENT_INVALID_OPTIONS`;
scope names must be nonempty strings.

## Governance Behavior

`candidate.assemble_candidate` snapshots all-registered tool names and tool
references when the candidate is assembled. Later registration does not expand
that candidate's authority, even when the snapshot was empty. Build another
candidate to refresh the snapshot. Explicit scope names are snapshotted the same
way; an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. The `praxo` tool and model structs are caller-owned
mutable references, so the snapshot pins references rather than deep-cloning
their internals.

Each `run` revalidates the controls and required Policy/scope, then builds an
effective option copy with the pinned tools, copied tool names, copied
`interrupt_on`, and wrapped model/sink references. Mutating the source options
after assembly cannot swap the assembled model or widen scope; later runs take a
new effective copy. Models, tools, policies and sinks remain caller-owned service
objects whose internal mutable state is not deep-cloned or made thread-safe, so
complete GOV-04 acceptance or a general immutable runtime is not claimed.

## Candidate Errors

`CandidateError` is a plain classification record with `praxo_code`, `category`,
`operation`, `message`, and an optional local `CandidateCause` holding the native
cause code/message. `projection()` exposes only `code`, `category` and
`operation`. `candidate.candidate_failure(boundary, cause)` uses a finite boundary
table and rejects unknown labels. `candidate.candidate_classify(err, operation)`
classifies generic V errors at their owning boundary, and
`candidate.candidate_project(err)` returns the allowlisted projection.

Covered unclassified failures receive stable catalog codes at model generation,
provider streaming, Policy evaluation, event-sink emission and stream-consumer
delivery. Trusted framework codes are preserved; multi-operation codes require
explicit operation context and are not guessed from message text. Unsupported
streaming returns `MODEL_OPERATION_UNSUPPORTED` at `model.stream`, distinct from
`STREAM_DELIVERY_FAILED` at `stream.deliver`.

Candidate `run.failed` events are rewritten to the projection, never raw
exception messages. Failure-reporting sink errors do not replace an existing
primary failure. Failure delivering `run.completed` returns
`SINK_DELIVERY_FAILED` without emitting an opposite `run.failed` event.

V reports errors as sequential values rather than a native cause object chain, so
the candidate retains the native cause code and message locally instead of the
original error instance. Tool invocation callbacks in this SDK return a plain
JSON value and cannot raise, and the shared `Sink` swallows child errors for
filter/multi sinks; those boundaries are represented in the classification table
but are not fully exercised at runtime.

## Verification And Gaps

```powershell
v -path "@vlib|<kelivela-open>/sdk/v" -o build/praxo-v-tests language/v/tests/run.v
./build/praxo-v-tests
v -path "@vlib|<kelivela-open>/sdk/v" -o build/praxo-v-conformance language/v/conformance/run.v
./build/praxo-v-conformance
python language/v/api-snapshot.py --check
```

The released conformance command still runs exactly eleven 0.2.0 fixture groups.
Candidate regressions run inside the native test executable; no new fixture
groups, released snapshots or version declarations are implied. Outstanding
evidence includes packaged-artifact consumers and complete 0.3.0 acceptance
records. Outstanding behavior includes final authorized history reconciliation,
stream model-middleware ordering, full batch result observation, atomic
cancellation/commit ordering, runtime middleware/hook classification, and
separate execution/delivery/effect outcomes. No retries or zero-effects guarantee
can be inferred from any code, and projection alone does not establish
metrics/exporter conformance.
