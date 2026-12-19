# V Execution Contract 0.3.0

The `candidate` module is the released governed execution path for praxo-core
(praxocore) V `0.11.0`, bound to released `SPEC_VERSION` `0.3.0`. It is part of
the `0.11.0` API snapshot. The `praxo` module keeps the permissive compatibility
entry point; the governed path adds required controls, execution-contract
behavior and bounded classification without changing the legacy default.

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
`require_policy` still rejects a missing Policy even with the Policy opt-out, and
`require_tool_scope` still rejects an omitted explicit scope even with the
all-tools opt-out.
`allow_all_tools` with an explicit scope is rejected with `AGENT_INVALID_OPTIONS`;
scope names must be nonempty strings.

## Governance Behavior

`candidate.assemble_candidate` snapshots all-registered tool names and tool
references when the candidate is assembled. Later registration does not expand
that candidate's authority, even when the snapshot was empty. Build another
candidate to refresh the snapshot. Explicit scope names are snapshotted the same
way; an unregistered but explicitly scoped name still fails lookup with
`TOOL_NOT_FOUND` when used. Governed tool specs are ordered by tool name. The
`praxo` tool and model structs are caller-owned mutable references, so the
snapshot pins references rather than deep-cloning their internals.

Each `run` revalidates the controls and required Policy/scope, then builds an
effective option copy with the pinned tools, copied tool names, copied
`interrupt_on`, and wrapped model/sink references. Mutating the source options
after assembly cannot swap the assembled model or widen scope; later runs take a
new effective copy. Models, tools, policies and sinks remain caller-owned service
objects whose internal mutable state is not deep-cloned or made thread-safe, so
complete GOV-04 acceptance or a general immutable runtime is not claimed.

## Execution Contract Behavior

- EXEC-01: recorded assistant tool calls and tool-result ids are rewritten to the
  final authorized name/id/arguments after tool middleware replacement, HITL edit
  and HITL respond. The original proposal is not mutated.
- EXEC-02: `candidate.model_middleware` declares ordered wrappers; streaming and
  non-streaming calls compose and run the same declared ordering around one base
  model call.
- EXEC-03: `candidate.on_tool_result` observes every started batch outcome,
  including outcomes after an earlier failure; the first error stays primary.
- EXEC-04: `candidate.cancellation` is checked before commit. An accepted
  pre-commit cancellation returns `AGENT_CANCELLED` with exactly one terminal
  event; a committed completion is not overwritten.
- EXEC-05: the first primary tool error survives secondary `after_run` cleanup and
  `run.failed` reporting failures.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` without
  rollback or an opposite `run.failed` event.
- ERR-03: `candidate.effects` and `candidate.outcome` keep execution state,
  reason code and effect certainty independent. Certainty is `committed`,
  `no-effect` or `unknown`, comes only from explicit evidence, and a code never
  authorizes retry.
- OBS-01: `candidate.metric_labels` accepts only `code`, `category` and
  `operation` and rejects run/session identifiers, messages, tool names, URLs,
  arguments and causes.

Tools may provide `invoke_result` to return a fallible result; the agent records
`TOOL_INVOCATION_FAILED` at `tool.invoke` and continues observing the rest of the
started batch.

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
original error instance.

## Verification And Gaps

```powershell
v -path "@vlib" -o build/praxo-v-tests language/v/tests/run.v
./build/praxo-v-tests
v -path "@vlib" -o build/praxo-v-conformance language/v/conformance/run.v
./build/praxo-v-conformance
# optional KELIVELA adapter build
v -d kelivela -path "@vlib|<kelivela-open>/sdk/v" -o build/praxo-v-kelivela language/v/conformance/run.v
python language/v/api-snapshot.py --check
python language/v/packaged-consumer.py
```

The released conformance command runs the eleven `SPEC_VERSION` `0.3.0` fixture
groups. Named native regressions for EXEC-01 through EXEC-06, ERR-03 and OBS-01
run inside the native test executable.

Remaining gaps stay `partial` or `n/a` rather than accepted: full exporter
privacy for arbitrary application sinks, durable effects or an effect ledger,
execution-deadline integration, remote framework code handling, secondary-error
storage, full Go hook parity, live provider verification, and external registry
publication. No retries or zero-effects guarantee can be inferred from any code.
