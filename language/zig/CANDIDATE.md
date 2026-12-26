# Zig Execution Contract 0.4.0

Zig package `0.22.0` releases execution contract `SPEC_VERSION` 0.4.0. The
current public API snapshot is `api/0.22.0.txt`. The legacy opt-in `0.3.0`
candidate target (`candidate.TARGET_SPEC_VERSION = "0.3.0"`, legacy candidate
snapshot `api/0.12.0.txt`) remains version-isolated: its loader accepts only
`0.3.0` documents and rejects `0.4.0` documents. `praxo.zig`, `agent.Agent`,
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
python tests/run_spec04_local_noexe.py
python tests/run_spec04_artifact_consumer.py --no-exe
```

Build and run `src/conformance.zig` for the eleven 0.4.0 vector groups (the local
no-exe runner compiles the same conformance entry as a shared library and calls
it through `ctypes`). Remaining gaps stay `partial` or `n/a`: full exporter
privacy for arbitrary sinks, durable effects, execution-deadline integration,
remote framework code handling, full Go hook parity, and external registry
publication.

## Execution Contract 0.4.0

`src/contract04.zig` exposes the public native 0.4.0 modules:
`contract04/spec.zig`, `strict_json.zig`, `schema.zig`, `portable.zig` and
`delegation.zig`. Native suites live in `src/spec04_support.zig`,
`spec04_governance.zig`, `spec04_configuration.zig`, `spec04_lifecycle.zig`,
`spec04_delegation.zig`, `spec04_delegation_agent.zig`, and the aggregator
`spec04_test.zig`; `portable_shared_test.zig` runs the aggregator in CI and
`tests/run_spec04_local_noexe.py` runs it locally via a shared library without
creating any `.exe`.

- GOV4-01..03: 11 common `governance.json` vectors execute on the real
  `candidate.Candidate` Agent path, including tool middleware target/argument
  edits, nested changes, policy backend failure, approval callback snapshot
  mutation integrity, unmodified execution-once, rejection, and HITL edit
  reauthorization. The Go-only `on-tool-call` seam is skipped with a recorded
  reason, never counted as a pass. `negativeCases` trust negative checks recalled
  memory remains untrusted user-role data with no tool effect when denied.
- CONFIG4-01..04 / MCP4-01..03: strict bounded UTF-8 JSON parsing rejects
  duplicate keys, trailing data, non-finite/nested overflow numbers, unknown and
  null fields, and invalid integer ranges; all 40 `config-manifest.json` cases
  and 8 `configuration.json` scenarios run through `contract04.portable`.
  Preflight resolves required MCP bindings, capability requirements and extension
  plans before opening transports; absent optional MCP bindings record an explicit
  skip, present mismatches reject; candidate-owned transports close on partial or
  later extension failure and teardown with bounded cleanup diagnostics preserving
  the primary error; borrowed host resources are not closed; run revisions pin
  the effective input hash. Legacy `0.3.0` loader isolation is verified.
- DELEG4-01..06: all 17 `delegation.json` traces run on native boundaries, plus
  11 real-Agent suites covering shared root budgets, immutable depth, frozen
  scope and host ceiling, inherited parent policy plus narrowing child policy,
  private reservation argument snapshots, pre-dispatch release, non-refunded
  started/failed calls, descendant cancellation, queued cancellation before runner
  entry, in-flight cancellation propagation, and atomic thread-based concurrent
  admission with exact capacity (4 admitted, 20 denied, zero oversubscription).
- Packaged artifact: `tests/run_spec04_artifact_consumer.py` stages the canonical
  Zig package source, manifests, active `spec/contract-0.4.0` fixtures and
  `spec/portable-config` fixtures outside the checkout, builds an isolated
  consumer against only the staged package, runs the full suite, performs a
  staged `contract04/delegation.zig` omission negative control (fresh build
  cache), and restores to pass. Default mode builds a native executable for
  GitHub CI; `--no-exe` / `PRAXO_NO_EXE=1` uses a shared library plus `ctypes`
  and asserts no `.exe` exists.
