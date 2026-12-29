const std = @import("std");
const agent = @import("agent.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const delegation = @import("contract04/delegation.zig");
const sync04 = @import("contract04/sync.zig");
const support = @import("spec04_support.zig");

const Allocator = std.mem.Allocator;

const EffectsBox = struct {
    value: std.atomic.Value(i64) = std.atomic.Value(i64).init(0),

    fn inc(self: *EffectsBox) void {
        _ = self.value.fetchAdd(1, .seq_cst);
    }

    fn get(self: *const EffectsBox) i64 {
        return self.value.load(.seq_cst);
    }
};

fn toolInvoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
    const effects: *EffectsBox = @ptrCast(@alignCast(ctx));
    effects.inc();
    return .{ .string = "ok" };
}

fn registerEffectTool(registry: *agent.Registry, name: []const u8, effects: *EffectsBox) !void {
    try registry.register(.{
        .ctx = effects,
        .name = name,
        .description = name,
        .invokeFn = toolInvoke,
    });
}

const CallbackModel = struct {
    ctx: *anyopaque,
    callback: *const fn (ctx: *anyopaque, request: models.Request) anyerror!models.Response,

    fn model(self: *CallbackModel) agent.Model {
        return .{ .ctx = self, .generateFn = generateFn };
    }

    fn generateFn(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *CallbackModel = @ptrCast(@alignCast(ctx));
        return self.callback(self.ctx, request);
    }
};

const BadModelCtx = struct {
    entered: *usize,
};

fn badModelGenerate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
    const self: *BadModelCtx = @ptrCast(@alignCast(ctx));
    self.entered.* += 1;
    return error.ModelFailed;
}

fn siblingModelGenerate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
    const self: *BadModelCtx = @ptrCast(@alignCast(ctx));
    self.entered.* += 1;
    return .{ .message = .{ .role = models.ASSISTANT, .content = "no" } };
}

const CancelModelCtx = struct {
    manager: *delegation.Delegation,
};

fn cancelModelGenerate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
    const self: *CancelModelCtx = @ptrCast(@alignCast(ctx));
    _ = self.manager.cancel(self.manager.root());
    return .{ .message = .{ .role = models.ASSISTANT, .content = "remote completed" } };
}

const ConcurrentModelCtx = struct {
    entered: *std.atomic.Value(i64),
};

const BlockingModelCtx = struct {
    entered: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    release: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),
    calls: std.atomic.Value(i64) = std.atomic.Value(i64).init(0),
};

fn blockingModelGenerate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
    const self: *BlockingModelCtx = @ptrCast(@alignCast(ctx));
    _ = self.calls.fetchAdd(1, .seq_cst);
    self.entered.store(true, .seq_cst);
    while (!self.release.load(.seq_cst)) std.Thread.yield() catch {};
    return .{ .message = .{ .role = models.ASSISTANT, .content = "late output" } };
}

fn concurrentModelGenerate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
    const self: *ConcurrentModelCtx = @ptrCast(@alignCast(ctx));
    _ = self.entered.fetchAdd(1, .seq_cst);
    return .{ .message = .{ .role = models.ASSISTANT, .content = "ok" } };
}

const InheritedPolicy = struct {
    error_backend: bool,
    fn result(ctx: *anyopaque, action: models.Action) anyerror!models.Decision {
        const self: *InheritedPolicy = @ptrCast(@alignCast(ctx));
        if (std.mem.eql(u8, action.kind, "tool.invoke")) {
            if (self.error_backend) return error.PolicyError;
            return .{ .allowed = false, .reason = "parent denied" };
        }
        return .{ .allowed = true };
    }
};

fn textPolicy(_: *anyopaque, action: models.Action) models.Decision {
    if (!std.mem.eql(u8, action.kind, "tool.invoke")) return .{ .allowed = true };
    const arguments = action.arguments orelse return .{ .allowed = false, .reason = "denied" };
    const text = json.string(arguments, "text") orelse "";
    return .{ .allowed = std.mem.eql(u8, text, "hello"), .reason = "denied" };
}

