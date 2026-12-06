# C++ Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not C++ acceptance of spec 0.3.0. The package
version remains 0.13.0, the shipped conformance contract remains 0.2.0, and the
candidate API snapshot is `api/0.14.0.txt`. Do not publish this working tree as
the existing release.

## Opt In

```cpp
#include "praxo/candidate.hpp"

using namespace praxo;
using namespace praxo::candidate;

AgentOptions options(std::make_shared<StaticModel>("No tools are available."));
Runner runner(std::move(options),
              ExecutionControls(std::vector<std::string>{}, true, false));
RunResult result = runner.run(Session{"example", {}}, "Hello");
```

`ExecutionControls` takes an optional tool scope, `allow_without_policy`, and
`allow_all_registered_tools`. For governed execution, provide
`options.policy` and an explicit scope such as
`ExecutionControls(std::vector<std::string>{"read_document"})`. A missing
Policy rejects with `AGENT_POLICY_REQUIRED`; omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `run` and `run_stream`
entry, before middleware, Policy, event sinks, model calls, or tools. Runner
construction is not validation.

An explicit empty scope is valid and advertises and permits zero tools,
including when the legacy `require_tool_scope` flag is set. A requested tool in
empty scope fails with `AGENT_TOOL_NOT_ALLOWED`. `allow_without_policy` and
`allow_all_registered_tools` are independent explicit opt-outs. Neither
disables an existing Policy, approval, cancellation, resource limit, or the
other requirement. `require_policy` still prevents a missing Policy even with
the Policy opt-out.

`allow_all_registered_tools` snapshots registry names when the `Runner` is
assembled. Later registration does not expand that Runner's authority, even if
the snapshot was empty. Construct another Runner to refresh the snapshot. A
scope and the all-tools opt-out cannot be combined. Scope names must be
nonempty strings. A scoped but unregistered name still fails lookup with
`TOOL_NOT_FOUND` when used. This is a name snapshot, not a permanent binding to
tool object identities. A nonempty legacy `AgentOptions::allowed_tools` list
only further restricts candidate scope; candidate scope is never inferred from
it.

## Compatibility And Freeze

`Agent`, `AgentOptions`, and `run_agent` remain the shipped compatibility path.
Their missing-Policy and empty-`allowed_tools` behavior is unchanged, including
the legacy required-control constructor checks and error identities. Adopting
`candidate::Runner` is explicit and can introduce earlier rejections.

At each run entry the current `Runner::options()` record is validated again and
copied into an effective configuration. The model, Policy, middleware, tool
entries, scope, budgets, prompts, interrupt callbacks, stream callbacks, event
sink, and request settings used by that run are selected before callbacks.
Mutating `Runner::options()` or its registry during a run cannot swap those
references, widen scope, or change the copied budgets and request settings.
Later runs take a new copy and repeat validation.

Models, tools, policies, middleware, selectors, redactors, closures, and sinks
remain caller-owned service objects. Their internal mutable state is not
deep-cloned or made thread-safe; these dependencies must enforce their own
invariants. This limitation prevents claiming complete GOV-04 acceptance or a
general immutable runtime.

## Candidate Errors

`ExecutionFailure` is a candidate-only `std::runtime_error` with `code()`,
`category()`, `operation()`, `cause()`, and `projection()`. The native cause is
retained locally through `std::exception_ptr` and is not included in
`projection()`. `projection()` returns only `code`, `category`, and
`operation`.

`classify()` uses a finite `Boundary` table for validation, Policy, model,
tool, middleware, hook, sink, and stream delivery failures. Trusted
`PraxoError` framework identities are preserved where the catalog defines a
single owning operation or the operation context matches a multi-operation code.
Message text and arbitrary exception properties do not establish identity.
Unsupported streaming has its own `MODEL_OPERATION_UNSUPPORTED` code at
`model.stream`, distinct from `STREAM_DELIVERY_FAILED` at `stream.deliver`.
Provider stream failures at the model boundary classify as model failures, not
delivery failures.

Candidate `run.failed` events contain only the allowlisted projection. Native
causes, raw messages, credentials, arguments, and provider bodies stay local.
A failure delivering `run.completed` does not emit an opposite `run.failed`
terminal event. Reporting failures do not replace an existing primary failure.
These are limited safeguards, not a complete execution outcome or effect
certainty protocol. Tool-call events can still carry arguments under the
existing event contract; this is not blanket event redaction.

Candidate streaming requires a model to implement `candidate::StreamingModel`.
A plain `Model` is treated as not supporting the declared streaming operation.

## Verification And Gaps

```powershell
cmake -S language/cpp -B language/cpp/build
cmake --build language/cpp/build
ctest --test-dir language/cpp/build --output-on-failure
python language/cpp/api-snapshot.py --check
python language/cpp/api-snapshot.py --candidate --check
```

The released conformance command still runs the eleven 0.2.0 vector groups.
Candidate regressions run in `tests/candidate.cpp` as a separate ctest target;
no new fixture groups or published release declarations are implied.
`api/candidate.json` selects the unreleased 0.14.0 snapshot, leaving released
snapshots intact. Regenerate it with:

```powershell
python language/cpp/api-snapshot.py --candidate
```

Outstanding evidence includes packaged-artifact consumers and complete 0.3.0
acceptance records. Outstanding behavior includes final authorized history
reconciliation, stream model-middleware ordering, full batch result observation,
atomic cancellation/commit ordering, general secondary-failure storage, uniform
middleware/hook/error propagation, complete legacy and adapter mappings, and
separate execution, delivery, and effect outcomes. No retries or zero-effects
guarantee can be inferred from any candidate code. Default error projection
alone does not establish metrics/exporter conformance or full ERR/OBS
acceptance.
