const std = @import("std");
const agent = @import("agent.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const schema = @import("contract04/schema.zig");
const strict = @import("contract04/strict_json.zig");
const portable = @import("contract04/portable.zig");
const sync = @import("contract04/sync.zig");
const support = @import("spec04_support.zig");

const Allocator = std.mem.Allocator;

const EventLog = struct {
    mutex: sync.Mutex = .{},
    items: [64][]const u8 = undefined,
    count: usize = 0,

    fn add(self: *EventLog, text: []const u8) void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.count < self.items.len) {
            self.items[self.count] = text;
            self.count += 1;
        }
    }

    fn expectEvents(self: *EventLog, expected: []const []const u8) !void {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (self.count != expected.len) {
            std.debug.print("events count {d} expected {d}\n", .{ self.count, expected.len });
            for (self.items[0..self.count]) |item| std.debug.print("  event: {s}\n", .{item});
            return error.EventCountMismatch;
        }
        for (expected, 0..) |text, index| {
            if (!std.mem.eql(u8, self.items[index], text)) {
                std.debug.print("event {d}: {s} expected {s}\n", .{ index, self.items[index], text });
                return error.EventMismatch;
            }
        }
    }
};

const ResBox = struct {
    label: []const u8,
};

const PlanCtxWithAlloc = struct {
    id: []const u8,
    log: *EventLog,
    allocator: Allocator,
    fail_open: bool = false,
    close_fail: bool = false,
    open_delay_ms: i64 = 0,
    close_delay_ms: i64 = 0,
    late_label: []const u8 = "",
    log_open: bool = true,
};

fn delayedOpen(ctx_ptr: ?*anyopaque, allocator: Allocator, resource_out: *?*anyopaque, partial_out: *?*anyopaque) anyerror!void {
    const self: *PlanCtxWithAlloc = @ptrCast(@alignCast(ctx_ptr.?));
    if (self.open_delay_ms > 0) {
        sync.sleepMs(self.open_delay_ms);
        const label = if (self.late_label.len > 0) self.late_label else self.id;
        const box = try allocator.create(ResBox);
        box.* = .{ .label = label };
        resource_out.* = @ptrCast(box);
        return;
    }
    if (self.log_open) {
        if (std.fmt.allocPrint(self.allocator, "open:{s}", .{self.id})) |text| {
            self.log.add(text);
        } else |_| {}
    }
    const box = try allocator.create(ResBox);
    box.* = .{ .label = if (self.late_label.len > 0) self.late_label else self.id };
    if (self.fail_open) {
        partial_out.* = @ptrCast(box);
        return error.OpenFailed;
    }
    resource_out.* = @ptrCast(box);
}

fn delayedClose(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
    const self: *PlanCtxWithAlloc = @ptrCast(@alignCast(ctx));
    const box: *ResBox = @ptrCast(@alignCast(resource));
    if (self.close_delay_ms > 0) sync.sleepMs(self.close_delay_ms);
    if (std.fmt.allocPrint(self.allocator, "late-close:{s}", .{box.label})) |text| {
        self.log.add(text);
    } else |_| {}
    if (self.close_fail) return error.CloseFailed;
}

fn closeLabelled(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
    const self: *PlanCtxWithAlloc = @ptrCast(@alignCast(ctx));
    const box: *ResBox = @ptrCast(@alignCast(resource));
    if (std.fmt.allocPrint(self.allocator, "close:{s}", .{box.label})) |text| {
        self.log.add(text);
    } else |_| {}
    if (self.close_fail) return error.CloseFailed;
}

fn closeDelayClose(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
    _ = resource;
    const self: *PlanCtxWithAlloc = @ptrCast(@alignCast(ctx));
    if (self.close_delay_ms > 0) sync.sleepMs(self.close_delay_ms);
    if (std.fmt.allocPrint(self.allocator, "close", .{})) |text| {
        self.log.add(text);
    } else |_| {}
    if (self.close_fail) return error.CloseFailed;
}

const PlanEntry = struct {
    key: []const u8,
    plan: portable.McpPlan,
};

const PlannerCtx = struct {
    entries: []const PlanEntry,
    fn plan(ctx: *anyopaque, id: []const u8, binding: []const u8) anyerror!?portable.McpPlan {
        const self: *PlannerCtx = @ptrCast(@alignCast(ctx));
        for (self.entries) |entry| {
            if (std.mem.eql(u8, entry.key, id) or std.mem.eql(u8, entry.key, binding)) return entry.plan;
        }
        return null;
    }
};

