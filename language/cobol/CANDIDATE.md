# COBOL Execution Contract 0.3.0

COBOL 0.11.0 releases execution contract `SPEC_VERSION` 0.3.0. The governed
`praxo-run-candidate` entry and its validation, model-middleware, tool-observation,
execution-outcome and metric-label helpers are part of the released API snapshot.
The shipped `praxo-run` entry remains the permissive compatibility path. This
document describes the released scope and the boundaries that remain.

## Governed Entry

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

## Execution Behavior

The governed path implements the active execution requirements:

- EXEC-01: the recorded effective tool-call id, name and arguments and the
  tool-result ids are rewritten to the final authorized values after middleware
  replacement, HITL edit and HITL respond. The original model proposal is not
  mutated. `px-session` carries the final authorized calls of the current turn in
  `px-effective-calls`; the bounded record keeps one turn rather than replaying
  every historical call.
- EXEC-02: `px-cand-model-mw-count` and `px-cand-model-mw-programs` declare an
  ordered model middleware chain. The same chain wraps the single model call
  used for both streamed and non-streamed delivery, so a wrapper cannot silently
  disappear in stream mode.
- EXEC-03: `px-cand-tool-observer-program` observes every started tool outcome,
  including an outcome after an earlier failure in the same batch. The first tool
  error stays primary. COBOL has no native threads; the batch is dispatched in a
  deterministic order by the caller or by the sequential loop.
- EXEC-04: an accepted pre-commit cancellation prevents completion and leaves
  exactly one terminal event. A committed completion is not overwritten.
- EXEC-05: the first primary execution error survives secondary cleanup and
  reporting failures. Cleanup failures classify as `EXECUTION_CLEANUP_FAILED`
  only when no primary error exists.
- EXEC-06: a failed `run.completed` delivery reports `SINK_DELIVERY_FAILED` at
  `sink.emit` without rollback or an opposite `run.failed`.
- ERR-03: `praxo-execution-outcome` keeps execution state, reason code and effect
  certainty independent. Certainty defaults to `unknown`, is never inferred from
  a code, and a code never authorizes retry.
- OBS-01: `praxo-execution-metric-label` accepts only `code`, `category` and
  `operation`. Run/session identifiers, messages, tool names, URLs, arguments and
  causes are rejected, so unique run identifiers do not create metric series.

A model middleware program receives the session, the response, a
`px-cand-model-mw-request` record and the user data:

```cobol
       procedure division using px-session px-response
           px-cand-model-mw-request px-user-data px-status.
           if px-cmmr-phase = "before"
               ...
           end-if
           goback.
```

The tool-result observer receives a `px-candidate-tool-observation` record with
the final call id and name, the output or the classified error, and a success
flag.

## Compatibility And Freeze

`praxo-run` remains the shipped compatibility path: missing Policy and an empty
`px-allowed-tools` list stay permissive; existing required-control flags and
`AGENT_INVALID_OPTIONS` behavior are unchanged. Adopting `praxo-run-candidate`
is explicit and can introduce earlier rejections. The candidate does not infer
scope from legacy `px-allowed-tools`.

At candidate entry, model, tool, Policy, event, stream, cancel and cleanup
programs, model middleware, step and token budgets, and the effective scope are
copied into local storage. Mutating the source `px-options` or
`px-candidate-controls` during a run cannot swap the selected programs, widen
scope, or change the copied budgets. Later runs take a new copy and repeat
validation. Service callbacks still own their internal state; this is a
configuration copy, not a thread-safe runtime.

## Candidate Errors

COBOL has no exception/raise channel. Validation and classification therefore run
at the reachable boundaries: run entry, Policy authorization, model generation,
model response validation, tool authorization, tool invocation, tool result,
stream delivery, event sink delivery, cleanup, and cancellation.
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
`inputs.cpy` records and the released API are otherwise unchanged.

## Limits

The COBOL `px-event` record carries only an event kind and tool name, with no
data payload. A `run.failed` projection therefore cannot be embedded in the
existing event without a wire change; it is exposed through
`px-candidate-failure`. Event-sink failures never replace an existing primary
failure, and a completion-delivery failure does not emit an opposite
`run.failed`.

There is no native raise channel, so arbitrary callback exceptions cannot be
unwrapped; failures are returned status values. There are no native threads, so
parallel worker execution, concurrent cancellation and thread-atomic commits are
not available; deterministic single-thread ordering and caller-delegated batch
dispatch are the reachable contract. The retained native cause is a status
string, not a structured cause chain. The effective-call record keeps the latest
authorized turn, not every historical turn. No code authorizes retries or proves
zero effects.

## Verification

```powershell
python language/cobol/run-tests.py --compiler D:/dev/gnucobol/bin/cobc.exe
python language/cobol/api-snapshot.py --check
python language/cobol/api-snapshot.py --check --candidate
python language/cobol/packaged-consumer.py --compiler D:/dev/gnucobol/bin/cobc.exe
```

`tests/candidate.cob` covers GOV-01 through GOV-05 and error classification.
`tests/execution.cob` adds named regressions for EXEC-01 through EXEC-06, ERR-03
and OBS-01. The packaged consumer stages the shipped copybooks and sources in an
isolated directory outside the checkout and runs governed allow and Policy-deny
scenarios against the staged artifact.

Outstanding evidence includes exporter-native metrics emission, a durable effect
ledger, execution-deadline integration, remote framework code handling, native
exception cause chains, and native parallel worker cancellation.
