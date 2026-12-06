# COBOL Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not COBOL acceptance of spec 0.3.0. The shipped
COBOL SDK remains 0.10.0, its `VERSION` remains 0.10.0, and the released
`api/0.10.0.txt` snapshot is unchanged. The candidate target is declared only as
`CANDIDATE_VERSION` 0.11.0 and the additive snapshot `api/candidate-0.11.0.txt`.
Do not publish this working tree as the existing release.

The candidate surface lives in `src/candidate-run.cob`,
`src/candidate-errors.cob`, `src/candidate-project.cob`,
`copy/candidate.cpy`, and `copy/candidate-request.cpy`. The default API check excludes `candidate*`
sources and copybooks and stays green against the released snapshot. Generate
and check the additive snapshot with `api-snapshot.py --update --candidate` and
`api-snapshot.py --check --candidate`.

## Opt In

```cobol
       copy "inputs.cpy".
       copy "candidate.cpy".
...
       move "my-model" to px-model-program
       move "my-tool" to px-tool-program
       move 1 to px-cand-scope-provided
       move 0 to px-cand-scope-count
       move 1 to px-cand-allow-no-policy
       move "hello" to px-prompt-text
       move 5 to px-prompt-length
       call "praxo-run-candidate" using
           px-options px-candidate-controls px-session px-prompt
           px-result px-candidate-failure px-user-data
       end-call
```

For normal governed execution, provide `px-policy-program` and an explicit
scope. A missing Policy rejects with `AGENT_POLICY_REQUIRED`; omitted scope
rejects with `AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every
`praxo-run-candidate` entry, before any event, stream, model, Policy or tool
callback. Construction of the records is not validation.

`px-cand-scope-provided = 1` with `px-cand-scope-count = 0` is valid and
advertises and permits no tools. `px-cand-allow-no-policy` and
`px-cand-allow-all-tools` are independent explicit opt-outs. Neither disables an
existing Policy, cancellation, or scope enforcement. `px-require-policy` still
rejects a missing Policy even with the Policy opt-out, and
`px-require-tool-scope` still rejects omitted scope even with the all-tools
opt-out.

`px-cand-allow-all-tools = 1` snapshots `px-cand-registered-names` into the
effective scope at each run entry. Later registrations do not expand this run's
authority. A provided scope and the all-tools opt-out cannot be combined.
Scope names must be nonempty and at most 64 bytes. An unregistered but
explicitly scoped name is never resolved; a requested tool outside the snapshot
is rejected with `AGENT_TOOL_NOT_ALLOWED` before any tool callback.

## Compatibility And Freeze

`praxo-run` remains the shipped compatibility path: missing Policy and an empty
`px-allowed-tools` list stay permissive; existing required-control flags and
`AGENT_INVALID_OPTIONS` behavior are unchanged. Adopting `praxo-run-candidate`
is explicit and can introduce earlier rejections. The candidate does not infer
scope from legacy `px-allowed-tools`.

At candidate entry, model, tool, Policy, event, stream, cancel programs, step
and token budgets, and the effective scope are copied into local storage.
Mutating the source `px-options` or `px-candidate-controls` during a run cannot
swap the selected programs, widen scope, or change the copied budgets. Later
runs take a new copy and repeat validation. Service callbacks still own their
internal state; this is a configuration copy, not a thread-safe runtime.

## Candidate Errors

COBOL has no exception/raise channel. Candidate validation and classification
therefore run at the reachable boundaries: run entry, Policy authorization,
model generation, model response validation, tool authorization, tool
invocation, tool result, stream delivery, event sink delivery, and cancellation.
`praxo-candidate-classify` maps a returned status code plus a finite boundary
label to a stable `code`, `category`, and `operation`.

Trusted framework codes are preserved rather than inferred from message text.
Unknown failures are classified at the owning boundary, for example
`AGENT_MODEL_FAILED` for an unclassified model failure, `AGENT_POLICY_FAILED`
for an unclassified Policy failure, `TOOL_INVOCATION_FAILED` for an
unclassified tool failure, `SINK_DELIVERY_FAILED` for event delivery, and
`STREAM_DELIVERY_FAILED` for stream-consumer delivery. Unsupported streaming is
`MODEL_OPERATION_UNSUPPORTED` and is distinct from a provider stream failure
(`MODEL_STREAM`) and from delivery failure.

`praxo-candidate-project` copies only `px-cand-code`, `px-cand-category`, and
`px-cand-operation` into `px-candidate-projection`; that is the allowlist used
for a `run.failed` report. `px-cand-cause` retains the native status in
`px-candidate-failure` locally and is not copied into the projection.
`px-cand-preserved` records whether a trusted identity was preserved. The legacy
`inputs.cpy` records and the released API are unchanged.

## Limits

The COBOL `px-event` record carries only an event kind and tool name, with no
data payload. A `run.failed` projection therefore cannot be embedded in the
existing event without a wire change; it is exposed through
`px-candidate-failure`. Event-sink failures never replace an existing primary
failure, and a completion-delivery failure does not emit an opposite
`run.failed`. These are limited safeguards, not a full execution
outcome/effect-certainty protocol.

The candidate loop covers model, Policy, tool, stream, event, cancel and budget
boundaries. It does not add candidate middleware, batch-tool, interrupt, or
delegation wrappers; those remain on the legacy path. The retained native cause
is a status string, not a structured cause chain. No code authorizes retries or
proves zero effects.

## Verification And Gaps

```powershell
python language/cobol/run-tests.py --compiler D:/dev/gnucobol/bin/cobc.exe
python language/cobol/api-snapshot.py --check
python language/cobol/api-snapshot.py --check --candidate
```

`tests/candidate.cob` exercises GOV-01 through GOV-05, error classification and
projection, cause retention, trusted identity preservation, and the distinct
unsupported-streaming, provider-stream and delivery paths. It also checks that
the default permissive `praxo-run` behavior is preserved. The existing
conformance command still runs exactly eleven 0.2.0 fixture groups; the
candidate suite is separate and adds no fixture groups.

Outstanding evidence includes final packaged-artifact consumers, complete 0.3.0
acceptance records, and candidate middleware/hook/batch/interrupt coverage.
Default projection alone does not establish exporter or metrics conformance.