const ExtCtx = struct {
    log: *EventLog,
    allocator: Allocator,
    fail_activate: bool = false,
    fail_cleanup: bool = false,

    fn plan(ctx: *anyopaque, id: []const u8, _: json.Json) anyerror!portable.ExtensionPlan {
        const self: *ExtCtx = @ptrCast(@alignCast(ctx));
        self.log.add(try std.fmt.allocPrint(self.allocator, "plan:{s}", .{id}));
        return .{ .id = id, .version = "1.0.0", .digest = "test" };
    }

    fn verify(ctx: *anyopaque, plan_value: portable.ExtensionPlan) anyerror!bool {
        const self: *ExtCtx = @ptrCast(@alignCast(ctx));
        self.log.add(try std.fmt.allocPrint(self.allocator, "verify:{s}", .{plan_value.id}));
        return true;
    }

    fn install(ctx: *anyopaque, allocator: Allocator, plan_value: portable.ExtensionPlan) anyerror!?*anyopaque {
        const self: *ExtCtx = @ptrCast(@alignCast(ctx));
        self.log.add(try std.fmt.allocPrint(self.allocator, "install:{s}", .{plan_value.id}));
        const box = try allocator.create(ResBox);
        box.* = .{ .label = plan_value.id };
        return @ptrCast(box);
    }

    fn activate(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
        const self: *ExtCtx = @ptrCast(@alignCast(ctx));
        const box: *ResBox = @ptrCast(@alignCast(resource));
        self.log.add(try std.fmt.allocPrint(self.allocator, "activate:{s}", .{box.label}));
        if (self.fail_activate) return error.ActivateFailed;
    }

    fn cleanup(ctx: *anyopaque, resource: *anyopaque) anyerror!void {
        const self: *ExtCtx = @ptrCast(@alignCast(ctx));
        const box: *ResBox = @ptrCast(@alignCast(resource));
        self.log.add(try std.fmt.allocPrint(self.allocator, "cleanup:{s}", .{box.label}));
        if (self.fail_cleanup) return error.CleanupFailed;
    }

    fn installer(self: *ExtCtx) portable.ExtensionInstaller {
        return .{
            .plan_ctx = self,
            .plan_fn = plan,
            .verify_ctx = self,
            .verify_fn = verify,
            .install_ctx = self,
            .install_fn = install,
            .activate_ctx = self,
            .activate_fn = activate,
            .cleanup_ctx = self,
            .cleanup_fn = cleanup,
        };
    }
};

const ModelHost = struct {
    model_value: agent.Model,
    fn make(ctx: *anyopaque, _: []const u8, _: []const u8, _: portable.ModelHints) anyerror!agent.Model {
        const self: *ModelHost = @ptrCast(@alignCast(ctx));
        return self.model_value;
    }
};

const PolicyHost = struct {
    fn make(_: *anyopaque, _: []const u8) anyerror!agent.PolicyFn {
        return support.allowPolicy;
    }
};

const ToolSlotHost = struct {
    tool: agent.Tool,
    fn make(ctx: *anyopaque, name: []const u8, _: []const u8) anyerror!agent.Tool {
        const self: *ToolSlotHost = @ptrCast(@alignCast(ctx));
        if (!std.mem.eql(u8, self.tool.name, name)) return error.ToolNameMismatch;
        return self.tool;
    }
};

fn baseBindings(
    model_host: *ModelHost,
    tool_host: ?*anyopaque,
    tool_fn: ?portable.ToolFactory,
    planner: ?*PlannerCtx,
    extensions: ?*ExtCtx,
) portable.Bindings {
    return .{
        .model_ctx = model_host,
        .model_fn = ModelHost.make,
        .tool_ctx = tool_host,
        .tool_fn = tool_fn,
        .policy_ctx = model_host,
        .policy_fn = PolicyHost.make,
        .capabilities = &.{"final-tool-reauthorization"},
        .mcp_ctx = planner,
        .mcp_planner_fn = if (planner != null) PlannerCtx.plan else null,
        .supports_extension_ctx = if (extensions) |ext| @as(?*anyopaque, ext) else null,
        .supports_extension_fn = if (extensions != null) struct {
            fn supported(_: *anyopaque, _: []const u8) bool {
                return true;
            }
        }.supported else null,
        .installer = if (extensions) |ext| ext.installer() else null,
    };
}

