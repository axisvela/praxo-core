# Zig Execution Contract 0.3.0

Zig package `0.12.0` releases execution contract `SPEC_VERSION` 0.3.0. The
formerly opt-in candidate module and the new execution primitives are part of the
released API snapshot `api/0.12.0.txt`. `praxo.zig`, `agent.Agent`,
`agent.AgentOptions`, and `agent.runAgent` remain the permissive compatibility
path with their shipped defaults.

## Governed Entry

Import `src/candidate.zig` directly:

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

A missing Policy rejects with `AGENT_POLICY_REQUIRED`; an omitted scope rejects
with `AGENT_TOOL_SCOPE_REQUIRED`. Both checks happen on every `run` entry before
Policy callbacks, model calls, tools, or event delivery. Construction alone is not
validation. `.tool_scope` distinguishes `.omitted` from `.explicit`; explicit
empty scope is valid and permits zero tools. `allow_no_policy` and
`allow_all_registered_tools` are independent explicit opt-outs.

`Candidate.init` snapshots all registered names at assembly, binds the
in-scope tool instances present at construction, and fixes the construction-time
authority ceiling and opt-out decisions. Later same-name replacement does not
change advertised specs or executed instances, and later registration,
retained-option mutation, or post-construction rewrites cannot remove the Policy
or widen the scope: a missing Policy still rejects with `AGENT_POLICY_REQUIRED`
unless the opt-out was set at construction, required-control flags stay in force,
and an explicit scope can only narrow within the construction-time ceiling. Every
run copies scope, system prompt, interrupt entries, and filters the bound
in-scope tools before callbacks. Referenced service objects, tools, closures, and
sinks remain caller-owned and are not deep frozen; concurrent mutation during
entry requires caller synchronization.

## Execution Seams

- `Options.model_middleware` declares ordered model middleware shared by streaming
  and non-streaming calls.
- `Options.tool_middleware` can replace or skip a call before execution; the final
  call is reauthorized and recorded in history.
- `Options.on_tool_result` observes every started batch outcome.
- `Options.on_cleanup` reports secondary cleanup failures without replacing the
  primary error.
- `Options.completion_sink` reports `run.completed` delivery failure while the
  committed execution outcome stays intact.
- `CancelToken`/`Options.cancel` order cancellation against the terminal commit.

`Failure` carries `code`, `category`, `operation`, a local native `cause`, an
explicit `state`, an `effect` certainty and an optional `secondary` error. The
projection allowlists only `code`, `category`, and `operation`; `run.failed` data
uses it. `EffectCertainty` is `committed`, `no-effect` or `unknown`, defaults to
`unknown`, and is never inferred from a code. `metricLabels` and
`metricLabelAllowed` bound OBS-01 metric labels to `code`, `category` and
`operation`.

## Verification

```powershell
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/execution_test.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/candidate_test.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/toolcall.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/jsonschema.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/plugin.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/pii_test.zig
& D:/dev/zig/zig-x86_64-windows-0.17.0/zig.exe test src/agent_test.zig
python api-snapshot.py --check
python api-snapshot.py --candidate --check
```

Build and run `src/conformance.zig` for the eleven 0.3.0 vector groups. Remaining
gaps stay `partial` or `n/a`: full exporter privacy for arbitrary sinks, durable
effects, execution-deadline integration, remote framework code handling, full Go
hook parity, and external registry publication.
