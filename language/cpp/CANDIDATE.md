# C++ Execution Contract

This is the released C++ execution contract surface for `SPEC_VERSION` 0.3.0 in
praxo-core (praxocore). Package version `0.14.0` ships the `0.3.0` conformance
contract and the released API snapshot `api/0.14.0.txt`. The header name
`candidate.hpp` is retained for source compatibility; the surface it declares is
released and part of the default API snapshot.

## Use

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

## Execution Errors

`ExecutionFailure` is an execution `std::runtime_error` with `code()`,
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

`run.failed` events contain only the allowlisted projection. Native causes, raw
messages, credentials, arguments, and provider bodies stay local. A failure
delivering `run.completed` does not emit an opposite `run.failed` terminal
event. Reporting failures do not replace an existing primary failure.
Tool-call events can still carry arguments under the existing event contract;
this is not blanket event redaction.

`ExecutionOutcome`, `ExecutionState`, and `EffectCertainty` keep execution
state, reason, and effect certainty separate. Cancellation, deadline, and
generic timeout leave effect certainty `unknown`; no code authorizes retry.
Retry is authorized only by explicit verified no-effect evidence.
`metric_labels` and `bounded_metric_labels` restrict metric labels to `code`,
`category`, and `operation`.

Streaming requires a model to implement `candidate::StreamingModel`. A plain
`Model` is treated as not supporting the declared streaming operation. Declared
`AgentOptions::model_middleware` ordering applies to both generate and stream.
Final authorized tool calls and result IDs are reconciled into later
conversation history, and each started tool outcome is observed even after an
earlier failure.

## Verification

```powershell
cmake -S language/cpp -B language/cpp/build
cmake --build language/cpp/build
ctest --test-dir language/cpp/build --output-on-failure
python language/cpp/api-snapshot.py --check
```

The conformance command runs the eleven 0.3.0 vector groups. Regression tests
run as named ctest targets, including EXEC-01 through EXEC-06, ERR-03, and
OBS-01. The released API snapshot is `api/0.14.0.txt` and includes the execution
surface. Regenerate it with:

```powershell
python language/cpp/api-snapshot.py
python language/cpp/api-snapshot.py --check
```

The packaged consumer under `examples/consumer` builds against the installed
CMake package and verifies an allowed call produces one effect while a Policy
denial produces none. Remaining optional provider and adapter surfaces stay
`partial` in the parity inventory; this surface is not a general immutable
runtime or a blanket metrics/exporter conformance claim.