fn withServers(allocator: Allocator, ids: []const []const u8, with_extension: bool) ![]u8 {
    var servers = std.json.Array.init(allocator);
    for (ids) |id| {
        var server = std.json.ObjectMap.empty;
        try server.put(allocator, "id", .{ .string = try std.fmt.allocPrint(allocator, "{s}.v1", .{id}) });
        try server.put(allocator, "binding", .{ .string = try std.fmt.allocPrint(allocator, "mcp.{s}.v1", .{id}) });
        try server.put(allocator, "transport", .{ .string = "host-bound" });
        var caps = std.json.Array.init(allocator);
        try caps.append(.{ .string = "tools.list" });
        try caps.append(.{ .string = "tools.call" });
        try server.put(allocator, "capabilities", .{ .array = caps });
        try servers.append(.{ .object = server });
    }
    var doc = try json.parse(allocator, try spec04_configuration.minimal04Text(allocator, &.{}));
    try doc.object.put(allocator, "mcpServers", .{ .array = servers });
    if (with_extension) {
        var ext = std.json.ObjectMap.empty;
        try ext.put(allocator, "id", .{ .string = "middleware.test.v1" });
        var extensions = std.json.Array.init(allocator);
        try extensions.append(.{ .object = ext });
        try doc.object.put(allocator, "extensions", .{ .array = extensions });
    }
    return json.stringify(allocator, doc);
}

const spec04_configuration = @import("spec04_configuration.zig");

