# OCaml Execution Contract 0.3.0

This is the released execution-contract surface for praxo-core (praxocore)
version `0.14.0`. The package binds `SPEC_VERSION` `0.3.0` and the governed
entry points are `Praxo_candidate.run` and `Praxo_candidate.run_stream`. The
permissive legacy `Praxo_core.run_agent` compatibility loop remains available
and is not the 0.3.0 governed entry.

## Entry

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

The governed surface is the separate `Praxo_candidate` module. It is not
re-exported through `Praxo_core`; both modules ship in the same library and
`Praxo_core.spec_version` reports `0.3.0`.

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

At candidate run entry the effective option record, bound in-scope tool
instances, advertised specs, call limits, middleware lists, observers,
cancellation predicate and cleanup callbacks are copied. Binding deduplicates
same-name entries with the first registered instance and advertised specs are
sorted deterministically by name. The model, Policy, event sink, delta callback
and approval callbacks are selected before the loop, so mutating source records
or registry references during a run cannot swap bound tools, advertise a
same-name replacement, widen scope or change the copied budgets. Each later run
takes a new configuration copy and repeats validation.

Call limits are copied with fresh counters. Structured-output schema data is
immutable; the repairer callback reference is selected at entry. Models, tools,
Policies, callbacks and sinks remain caller-owned service objects; their internal
mutable state is not deep-cloned or made thread-safe. That limitation prevents
claiming complete GOV-04 acceptance or a general immutable runtime.

## Execution Behavior

`Praxo_candidate.Execution_failure` carries `failure_code`, `failure_category`,
`failure_operation` and the local native `failure_cause`. It is not a
`Praxo_core.Core_error`; candidate consumers catch both or use the governed entry
points.

`Praxo_candidate.Boundary` is the finite classification table. `classify`
preserves trusted framework `Core_error` identity and owns otherwise unknown
native failures at the requested operation. `at` and `call` wrap at a boundary
without replacing an existing candidate failure. `project` exposes only
`code`, `category` and `operation`, and fails closed to `EXECUTION_INTERNAL` for
unknown or ambiguous codes. Multi-operation codes require explicit operation
context and are not guessed from message text.

- EXEC-01: after middleware replacement or HITL edit, the recorded assistant
  calls and tool-result ids use the final authorized name, id and arguments. The
  original model proposal is not mutated.
- EXEC-02: `model_middleware` is composed in declared order around one base
  model in both streaming and non-streaming mode.
- EXEC-03: every started batch outcome reaches `on_tool_result`; a later tool
  still runs and is observed after an earlier failure, and the first error stays
  primary.
- EXEC-04: cancellation is checked before terminal commit. An accepted
  pre-commit cancellation emits exactly one `run.failed`; a committed
  `run.completed` is not overwritten.
- EXEC-05: the first primary tool error survives secondary cleanup and reporting
  failures.
- EXEC-06: failure delivering `run.completed` reports `SINK_DELIVERY_FAILED`
  without rollback or an opposite `run.failed`.
- ERR-03: `effects`, `execution_outcome` and `outcome` keep execution state,
  reason code and effect certainty independent. Certainty is `committed`,
  `no-effect` or `unknown`; a code never proves zero effects and retry requires
  explicit evidence and retry safety.
- OBS-01: `metric_labels` accepts only `code`, `category` and `operation`
  validated against the catalog, and rejects correlation ids, messages, tool
  names, URLs, arguments and causes.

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
python language/ocaml/tests/package-consumer/run.py
```

The released API snapshot `api/0.14.0.txt` now includes the `Praxo_candidate`
declarations, and the default `api-snapshot.py --check` verifies it. The
governance regressions run through `test_candidate`; the named execution tests
are `test_exec_01_effective_call_history`, `test_exec_02_model_middleware_order`,
`test_exec_03_batch_outcome_observation`,
`test_exec_04_cancellation_commit_ordering`,
`test_exec_05_primary_error_precedence`,
`test_exec_06_completion_delivery_failure`, `test_err_03_effect_certainty` and
`test_obs_01_metric_labels`.

`tests/package-consumer/run.py` stages the released source modules into an
isolated temporary directory, builds them with the local bytecode compiler, and
runs governed allow and Policy-deny scenarios from the staged artifact. Dune is
not installed locally, so the harness invokes `ocamlc` directly.

Honest gaps remain: full exporter-native metrics emission, durable effects or an
effect ledger, execution-deadline integration, remote-code handling,
secondary-error storage, complete legacy and adapter mappings, every optional Go
hook, live provider verification and final registry publication. No retries or
zero-effects guarantee can be inferred from any code.
