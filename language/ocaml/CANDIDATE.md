# OCaml Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not OCaml acceptance of spec 0.3.0. The package
version remains 0.13.0 and the shipped conformance binding remains 0.2.0. Do not
publish this working tree as the existing release or overwrite released API
snapshots.

## Opt In

```ocaml
let model = Praxo_core.static_model "No tools are available." in
let candidate = Praxo_candidate.options model in
let candidate = { candidate with
  scope = Some [];
  allow_no_policy = true;
} in
let result =
  Praxo_candidate.run candidate
    (Praxo_core.session_make "example" []) "Hello" in
print_endline result.Praxo_core.result_output
```

The candidate surface is the separate `Praxo_candidate` module, included in the
built library and metadata but not re-exported through `Praxo_core`. The released
`Praxo_core` interface and `spec_version` are unchanged.

For normal governed execution, provide `base.agent_policy` (or
`base.agent_action_policy`) and an explicit `scope = Some ["read_document"]`. A
missing Policy rejects with `AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every `run` and `run_stream`
entry, before event sinks, model calls, Policy evaluation or tools. Construction
alone is not validation.

The required typed `base.agent_model` is unchanged; no nullable-model API or
missing-model classification is introduced.

## Governance Semantics

- `scope = Some []` is valid and advertises and permits no tools, including when
  `base.agent_require_tool_scope` is set. A requested tool rejects with
  `AGENT_TOOL_NOT_ALLOWED` before effect.
- `allow_no_policy` and `allow_all_tools` are independent explicit opt-outs.
  Neither disables an existing Policy, approval, selector, cancellation or
  resource limit. `base.agent_require_policy` still rejects a missing Policy even
  with the Policy opt-out, and `base.agent_require_tool_scope` still rejects an
  omitted scope even with the tool-scope opt-out.
- A scope and `allow_all_tools` cannot be combined; the conflict rejects with
  `AGENT_INVALID_OPTIONS`. Scope names must be nonempty strings.
- `Praxo_candidate.all_registered_tools` snapshots the current registry names into
  an explicit scope at assembly. Later registration does not expand the assembled
  candidate's authority, even when the snapshot was empty; build another
  candidate to refresh it. `allow_all_tools` without an explicit scope snapshots
  the candidate's own tool list at run entry. An unregistered but explicitly
  scoped name still fails lookup with `TOOL_NOT_FOUND` when used.

## Configuration Freeze

At candidate run entry the effective option record, tool bindings, advertised
specs, call limits and structured-output configuration are copied. The model,
Policy, event sink, delta callback and approval callbacks are selected before the
loop, so mutating source records or registry references during a run cannot swap
them, widen scope or change the copied budgets. Each later run takes a new
configuration copy and repeats validation.

Call limits are copied with fresh counters. Structured-output schema data is
immutable; the repairer callback reference is selected at entry. Models, tools,
Policies, callbacks and sinks remain caller-owned service objects; their internal
mutable state is not deep-cloned or made thread-safe. That limitation prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`Praxo_candidate.Execution_failure` is a candidate-only exception carrying
`failure_code`, `failure_category`, `failure_operation` and the local native
`failure_cause`. It is not a `Praxo_core.Core_error`; candidate consumers catch
both or use the candidate entry points.

`Praxo_candidate.Boundary` is the finite classification table. `classify`
preserves trusted framework `Core_error` identity and owns otherwise unknown
native failures at the requested operation. `at` and `call` wrap at a boundary
without replacing an existing candidate failure. `project` exposes only
`code`, `category` and `operation`, and fails closed to `EXECUTION_INTERNAL` for
unknown or ambiguous codes. Multi-operation codes require explicit operation
context and are not guessed from message text.

Candidate `run.failed` events use the projection, never raw exception messages
or causes. A reporting sink failure does not replace an existing primary failure.
Failure delivering `run.completed` does not emit an opposite `run.failed` event.
Unsupported streaming (`MODEL_OPERATION_UNSUPPORTED`) is distinct from provider
stream failure (`AGENT_MODEL_FAILED`, operation `model.stream`) and downstream
delivery failure (`STREAM_DELIVERY_FAILED`, operation `stream.deliver`). Native
timeouts and arbitrary exception properties or message text do not establish
deadline or cancellation identity.

## Verification And Gaps

```powershell
$env:OCAMLLIB = "D:\dev\dkml\desktop\bc\lib\ocaml"
$env:OCAMLC = "D:\dev\dkml\usr\bin\ocamlc-real.exe"
$env:PATH = "D:\dev\dkml\usr\bin;" + $env:PATH
python language/ocaml/run-tests.py
python language/ocaml/api-snapshot.py --check
```

The candidate regressions run inside the existing native suite through
`tests/praxo_tests.ml`; the released eleven vector groups and the released API
snapshot are unchanged. The default `api-snapshot.py --check` still verifies the
untouched released snapshot; candidate modules live outside that snapshot. No
new vector groups, release bindings or published declarations are implied.

Candidate tests cover GOV-01 missing Policy before access; GOV-02 omitted versus
explicit empty scope; GOV-03 assembly-time name snapshot; GOV-04 per-entry
validation and configuration copying; and GOV-05 independent opt-outs, policy
denial and retained safety checks. ERR-01/02 coverage exercises stable boundary
classification independent of message text, native cause retention, trusted
identity, spoof rejection, allowlisted failure-event projection, reporting-failure
precedence, completion-delivery safeguards, unsupported streaming and stream
delivery classification. This is implementation evidence only, not requirement
acceptance or final-artifact consumer evidence.

EXEC-01 through EXEC-06, ERR-03, OBS-01, SPEC-01, full exporter privacy,
execution deadline and cancellation integration, remote-code handling,
secondary-error storage, complete legacy and adapter mappings, middleware/hook
propagation parity, and final-artifact consumers remain incomplete or
unverified. No retries or zero-effects guarantee can be inferred from any code.