const EditDecisionCtx = struct {
    args: json.Json,
};

fn editDecide(ctx: *anyopaque, _: agent.Interrupt) agent.InterruptDecision {
    const self: *EditDecisionCtx = @ptrCast(@alignCast(ctx));
    return .{ .action = agent.INTERRUPT_EDIT, .arguments = self.args };
}

fn manager04(
    allocator: Allocator,
    registry: ?*agent.Registry,
    children: i64,
    models_limit: i64,
    tools_limit: i64,
    policies: []const delegation.PolicyEntry,
    denied: []const []const u8,
    policy_error: bool,
    workers: usize,
) !*delegation.Delegation {
    var limits = std.json.ObjectMap.empty;
    try limits.put(allocator, "childRuns", .{ .integer = children });
    try limits.put(allocator, "modelCalls", .{ .integer = models_limit });
    try limits.put(allocator, "toolCalls", .{ .integer = tools_limit });
    const all_tools = [_][]const u8{ "read", "write" };
    const delegable = [_][]const u8{"read"};
    const ceiling = [_][]const u8{ "read", "write" };
    return delegation.Delegation.init(
        allocator,
        .{ .integer = 2 },
        .{ .object = limits },
        &all_tools,
        &delegable,
        &ceiling,
        registry,
        policies,
        denied,
        policy_error,
        workers,
        64,
    );
}

fn oneTool04(allocator: Allocator, name: []const u8) !*support.ScriptModel {
    const script_text = try std.fmt.allocPrint(
        allocator,
        "[{{\"toolCalls\":[{{\"id\":\"c1\",\"name\":\"{s}\",\"arguments\":{{\"text\":\"hello\"}}}}]}},{{\"content\":\"done\"}}]",
        .{name},
    );
    return support.ScriptModel.init(allocator, try json.parse(allocator, script_text));
}

fn staticModel(allocator: Allocator, content: []const u8) !*support.StaticModel {
    return support.StaticModel.init(allocator, content);
}

fn checkConsumed(manager: *delegation.Delegation, children: i64, model_calls: i64, tool_calls: i64, label: []const u8) !void {
    const consumed = manager.consumed();
    if (consumed.child_runs != children or consumed.model_calls != model_calls or consumed.tool_calls != tool_calls) {
        std.debug.print("consumed mismatch {s}: child={d} model={d} tool={d}\n", .{
            label,
            consumed.child_runs,
            consumed.model_calls,
            consumed.tool_calls,
        });
        return error.ConsumedMismatch;
    }
}