pub fn runLifecycleSuite(allocator: Allocator, spec_root: []const u8) !void {
    _ = spec_root;
    const static_model = try support.StaticModel.init(allocator, "done");
    var model_host = ModelHost{ .model_value = static_model.model() };
    var tests: usize = 0;

    // 1. Partial open rollback with cleanup failure preserving primary error.
    {
        const log = try allocator.create(EventLog);
        log.* = .{};
        var ctx_a = PlanCtxWithAlloc{ .id = "a", .log = log, .allocator = allocator };
        var ctx_b = PlanCtxWithAlloc{ .id = "b", .log = log, .allocator = allocator, .fail_open = true, .close_fail = true };
        const plan_a = portable.McpPlan{
            .id = "a.v1",
            .binding = "mcp.a.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_a,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_a,
            .close_fn = closeLabelled,
        };
        const plan_b = portable.McpPlan{
            .id = "b.v1",
            .binding = "mcp.b.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_b,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_b,
            .close_fn = closeLabelled,
        };
        const entries = [_]PlanEntry{
            .{ .key = "mcp.a.v1", .plan = plan_a },
            .{ .key = "mcp.b.v1", .plan = plan_b },
        };
        var planner = PlannerCtx{ .entries = &entries };
        const bindings = baseBindings(&model_host, null, null, &planner, null);
        const doc = try withServers(allocator, &.{ "a", "b" }, false);
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{});
        switch (assembled) {
            .ok => return error.ExpectedPartialFailure,
            .failed => |failure| {
                try support.check(std.mem.eql(u8, failure.primaryCode(), "CONFIG_BINDING_UNRESOLVED"), "partial primary code");
                var cleanup_failed = false;
                for (failure.cleanup_diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.code, "CONFIG_CLEANUP_FAILED")) cleanup_failed = true;
                }
                try support.check(cleanup_failed, "primary preserved through rollback failure");
            },
        }
        try log.expectEvents(&.{ "open:a", "open:b", "close:b", "close:a" });
        tests += 1;
    }

    // 2. Extension activation failure triggers reverse cleanup after preflight.
    {
        const log = try allocator.create(EventLog);
        log.* = .{};
        var ctx_a = PlanCtxWithAlloc{ .id = "a", .log = log, .allocator = allocator };
        var ctx_b = PlanCtxWithAlloc{ .id = "b", .log = log, .allocator = allocator };
        const plan_a = portable.McpPlan{
            .id = "a.v1",
            .binding = "mcp.a.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_a,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_a,
            .close_fn = closeLabelled,
        };
        const plan_b = portable.McpPlan{
            .id = "b.v1",
            .binding = "mcp.b.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_b,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_b,
            .close_fn = closeLabelled,
        };
        const entries = [_]PlanEntry{
            .{ .key = "mcp.a.v1", .plan = plan_a },
            .{ .key = "mcp.b.v1", .plan = plan_b },
        };
        var planner = PlannerCtx{ .entries = &entries };
        var ext = ExtCtx{ .log = log, .allocator = allocator, .fail_activate = true };
        const bindings = baseBindings(&model_host, null, null, &planner, &ext);
        const doc = try withServers(allocator, &.{ "a", "b" }, true);
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{});
        switch (assembled) {
            .ok => return error.ExpectedExtensionFailure,
            .failed => |failure| {
                try support.check(std.mem.eql(u8, failure.primaryCode(), "CONFIG_EXTENSION_UNRESOLVED"), "activation primary code");
            },
        }
        try log.expectEvents(&.{
            "plan:middleware.test.v1", "verify:middleware.test.v1",
            "open:a", "open:b",
            "install:middleware.test.v1", "activate:middleware.test.v1",
            "cleanup:middleware.test.v1", "close:b", "close:a",
        });
        tests += 1;
    }

    // 3. Unsupported required extension preflight before any open.
    {
        const log = try allocator.create(EventLog);
        log.* = .{};
        var ctx_a = PlanCtxWithAlloc{ .id = "a", .log = log, .allocator = allocator };
        var ctx_b = PlanCtxWithAlloc{ .id = "b", .log = log, .allocator = allocator };
        const plan_a = portable.McpPlan{
            .id = "a.v1",
            .binding = "mcp.a.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_a,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_a,
            .close_fn = closeLabelled,
        };
        const plan_b = portable.McpPlan{
            .id = "b.v1",
            .binding = "mcp.b.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_b,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_b,
            .close_fn = closeLabelled,
        };
        const entries = [_]PlanEntry{
            .{ .key = "mcp.a.v1", .plan = plan_a },
            .{ .key = "mcp.b.v1", .plan = plan_b },
        };
        var planner = PlannerCtx{ .entries = &entries };
        var bindings = baseBindings(&model_host, null, null, &planner, null);
        bindings.supports_extension_ctx = &bindings;
        bindings.supports_extension_fn = struct {
            fn supported(_: *anyopaque, _: []const u8) bool {
                return false;
            }
        }.supported;
        const doc = try withServers(allocator, &.{ "a", "b" }, true);
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{});
        switch (assembled) {
            .ok => return error.ExpectedUnsupportedExtension,
            .failed => |failure| {
                try support.check(std.mem.eql(u8, failure.primaryCode(), "CONFIG_EXTENSION_UNSUPPORTED"), "preflight missing extension");
            },
        }
        try support.check(log.count == 0, "no transports opened before complete preflight");
        tests += 1;
    }

    // 4. Borrowed resources untouched; repeated releases close once; revision pinned.
    {
        const log = try allocator.create(EventLog);
        log.* = .{};
        var ctx_a = PlanCtxWithAlloc{ .id = "a", .log = log, .allocator = allocator };
        var borrowed: u32 = 7;
        const plan_a = portable.McpPlan{
            .id = "a.v1",
            .binding = "mcp.a.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx_a,
            .open_fn = delayedOpen,
            .close_ctx = &ctx_a,
            .close_fn = closeLabelled,
        };
        const plan_b = portable.McpPlan{
            .id = "b.v1",
            .binding = "mcp.b.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .borrowed = @ptrCast(&borrowed),
        };
        const entries = [_]PlanEntry{
            .{ .key = "mcp.a.v1", .plan = plan_a },
            .{ .key = "mcp.b.v1", .plan = plan_b },
        };
        var planner = PlannerCtx{ .entries = &entries };
        const bindings = baseBindings(&model_host, null, null, &planner, null);
        const doc = try withServers(allocator, &.{ "a", "b" }, false);
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{});
        const handle = switch (assembled) {
            .ok => |value| value,
            .failed => |failure| {
                std.debug.print("borrowed assembly failed {s}\n", .{failure.primaryCode()});
                return error.ExpectedAssemblySuccess;
            },
        };
        try support.check(handle.revision.len == 64 and handle.definition_digest.len == 64, "run revision pinned");
        const outcome = try handle.run(allocator, .{ .id = "revision" }, "go");
        switch (outcome) {
            .ok => |result| try support.check(std.mem.eql(u8, result.output, "done"), "assembly runs"),
            .failed => return error.ExpectedRunSuccess,
        }
        _ = handle.close();
        _ = handle.release();
        _ = handle.dispose();
        try log.expectEvents(&.{ "open:a", "close:a" });
        const closed_outcome = try handle.run(allocator, .{ .id = "closed" }, "go");
        var closed_rejected = false;
        switch (closed_outcome) {
            .failed => |failure| closed_rejected = std.mem.eql(u8, failure.code, "AGENT_INVALID_OPTIONS"),
            .ok => {},
        }
        try support.check(closed_rejected, "released handle cannot run");
        tests += 1;
    }

    // 5. Bounded open timeout; late resource still closed once.
    {
        const log = try allocator.create(EventLog);
        log.* = .{};
        var ctx = PlanCtxWithAlloc{
            .id = "a",
            .log = log,
            .allocator = allocator,
            .open_delay_ms = 40,
            .late_label = "late",
        };
        const plan = portable.McpPlan{
            .id = "a.v1",
            .binding = "mcp.a.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx,
            .open_fn = delayedOpen,
            .close_ctx = &ctx,
            .close_fn = delayedClose,
        };
        const entries = [_]PlanEntry{
            .{ .key = "mcp.a.v1", .plan = plan },
        };
        var planner = PlannerCtx{ .entries = &entries };
        const bindings = baseBindings(&model_host, null, null, &planner, null);
        const doc = try withServers(allocator, &.{"a"}, false);
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{ .open_timeout_ms = 5, .cleanup_timeout_ms = 5 });
        switch (assembled) {
            .ok => return error.ExpectedOpenTimeout,
            .failed => |failure| {
                try support.check(std.mem.eql(u8, failure.primaryCode(), "CONFIG_BINDING_UNRESOLVED"), "open timeout primary");
                var incomplete = false;
                for (failure.cleanup_diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.code, "CONFIG_CLEANUP_INCOMPLETE")) incomplete = true;
                }
                try support.check(incomplete, "bounded open and cleanup timeout");
            },
        }
        sync.sleepMs(90);
        try log.expectEvents(&.{"late-close:late"});
        tests += 1;
    }

    // 6. Bounded teardown never duplicates close.
    {
        const log = try allocator.create(EventLog);
        log.* = .{};
        var ctx = PlanCtxWithAlloc{ .id = "a", .log = log, .allocator = allocator, .close_delay_ms = 40, .log_open = false };
        const plan = portable.McpPlan{
            .id = "a.v1",
            .binding = "mcp.a.v1",
            .capabilities = &.{ "tools.list", "tools.call" },
            .open_ctx = &ctx,
            .open_fn = delayedOpen,
            .close_ctx = &ctx,
            .close_fn = closeDelayClose,
        };
        const entries = [_]PlanEntry{
            .{ .key = "mcp.a.v1", .plan = plan },
        };
        var planner = PlannerCtx{ .entries = &entries };
        const bindings = baseBindings(&model_host, null, null, &planner, null);
        const doc = try withServers(allocator, &.{"a"}, false);
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{
            .open_timeout_ms = 1000,
            .cleanup_timeout_ms = 5,
        });
        const handle = switch (assembled) {
            .ok => |value| value,
            .failed => return error.ExpectedAssemblySuccess,
        };
        const diag1 = handle.close();
        var teardown_incomplete = false;
        for (diag1) |diagnostic| {
            if (std.mem.eql(u8, diagnostic.code, "CONFIG_CLEANUP_INCOMPLETE")) teardown_incomplete = true;
        }
        try support.check(teardown_incomplete, "bounded teardown diagnostics");
        _ = handle.close();
        sync.sleepMs(90);
        try log.expectEvents(&.{"close"});
        tests += 1;
    }

    // 7. Assembly-time tool identity snapshot.
    {
        var original: usize = 0;
        var replaced: usize = 0;
        const old_tool = agent.Tool{
            .ctx = &original,
            .name = "read",
            .description = "read",
            .invokeFn = struct {
                fn invoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
                    const ptr: *usize = @ptrCast(@alignCast(ctx));
                    ptr.* += 1;
                    return .{ .string = "old" };
                }
            }.invoke,
        };
        const new_tool = agent.Tool{
            .ctx = &replaced,
            .name = "read",
            .description = "read",
            .invokeFn = struct {
                fn invoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
                    const ptr: *usize = @ptrCast(@alignCast(ctx));
                    ptr.* += 1;
                    return .{ .string = "new" };
                }
            }.invoke,
        };
        var slot = ToolSlotHost{ .tool = old_tool };
        const script_text = "[{\"toolCalls\":[{\"id\":\"c1\",\"name\":\"read\",\"arguments\":{\"value\":\"x\"}}]},{\"content\":\"done\"}]";
        const script_model = try support.ScriptModel.init(allocator, try json.parse(allocator, script_text));
        var run_model_host = ModelHost{ .model_value = script_model.model() };
        const bindings = baseBindings(&run_model_host, &slot, ToolSlotHost.make, null, null);
        const doc = try spec04_configuration.minimal04Text(allocator, &.{"read"});
        const assembled = portable.assembleBytes(allocator, doc, bindings, .{});
        const handle = switch (assembled) {
            .ok => |value| value,
            .failed => |failure| {
                std.debug.print("identity assembly failed {s}\n", .{failure.primaryCode()});
                return error.ExpectedIdentityAssembly;
            },
        };
        slot.tool = new_tool;
        _ = try handle.run(allocator, .{ .id = "frozen" }, "go");
        try support.check(original == 1 and replaced == 0, "assembly-time tool identity snapshot");
        _ = handle.close();
        tests += 1;
    }

    // 8. Strict numeric validation, nested non-finite rejection, bounded input.
    {
        const minimal_text = try spec04_configuration.minimal04Text(allocator, &.{});
        for ([_][]const u8{ "maxSteps", "timeoutMs" }) |field| {
            for ([_][]const u8{ "true", "0", "-1", "1.5", "2147483648" }) |token| {
                var raw = minimal_text;
                if (std.mem.eql(u8, field, "maxSteps")) {
                    const needle = "\"governance\":";
                    const replacement = try std.fmt.allocPrint(allocator, "\"limits\":{{\"maxSteps\":{s}}},\"governance\":", .{token});
                    const idx = std.mem.indexOf(u8, raw, needle) orelse return error.MissingGovernanceField;
                    raw = try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ raw[0..idx], replacement, raw[idx + needle.len ..] });
                } else {
                    const needle = "\"adapter\":";
                    const replacement = try std.fmt.allocPrint(allocator, "\"timeoutMs\":{s},\"adapter\":", .{token});
                    const idx = std.mem.indexOf(u8, raw, needle) orelse return error.MissingAdapterField;
                    raw = try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ raw[0..idx], replacement, raw[idx + needle.len ..] });
                }
                const diagnostics = schema.validateBytes(allocator, raw, false);
                var schema_invalid = false;
                for (diagnostics) |diagnostic| {
                    if (std.mem.eql(u8, diagnostic.code, "CONFIG_SCHEMA_INVALID")) schema_invalid = true;
                }
                try support.checkFmt(schema_invalid, "strict numeric {s}/{s}", .{ field, token });
            }
        }
        for ([_][]const u8{ "NaN", "Infinity", "-Infinity", "1e999", "999999999999999999999999" }) |token| {
            const needle = "\"agent\":";
            const replacement = try std.fmt.allocPrint(allocator, "\"extensions\":[{{\"id\":\"middleware.test.v1\",\"config\":{{\"nested\":[{s}]}}}}],\"agent\":", .{token});
            const idx = std.mem.indexOf(u8, minimal_text, needle) orelse return error.MissingAgentField;
            const raw = try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ minimal_text[0..idx], replacement, minimal_text[idx + needle.len ..] });
            const diagnostics = schema.validateBytes(allocator, raw, false);
            var json_invalid = false;
            for (diagnostics) |diagnostic| {
                if (std.mem.eql(u8, diagnostic.code, "CONFIG_JSON_INVALID")) json_invalid = true;
            }
            try support.checkFmt(json_invalid, "nested invalid numeric token {s}", .{token});
        }
        const oversized = try allocator.alloc(u8, (1 << 20) + 1);
        @memset(oversized, ' ');
        const oversized_diags = schema.validateBytes(allocator, oversized, false);
        var too_large = false;
        for (oversized_diags) |diagnostic| {
            if (std.mem.eql(u8, diagnostic.code, "CONFIG_JSON_TOO_LARGE")) too_large = true;
        }
        try support.check(too_large, "bounded UTF-8 input");
        tests += 1;
    }

    try support.check(tests == 8, "lifecycle test count");
    std.debug.print("SPEC04 config lifecycle/strictness tests={d} passed\n", .{tests});
}
