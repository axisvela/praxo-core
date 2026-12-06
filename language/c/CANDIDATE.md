# C Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not C acceptance of spec 0.3.0. The shipped C SDK
version remains 0.17.0 and `PRAXO_SPEC_VERSION` remains 0.2.0. The candidate
target is declared only as `PRAXO_CANDIDATE_SPEC_VERSION "0.3.0"`. Do not
publish this working tree as the existing release.

The candidate surface is declared in `src/praxo_candidate.h`, which is compiled
into the static library and is on the build include path but is intentionally
not under `include/`. The released `api/0.17.0.txt` snapshot and the public
`praxo.h`/`praxo_core.h` ABI are unchanged; `api-snapshot.py --check` stays
green without a new snapshot.

## Opt In

```c
#include "praxo_candidate.h"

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
`AGENT_POLICY_REQUIRED`; omitted candidate scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks run on every candidate run entry,
before middleware, Policy, event emission, model calls or tools.

`tool_scope_provided = true` with a zero count is explicit empty scope: it is
valid, advertises and permits zero tools, and still denies every requested tool
with `AGENT_TOOL_NOT_ALLOWED`. Omitted candidate scope is distinct from explicit
empty scope. A legacy `options.allowed_tools` list neither satisfies the
candidate scope requirement nor widens candidate scope; when present it is
intersected with the candidate scope so it can only further restrict access.

`allow_without_policy` and `allow_all_registered_tools` are independent,
explicit boolean opt-outs. Neither disables an existing Policy, approval,
selector, cancellation, empty-scope denial or resource limit. `require_policy`
still prevents a missing Policy even with the Policy opt-out. The legacy
`require_tool_scope` flag does not make an explicitly provided empty candidate
scope invalid.

`allow_all_registered_tools` snapshots the supplied `registered_tools` name
list into the effective scope at run entry; an empty list permits zero tools.
Later registration or mutation of the caller's list does not widen this run's
authority. C has no framework tool registry or advertised tool list, so this is
a caller-supplied name snapshot, not a binding to tool object identities.

## Compatibility And Freeze

`px_agent_run` and `PxAgentOptions` keep the shipped permissive behavior:
missing Policy and an empty `allowed_tools` list remain permissive, and all
legacy error identities are unchanged. The candidate adds a separate entry;
adopting `PxCandidateControls` can introduce earlier rejections. Do not switch
callers implicitly.

At candidate run entry the `PxAgentOptions` record is copied, the candidate
scope and interrupt-tool name lists are copied into the arena, the middleware
array is copied, and each wrapper captures the original callback references and
context. The inner loop receives a frozen effective record. Mutating the source
options during a run cannot swap `generate`, `authorize`, `invoke`, cancellation,
interrupt, middleware or scope references, replace registry names, or widen the
copied scope. Later runs take a new copy and repeat validation.

Models, tools, Policies, middleware, interrupt handlers, loops and sinks remain
caller-owned service objects. Their internal mutable state is not deep-cloned or
made thread-safe. They must enforce their own invariants; this prevents claiming
complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`PxCandidateFailure` retains the native classification input locally in `cause`
and exposes a projection through `px_candidate_failure_project` containing only
`code`, `category` and `operation`. `px_candidate_boundary` maps a finite
boundary vocabulary to a stable classification; `px_candidate_classify`
preserves trusted catalog code identities and multi-operation context, and maps
otherwise unclassified failures at their immediate owning boundary. Unknown
boundaries and multi-operation codes without usable operation context fall back
to `EXECUTION_INTERNAL` and report `false`.

The candidate loop classifies validation, Policy denial/failure, out-of-scope
and empty-scope denial, model invalid response, provider stream failure, stream
consumer delivery failure, approval decisions, cancellation, step/token limits
and middleware callback failures. Unsupported streaming is detected separately
from provider stream failure and consumer delivery failure:
`MODEL_OPERATION_UNSUPPORTED`, `MODEL_STREAM` and `STREAM_DELIVERY_FAILED` stay
distinct. Provider timeout and any native timeout string do not establish an
execution deadline identity.

When `PxCandidateControls.on_run_failed` is supplied, candidate `run.failed`
events are delivered to it with the allowlisted projection and the base
`emit("run.failed")` is deferred, so the base callback never receives a raw
message/cause. The legacy `emit` signature carries only the event kind; there is
no data channel to redact in that path.

## Limits And Gaps

- C has no tool registry, advertised tool list, or exception/error type for
  tool invocation and result serialization. `TOOL_INVOCATION_FAILED`,
  `TOOL_RESULT`, `SINK_DELIVERY_FAILED`, deadline and some hook boundaries are
  available through `px_candidate_classify` for callers that own those
  boundaries, but the C runtime callbacks cannot raise them directly.
- The `PxAgentOptions.emit` callback carries no payload; projection delivery is
  opt-in through `PxCandidateControls.on_run_failed`.
- Native cause retention is a bounded code/message string in the local
  `PxCandidateFailure`, not a preserved native exception chain.
- No execution deadline, native cancellation mapping, full EXEC-01 through
  EXEC-06 behavior, secondary-failure storage, uniform middleware/hook/error
  propagation, complete legacy/adapter mappings, metrics/exporter privacy, or
  packaged-artifact consumer evidence is added. No code authorizes retries or
  proves zero effects.
- Service object internals remain shared and caller-owned, not frozen runtime
  state.

These limits mean this is implementation and native-test evidence toward spec
0.3.0, not requirement acceptance.

## Verification

```powershell
cmake -S language/c -B language/c/build
cmake --build language/c/build
ctest --test-dir language/c/build --output-on-failure
python language/c/api-snapshot.py --check
```

`tests/test_candidate.c` is registered as `praxo-c-candidate-tests`, and
`tests/test_candidate_classification.c` as
`praxo-c-candidate-classification-tests`. Together they cover:

- GOV-01 missing Policy and `require_policy` override, plus Policy/scope opt-out
  independence.
- GOV-02 omitted versus explicit empty scope and zero-tool denial.
- GOV-03 assembly-time registered-name snapshot against later widening.
- GOV-04 per-entry revalidation, frozen scope, and frozen Policy/model
  references under source mutation during a run.
- GOV-05 independent opt-outs that do not disable existing Policy denial.
- Stable boundary classification, trusted identity preservation, multi-operation
  context rejection, cause-local projection, and run.failed projection delivery.
- Unsupported streaming versus provider stream failure versus consumer delivery
  failure.
- The unchanged legacy `px_agent_run` permissive default.

The eleven 0.2.0 conformance groups and the released API snapshot remain the
shipped baseline. No fixture group, release binding, `SPEC_VERSION`, or Go
package is changed.
