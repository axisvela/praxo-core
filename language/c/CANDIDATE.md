# C Governed Execution Contract

This is the released C implementation of execution contract 0.3.0 for
praxo-core (praxocore). `PRAXO_EXECUTION_SPEC_VERSION` stays 0.3.0 for this
governed execution surface while active `PRAXO_SPEC_VERSION` is 0.4.0 in C
source version 0.29.0. The governed surface is declared in
`include/praxo_execution.h` and is part of the default `api/0.18.0.txt`
snapshot.

The repository release binding in `spec/implementation-bindings.json` and the
`spec/languages.md` matrix are release-operator inputs and are not modified by
this per-SDK release preparation.

## Governed Entry

```c
#include "praxo_execution.h"

PxCandidateControls controls;
px_candidate_controls_init(&controls);
controls.tool_scope_provided = true;
controls.tool_scope = NULL;            /* explicit empty scope */
controls.tool_scope_count = 0;
controls.allow_without_policy = true;

PxAgentResult result;
PxCandidateFailure failure;
const char *error = px_candidate_agent_run(&arena, &options, &controls,
    NULL, prompt, &result, &failure);
if (error != NULL) {
    PxValue *projection = px_candidate_failure_project(&arena, &failure);
    /* projection has only code, category, operation */
}
```

For normal governed execution, provide `options.authorize` and an explicit
`controls.tool_scope` (or `controls.allow_all_registered_tools` with a
`controls.registered_tools` name list). A missing Policy rejects with
`AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every governed run entry, before
middleware, Policy, event emission, model calls or tools.

`tool_scope_provided = true` with a zero count is explicit empty scope: it is
valid, advertises and permits zero tools, and still denies every requested tool
with `AGENT_TOOL_NOT_ALLOWED`. Omitted scope is distinct from explicit empty
scope. A legacy `options.allowed_tools` list neither satisfies the governed
scope requirement nor widens it; when present it is intersected with the
governed scope so it can only further restrict access.

`allow_without_policy` and `allow_all_registered_tools` are independent,
explicit boolean opt-outs. Neither disables an existing Policy, approval,
selector, cancellation, empty-scope denial or resource limit. `require_policy`
still prevents a missing Policy even with the Policy opt-out.

`allow_all_registered_tools` snapshots the supplied `registered_tools` name
list into the effective scope at run entry; an empty list permits zero tools.
Later registration or mutation of the caller's list does not widen this run's
authority. C has no framework tool registry or advertised tool list, so this is
a caller-supplied name snapshot, not a binding to tool object identities.

## Compatibility And Freeze

`px_agent_run` and `PxAgentOptions` keep the legacy permissive behavior: missing
Policy and an empty `allowed_tools` list remain permissive, and legacy error
identities are unchanged. The governed entry adds separate validation;
adopting `PxCandidateControls` can introduce earlier rejections. Do not switch
callers implicitly.

At governed run entry the `PxAgentOptions` record is copied, the scope and
interrupt-tool name lists are copied into the arena, the middleware array is
copied, and each wrapper captures the original callback references and context.
The inner loop receives a frozen effective record. Mutating the source options
during a run cannot swap `generate`, `authorize`, `invoke`, cancellation,
interrupt, middleware, model middleware, observers, delivery or scope
references, nor widen the copied scope. Later runs take a new copy and repeat
validation.

Models, tools, Policies, middleware, interrupt handlers, observers, loops and
sinks remain caller-owned service objects. Their internal mutable state is not
deep-cloned or made thread-safe.

## Execution Behavior

- EXEC-01: the loop records the final authorized name, id and arguments for each
  tool call into the assistant proposal in conversation history, and tool result
  messages pair with those effective ids. The original model proposal is not
  mutated.
- EXEC-02: `PxAgentOptions.model_middleware` is applied in declared order around
  one base handler. Streaming (`generate_stream` plus `on_delta`) and
  non-streaming (`generate`) calls share the same ordering.
- EXEC-03 and EXEC-05: every started outcome is reported through
  `PxAgentOptions.on_tool_result`, including outcomes after an earlier failure.
  The first primary error is preserved over secondary cleanup and reporting
  failures.
- EXEC-04: cancellation is checked before and after completion cleanup and before
  completion delivery. A pre-commit cancellation prevents `run.completed`; a
  committed `run.completed` is not overwritten by a later `run.failed`. Exactly
  one terminal event is delivered.
- EXEC-06: `PxAgentOptions.deliver_event` reports delivery failure. A failed
  `run.completed` delivery is classified as `SINK_DELIVERY_FAILED` and reported
  through `PxCandidateControls.on_delivery_failure`, without an opposite
  `run.failed`.
- ERR-03: `PxExecutionOutcome` keeps state, reason and effect certainty separate.
  Certainty is `committed`, `no-effect` or `unknown`; it is never inferred from a
  reason code. Retry is authorized only with a verified effect, explicit retry
  safety, and a certainty other than `unknown`.
- OBS-01: `px_metric_labels` accepts only `code`, `category` and `operation`.
  Run/session identifiers, messages, tool names, URLs, arguments and causes are
  rejected.

## Candidate Errors

`PxCandidateFailure` retains the native classification input locally in `cause`
and exposes a projection through `px_candidate_failure_project` containing only
`code`, `category` and `operation`. `px_candidate_boundary` maps a finite
boundary vocabulary to a stable classification; `px_candidate_classify`
preserves trusted catalog code identities and multi-operation context, and maps
otherwise unclassified failures at their immediate owning boundary. Unknown
boundaries and multi-operation codes without usable operation context fall back
to `EXECUTION_INTERNAL` and report `false`.

The governed loop classifies validation, Policy denial/failure, out-of-scope and
empty-scope denial, model invalid response, provider stream failure, stream
consumer delivery failure, completion delivery failure, approval decisions,
cancellation, step/token limits, tool invocation failure, cleanup and middleware
callback failures. Unsupported streaming stays distinct from provider stream
failure and consumer delivery failure.

## Limits And Gaps

- C has no framework tool registry or advertised tool list. `registered_tools`
  is a caller-supplied name snapshot.
- The `PxAgentOptions.emit` callback carries only the event kind; structured
  failure projections are delivered through `PxCandidateControls`.
- Native cause retention is a bounded code/message string in the local
  `PxCandidateFailure`, not a preserved native exception chain.
- Execution deadlines, full exporter privacy for arbitrary application sinks,
  secondary-error storage, live provider verification, and external registry
  publication remain outside this release.
- No code authorizes retries or proves zero effects.

## Verification

```powershell
cmake -S language/c -B language/c/build
cmake --build language/c/build
ctest --test-dir language/c/build --output-on-failure
python language/c/api-snapshot.py --check
```

`tests/test_candidate.c` is registered as `praxo-c-candidate-tests`,
`tests/test_candidate_classification.c` as
`praxo-c-candidate-classification-tests`, and
`tests/test_execution_contract.c` as `praxo-c-execution-contract-tests`. They
cover GOV-01 through GOV-05, stable boundary classification, and the named
EXEC-01 through EXEC-06, ERR-03 and OBS-01 behaviors.