pub fn runDelegationAgentSuite(allocator: Allocator, spec_root: []const u8) !void {
    _ = spec_root;
    var tests: usize = 0;
    var effects = try allocator.create(EffectsBox);
    effects.* = .{};
    var registry = agent.Registry.init(allocator);
    try registerEffectTool(&registry, "read", effects);
    try registerEffectTool(&registry, "write", effects);

    // 1. Real Agent child and descendant share root budget.
    {
        const good = try manager04(allocator, &registry, 2, 4, 2, &.{}, &.{}, false, 1);
        const task = try good.launchAgentFromJson(good.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "child" }, "go");
        const first = task.wait(10000);
        try support.check(std.mem.eql(u8, first.state, "completed") and effects.get() == 1, "real Agent child succeeds");
        try checkConsumed(good, 1, 2, 1, "actual model/tool budget");
        const child_node = task.parent();
        try support.check(child_node.depth() == 1, "task exposes parent node");
        const descendant = try good.launchAgentFromJson(child_node, &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "descendant" }, "go");
        const descendant_result = descendant.wait(10000);
        try support.check(std.mem.eql(u8, descendant_result.state, "completed") and effects.get() == 2, "real descendant shares budget");
        try checkConsumed(good, 2, 4, 2, "root ledger shared");
        const untouched = try oneTool04(allocator, "read");
        var denied_launch = false;
        if (good.launchAgentFromJson(good.root(), &.{"read"}, untouched.model(), .{ .id = "overflow" }, "go")) |_| {} else |err| {
            denied_launch = err == error.AgentInvalidOptions;
        }
        try support.check(denied_launch and untouched.calls == 0 and effects.get() == 2, "exhausted admission has no effects");
        tests += 1;
    }

    // 2. Shared actual model limit blocks sibling before model call.
    {
        const budgets = try manager04(allocator, &registry, 2, 2, 1, &.{}, &.{}, false, 1);
        const first = try budgets.launchAgentFromJson(budgets.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "a" }, "go");
        try support.check(std.mem.eql(u8, first.wait(10000).state, "completed"), "first sibling completes");
        const second_model = try oneTool04(allocator, "read");
        const second = try budgets.launchAgentFromJson(budgets.root(), &.{"read"}, second_model.model(), .{ .id = "b" }, "go");
        const blocked = second.wait(10000);
        try support.check(std.mem.eql(u8, blocked.error_code, "AGENT_MODEL_CALL_LIMIT") and second_model.calls == 0, "shared actual model limit");
        tests += 1;
    }

    // 3. Shared tool limit blocks before invocation.
    {
        const tool_budget = try manager04(allocator, &registry, 2, 4, 1, &.{}, &.{}, false, 1);
        const first_tool = try tool_budget.launchAgentFromJson(tool_budget.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "t1" }, "go");
        _ = first_tool.wait(10000);
        const before_effects = effects.get();
        const second_tool = try tool_budget.launchAgentFromJson(tool_budget.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "t2" }, "go");
        const blocked = second_tool.wait(10000);
        try support.check(std.mem.eql(u8, blocked.error_code, "AGENT_TOOL_CALL_LIMIT") and effects.get() == before_effects, "tool limit before actual invocation");
        tests += 1;
    }

    // 4. Inherited parent policy cannot be replaced or bypassed.
    {
        for ([_]bool{ false, true }) |error_backend| {
            var inherited_ctx = InheritedPolicy{ .error_backend = error_backend };
            const inherited_policies = [_]delegation.PolicyEntry{.{ .ctx = &inherited_ctx, .result_func = InheritedPolicy.result }};
            const denied = try manager04(allocator, &registry, 2, 4, 2, &inherited_policies, &.{}, false, 1);
            const current_effects = effects.get();
            const child_policy = [_]delegation.PolicyEntry{.{ .func = support.allowPolicy }};
            const child = try denied.launchAgent(denied.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "deny" }, "go", child_policy[0], null, null, &.{});
            const result = child.wait(10000);
            const expected_code = if (error_backend) "POLICY_ERROR" else "AGENT_POLICY_DENIED";
            if (!std.mem.eql(u8, result.error_code, expected_code) or effects.get() != current_effects) {
                std.debug.print("inherited policy test error_backend={} got={s} expected={s}\n", .{ error_backend, result.error_code, expected_code });
            }
            try support.check(std.mem.eql(u8, result.error_code, expected_code) and effects.get() == current_effects, "inherited policy cannot be replaced");
        }
        tests += 1;
    }

    // 5. Child policy narrows; empty scope is valid; widening denied.
    {
        const narrowed = try manager04(allocator, &registry, 2, 4, 2, &.{}, &.{}, false, 1);
        const deny_entry = [_]delegation.PolicyEntry{.{ .func = support.denyToolsPolicy }};
        const narrow = try narrowed.launchAgent(narrowed.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "narrow" }, "go", deny_entry[0], null, null, &.{});
        try support.check(std.mem.eql(u8, narrow.wait(10000).state, "failed"), "child policy narrows");
        const empty_model = try staticModel(allocator, "empty");
        const empty = try narrowed.launchAgentFromJson(narrowed.root(), &.{}, empty_model.model(), .{ .id = "empty" }, "go");
        const empty_result = empty.wait(10000);
        try support.check(std.mem.eql(u8, empty_result.result.output, "empty"), "empty tool scope is valid");
        const widened = try narrowed.admit(narrowed.root(), &.{"write"}, null, &.{}, null, null);
        try support.check(std.mem.eql(u8, widened.outcome, "scope-denied"), "widening rejected before budget");
        tests += 1;
    }

    // 6. Frozen tool identity across later registry changes.
    {
        const frozen = try manager04(allocator, &registry, 2, 4, 2, &.{}, &.{}, false, 1);
        const replacement_effects = try allocator.create(EffectsBox);
        replacement_effects.* = .{};
        try registerEffectTool(&registry, "read", replacement_effects);
        try registerEffectTool(&registry, "new", replacement_effects);
        const frozen_task = try frozen.launchAgentFromJson(frozen.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "frozen" }, "go");
        try support.check(std.mem.eql(u8, frozen_task.wait(10000).state, "completed") and replacement_effects.get() == 0, "tool identity frozen");
        const widened = try frozen.admit(frozen.root(), &.{"new"}, null, &.{}, null, null);
        try support.check(std.mem.eql(u8, widened.outcome, "scope-denied"), "registry cannot widen");
        tests += 1;
    }

    // 7. Failed dispatch never refunds sibling budget.
    {
        const failed = try manager04(allocator, &registry, 2, 1, 0, &.{}, &.{}, false, 1);
        var entered: usize = 0;
        var bad_ctx = BadModelCtx{ .entered = &entered };
        var bad_model = CallbackModel{ .ctx = &bad_ctx, .callback = badModelGenerate };
        const bad = try failed.launchAgentFromJson(failed.root(), &.{}, bad_model.model(), .{ .id = "bad" }, "go");
        try support.check(std.mem.eql(u8, bad.wait(10000).state, "failed"), "child failure observed");
        var sibling_ctx = BadModelCtx{ .entered = &entered };
        var sibling_model = CallbackModel{ .ctx = &sibling_ctx, .callback = siblingModelGenerate };
        const sibling = try failed.launchAgentFromJson(failed.root(), &.{}, sibling_model.model(), .{ .id = "sibling" }, "go");
        const sibling_result = sibling.wait(10000);
        try support.check(std.mem.eql(u8, sibling_result.state, "failed") and entered == 1 and failed.consumed().model_calls == 1, "failed dispatch never refunds sibling budget");
        tests += 1;
    }

    // 8. Final child HITL edit reauthorized.
    {
        const text_policies = [_]delegation.PolicyEntry{.{ .func = textPolicy }};
        const edited = try manager04(allocator, &registry, 2, 4, 2, &text_policies, &.{}, false, 1);
        const edit_args = try json.parse(allocator, "{\"text\":\"changed\"}");
        var edit_ctx = EditDecisionCtx{ .args = edit_args };
        const handler = agent.InterruptHandler{ .ctx = &edit_ctx, .decideFn = editDecide };
        const interrupt_on = [_][]const u8{"read"};
        const edit_task = try edited.launchAgent(edited.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "edit" }, "go", null, null, handler, &interrupt_on);
        const edit_result = edit_task.wait(10000);
        try support.check(std.mem.eql(u8, edit_result.error_code, "AGENT_POLICY_DENIED") and edited.consumed().tool_calls == 0, "final child HITL edit reauthorized");
        tests += 1;
    }

    // 9. Queued cancellation releases capacity without refunding admission.
    {
        const canceled = try manager04(allocator, &registry, 2, 4, 2, &.{}, &.{}, false, 1);
        canceled.pause();
        const queued_model = try oneTool04(allocator, "read");
        const queued = try canceled.launchAgentFromJson(canceled.root(), &.{"read"}, queued_model.model(), .{ .id = "queued" }, "go");
        _ = canceled.cancel(canceled.root());
        canceled.resumeQueue();
        const queued_result = queued.wait(10000);
        try support.check(std.mem.eql(u8, queued_result.state, "cancelled") and queued_model.calls == 0 and canceled.consumed().child_runs == 1, "queued cancel has zero runner entries");

        var cap_limits = std.json.ObjectMap.empty;
        try cap_limits.put(allocator, "childRuns", .{ .integer = 4 });
        try cap_limits.put(allocator, "modelCalls", .{ .integer = 4 });
        try cap_limits.put(allocator, "toolCalls", .{ .integer = 0 });
        const all_tools = [_][]const u8{ "read", "write" };
        const delegable = [_][]const u8{"read"};
        const ceiling = [_][]const u8{ "read", "write" };
        const cap_manager = try delegation.Delegation.init(allocator, .{ .integer = 2 },
            .{ .object = cap_limits }, &all_tools, &delegable, &ceiling, &registry, &.{}, &.{}, false, 1, 1);
        cap_manager.pause();
        var cap_entered = std.atomic.Value(i64).init(0);
        var cap_ctx = ConcurrentModelCtx{ .entered = &cap_entered };
        var cap_model = CallbackModel{ .ctx = &cap_ctx, .callback = concurrentModelGenerate };
        const cap_first = try cap_manager.launchAgentFromJson(cap_manager.root(), &.{"read"}, cap_model.model(), .{ .id = "cap-1" }, "go");
        const cap_second = try cap_manager.launchAgentFromJson(cap_manager.root(), &.{"read"}, cap_model.model(), .{ .id = "cap-2" }, "go");
        var cap_rejected = false;
        if (cap_manager.launchAgentFromJson(cap_manager.root(), &.{"read"}, cap_model.model(), .{ .id = "cap-3" }, "go")) |_| {} else |err| {
            cap_rejected = err == error.AgentInvalidOptions;
        }
        try support.check(cap_rejected, "queue capacity full before cancel");
        try support.check(std.mem.eql(u8, cap_manager.cancel(cap_first.parent()), "cancelled"), "cancel queued task");
        try support.check(std.mem.eql(u8, cap_first.wait(10000).state, "cancelled"), "queued canceled terminal immediate");
        try checkConsumed(cap_manager, 2, 0, 0, "queued cancel keeps admission debit");
        const cap_replacement = try cap_manager.launchAgentFromJson(cap_manager.root(), &.{"read"}, cap_model.model(), .{ .id = "cap-4" }, "go");
        try checkConsumed(cap_manager, 3, 0, 0, "queue capacity reused after cancel");
        _ = cap_manager.cancel(cap_manager.root());
        cap_manager.resumeQueue();
        try support.check(std.mem.eql(u8, cap_second.wait(10000).state, "cancelled") and std.mem.eql(u8, cap_replacement.wait(10000).state, "cancelled") and cap_ctx.entered.load(.seq_cst) == 0 and cap_manager.consumed().model_calls == 0, "queue reuse has zero runner entries");
        tests += 1;
    }

    // 10. Running cancellation waits for exit and suppresses late result.
    {
        const running = try manager04(allocator, &registry, 2, 4, 2, &.{}, &.{}, false, 1);
        var blocking_ctx = BlockingModelCtx{};
        var blocking_model = CallbackModel{ .ctx = &blocking_ctx, .callback = blockingModelGenerate };
        const running_task = try running.launchAgentFromJson(running.root(), &.{}, blocking_model.model(), .{ .id = "running" }, "go");
        const wait_deadline = sync04.nowMs() + 2000;
        while (!blocking_ctx.entered.load(.seq_cst) and sync04.nowMs() < wait_deadline) sync04.sleepMs(1);
        try support.check(blocking_ctx.entered.load(.seq_cst), "blocking runner entered");
        _ = running.cancel(running.root());
        try support.check(std.mem.eql(u8, running_task.state(), "running"), "running cancel keeps running state");
        try support.check(std.mem.eql(u8, running_task.wait(30).state, "timeout"), "running cancel not terminal before runner exits");
        blocking_ctx.release.store(true, .seq_cst);
        const running_result = running_task.wait(10000);
        try support.check(std.mem.eql(u8, running_result.state, "cancelled") and running_result.result.output.len == 0 and running_result.error_code.len == 0 and blocking_ctx.calls.load(.seq_cst) == 1 and running.consumed().model_calls == 1 and running.consumed().child_runs == 1, "running cancellation suppresses late output/error");
        try support.check(std.mem.eql(u8, running_task.wait(10000).state, "cancelled") and running_task.wait(10000).result.output.len == 0, "single terminal result");

        const terminal = try manager04(allocator, &registry, 2, 4, 2, &.{}, &.{}, false, 1);
        const completed_task = try terminal.launchAgentFromJson(terminal.root(), &.{"read"}, (try oneTool04(allocator, "read")).model(), .{ .id = "terminal" }, "go");
        const completed_result = completed_task.wait(10000);
        try support.check(std.mem.eql(u8, completed_result.state, "completed") and std.mem.eql(u8, completed_result.result.output, "done"), "completed baseline");
        _ = terminal.cancel(completed_task.parent());
        const preserved_completed = completed_task.wait(10000);
        try support.check(std.mem.eql(u8, preserved_completed.state, "completed") and std.mem.eql(u8, preserved_completed.result.output, completed_result.result.output) and preserved_completed.error_code.len == 0, "completed terminal snapshot preserved");

        const failed_terminal = try manager04(allocator, &registry, 2, 1, 0, &.{}, &.{}, false, 1);
        var unused_entered: usize = 0;
        var failed_ctx = BadModelCtx{ .entered = &unused_entered };
        var failed_model = CallbackModel{ .ctx = &failed_ctx, .callback = badModelGenerate };
        const failed_task = try failed_terminal.launchAgentFromJson(failed_terminal.root(), &.{}, failed_model.model(), .{ .id = "failed-terminal" }, "go");
        const failed_result = failed_task.wait(10000);
        try support.check(std.mem.eql(u8, failed_result.state, "failed") and failed_result.error_code.len > 0, "failed baseline");
        _ = failed_terminal.cancel(failed_task.parent());
        const preserved_failed = failed_task.wait(10000);
        try support.check(std.mem.eql(u8, preserved_failed.state, "failed") and std.mem.eql(u8, preserved_failed.error_code, failed_result.error_code), "failed terminal snapshot preserved");
        tests += 1;
    }

    // 11. Concurrent admission exact capacity without oversubscription.
    {
        const concurrent = try manager04(allocator, &registry, 4, 4, 0, &.{}, &.{}, false, 4);
        var entered = std.atomic.Value(i64).init(0);
        var accepted = std.array_list.Managed(*delegation.Task).init(allocator);
        var refused: usize = 0;
        var index: usize = 0;
        while (index < 24) : (index += 1) {
            const ctx = try allocator.create(ConcurrentModelCtx);
            ctx.* = .{ .entered = &entered };
            var callback_model = try allocator.create(CallbackModel);
            callback_model.* = .{ .ctx = ctx, .callback = concurrentModelGenerate };
            const session_id = try std.fmt.allocPrint(allocator, "parallel-{d}", .{index});
            if (concurrent.launchAgentFromJson(concurrent.root(), &.{}, callback_model.model(), .{ .id = session_id }, "go")) |task| {
                try accepted.append(task);
            } else |err| {
                try support.check(err == error.AgentInvalidOptions, "concurrent refusal code");
                refused += 1;
            }
        }
        for (accepted.items) |task| {
            try support.check(std.mem.eql(u8, task.wait(10000).state, "completed"), "concurrent task completed");
        }
        try support.checkFmt(accepted.items.len == 4 and refused == 20 and entered.load(.seq_cst) == 4, "atomic concurrent admission exact capacity: accepted={d} refused={d} entered={d}", .{ accepted.items.len, refused, entered.load(.seq_cst) });
        try checkConsumed(concurrent, 4, 4, 0, "no concurrent oversubscription");
        tests += 1;
    }

    try support.check(tests == 11, "real Agent delegation test count");
    std.debug.print("SPEC04 real Agent tests={d} concurrency=1 admitted=4 denied=20 passed\n", .{tests});
}
