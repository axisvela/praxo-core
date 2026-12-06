# Zig Execution Candidate

This is an unreleased, opt-in integration toward execution contract 0.3.0 for
praxo-core (praxocore). It is not Zig acceptance of spec 0.3.0. `VERSION` remains
0.11.0, `SPEC_VERSION` remains 0.2.0, and the shipped conformance binding and
permissive `agent.Agent` defaults are unchanged. Do not publish this working tree
as the existing release.

## Opt In

`src/candidate.zig` is a separate module. It is not re-exported from `praxo.zig`,
so the released API snapshot stays intact. Import it directly:

```zig
const agent = @import("agent.zig");
const candidate = @import("candidate.zig");

fn allowPolicy(_: *anyopaque, _: @import("models.zig").Action) @import("models.zig").Decision {
    return .{ .allowed = true };
}

var model = agent.StaticModel{ .content = "No tools are available." };
var policy_context: u8 = 0;
const outcome = try candidate.runCandidate(allocator, .{
    .model = model.model(),
    .policy = allowPolicy,
    .policy_ctx = @ptrCast(&policy_context),
    .tool_scope = .{ .explicit = &.{} },
}, .{ .id = "example" }, "Hello");
```

For normal governed execution, provide `.policy` and an explicit
`.tool_scope = .{ .explicit = &.{ "read_document" } }`. A missing Policy rejects
with `AGENT_POLICY_REQUIRED`; an omitted scope rejects with
`AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `run` entry before
Policy callbacks, model calls, tools, or event delivery. Construction alone is
not validation.

`.tool_scope` is a tagged union: `.omitted` differs from `.explicit` with an empty
slice. Explicit empty scope is valid and advertises and permits zero tools, even
when `require_tool_scope` is set. `allow_no_policy` and
`allow_all_registered_tools` are independent explicit opt-outs. Neither disables a
configured Policy, approval, scope, cancellation, or resource limit.
`require_policy` and `require_tool_scope` still prevent their missing controls
even when an opt-out is set.

## Governance And Freeze

`Candidate.init` snapshots all registered tool names at assembly when
`allow_all_registered_tools` is set and scope is omitted. Later registrations do
not expand this Candidate's authority, even when the snapshot was empty. Build a
new Candidate to refresh the snapshot. A scope and the all-tools opt-out cannot be
combined. Scope names must be nonempty strings; an unregistered but explicitly
scoped name still fails lookup with `TOOL_NOT_FOUND` when used. This is a name
snapshot, not a permanent binding to tool object identities.

At run entry the effective option record, scope names, system prompt, interrupt
list, and in-scope tool bindings are copied. Middleware, limits, approval
callbacks, model, Policy, sink, and other dependency references are selected
before callbacks. Mutating the source options, scope storage, or registry
membership during a run cannot widen scope or add a tool binding. Later runs take
a new configuration copy and repeat validation.

Models, tools, policies, callbacks, and sinks remain caller-owned service objects.
Their internal mutable state is not deep-cloned or made thread-safe; these
dependencies must enforce their own invariants. This limitation prevents claiming
complete GOV-04 acceptance or a general immutable runtime.

## Candidate Errors

`candidate.Failure` carries `code`, `category`, `operation`, and an optional local
native `cause`. `candidate.Projection` and `Failure.projection()` expose only
`code`, `category`, and `operation`; `Failure.toJson()` uses the same allowlist.
Candidate `run.failed` events use this projection, never raw causes or messages.

`candidate.Boundary` is a finite classification table. `candidate.classify`
classifies at the owning boundary and preserves trusted framework identities
(such as `AgentToolNotAllowed`, `ToolNotFound`, `AgentMaxSteps`, and checkpoint
codes) instead of parsing messages. `candidate.preserve` retains an existing
candidate failure and its owning operation through wrapping. Arbitrary error
values are not trusted.

Covered unclassified failures receive stable catalog codes for Policy evaluation,
model generation/provider streaming, tool lookup/invocation/result, event emission
data, and stream delivery. Unsupported streaming uses
`MODEL_OPERATION_UNSUPPORTED`, distinct from `STREAM_DELIVERY_FAILED` and provider
`MODEL_STREAM`. Native timeout or cancellation-like errors do not establish
deadline/cancellation identity without execution-context evidence.

## Verification And Gaps

```powershell
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/candidate_test.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/toolcall.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/jsonschema.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/plugin.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/pii_test.zig
python api-snapshot.py --check
python api-snapshot.py --candidate --check
```

The existing conformance command still targets the released 0.2.0 fixture groups.
Candidate regressions run separately; no new fixture groups or release
declarations are implied. Generate only the candidate API with
`python api-snapshot.py --candidate`; the default snapshot excludes the candidate
module and is not overwritten.

GOV-01 through GOV-05 have deterministic candidate regression coverage, not an
acceptance claim. Final-artifact consumers and coordinated 0.3.0 conformance
evidence remain outstanding. EXEC-01 through EXEC-06 are not accepted: the loop
still lacks final-call/history reconciliation, declared model-middleware streaming
ordering, full batch result observation, atomic cancellation versus commit,
secondary-error storage, and noncontradictory terminal delivery semantics.
Deadline handling, remote framework-code decoding, full adapter/exporter
integration, metrics, and independent execution/delivery/effect outcomes remain
unimplemented or unverified. No change here promotes the release binding to
0.3.0.
