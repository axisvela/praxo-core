const std = @import("std");
const json = @import("json.zig");
const models = @import("models.zig");
const strict = @import("contract04/strict_json.zig");
const delegation = @import("contract04/delegation.zig");
const support = @import("spec04_support.zig");

const Allocator = std.mem.Allocator;

const SnapshotPolicyCtx = struct {
    fn authorize(_: *anyopaque, action: models.Action) models.Decision {
        const arguments = action.arguments orelse return .{ .allowed = false, .reason = "denied" };
        const value = json.string(arguments, "value") orelse "";
        return .{ .allowed = std.mem.eql(u8, value, "original"), .reason = "denied" };
    }
};

pub fn runDelegationSuite(allocator: Allocator, spec_root: []const u8) !void {
    const fixture = try support.delegationFixture(allocator, spec_root);
    const base_root = json.get(fixture, "root") orelse return error.MissingRoot;
    var traces: usize = 0;
    var steps: usize = 0;
    for (json.array(fixture, "cases")) |item| {
        var root = try json.clone(allocator, base_root);
        if (json.get(item, "root")) |override| {
            try strict.mergeObject(allocator, &root, override);
        }
        const manager = delegation.Delegation.initFromRoot(allocator, root, null, &.{}, 1, 64) catch {
            return error.InvalidDelegationRoot;
        };
        var nodes = std.StringHashMap(*delegation.Parent).init(allocator);
        var reservations = std.StringHashMap(*delegation.Reservation).init(allocator);
        try nodes.put("root", manager.root());
        for (json.array(item, "steps")) |step| {
            const id = json.string(step, "id");
            const reservation_id = json.string(step, "reservation");
            const op = json.string(step, "op") orelse "";
            var outcome: []const u8 = "";
            if (std.mem.eql(u8, op, "launch")) {
                const parent_id = json.string(step, "parent") orelse "";
                const parent_node = nodes.get(parent_id);
                const tools = try support.strArray(allocator, step, "tools");
                const denied = try support.strArray(allocator, step, "deniedTools");
                const admission = try manager.admit(parent_node, tools, id, denied, null, step);
                outcome = admission.outcome;
                if (admission.parent != null and id != null) {
                    try nodes.put(id.?, admission.parent.?);
                }
            } else if (std.mem.eql(u8, op, "reserve")) {
                const node = if (id) |value| nodes.get(value) else null;
                const unit = json.string(step, "unit") orelse "";
                const tool = json.string(step, "tool") orelse "";
                const key = reservation_id orelse "";
                const result = try manager.reserve(node, unit, key, tool, null, false);
                outcome = result.outcome;
                if (result.reservation != null and reservation_id != null) {
                    try reservations.put(reservation_id.?, result.reservation.?);
                }
            } else if (std.mem.eql(u8, op, "dispatch")) {
                const reservation = if (reservation_id) |value| reservations.get(value) else null;
                outcome = manager.dispatch(reservation);
            } else if (std.mem.eql(u8, op, "release")) {
                const reservation = if (reservation_id) |value| reservations.get(value) else null;
                outcome = manager.release(reservation);
            } else if (std.mem.eql(u8, op, "cancel")) {
                const node = if (id) |value| nodes.get(value) else null;
                outcome = manager.cancel(node);
            } else if (std.mem.eql(u8, op, "call")) {
                const node = if (id) |value| nodes.get(value) else null;
                const unit = json.string(step, "unit") orelse "";
                const tool = json.string(step, "tool") orelse "";
                outcome = try manager.call(node, unit, tool, null, false);
            } else {
                std.debug.print("unknown trace operation {s}\n", .{op});
                return error.UnknownTraceOperation;
            }
            const expected_outcome = json.string(step, "expect") orelse "";
            if (!std.mem.eql(u8, outcome, expected_outcome)) {
                std.debug.print("trace {s} step {d} op={s} got={s} want={s}\n", .{
                    json.string(item, "id") orelse "",
                    steps,
                    op,
                    outcome,
                    expected_outcome,
                });
                return error.TraceOutcomeMismatch;
            }
            steps += 1;
        }
        const consumed = manager.consumed();
        var consumed_map = std.json.ObjectMap.empty;
        try consumed_map.put(allocator, "childRuns", .{ .integer = consumed.child_runs });
        try consumed_map.put(allocator, "modelCalls", .{ .integer = consumed.model_calls });
        try consumed_map.put(allocator, "toolCalls", .{ .integer = consumed.tool_calls });
        var observed_map = std.json.ObjectMap.empty;
        try observed_map.put(allocator, "effects", .{ .integer = manager.effects() });
        try observed_map.put(allocator, "consumed", .{ .object = consumed_map });
        const expected = json.get(item, "expect") orelse return error.MissingExpect;
        if (!json.equals(.{ .object = observed_map }, expected)) {
            std.debug.print("trace {s} totals mismatch effects={d}\n", .{ json.string(item, "id") orelse "", manager.effects() });
            return error.TraceTotalsMismatch;
        }
        traces += 1;
    }
    try support.check(traces == 17, "17 native delegation traces");
    std.debug.print("SPEC04 delegation traces={d} steps={d} passed\n", .{ traces, steps });

    var checks: usize = 0;
    const invalid_limits = [_][]const u8{
        "{}",
        "{\"childRuns\":1,\"modelCalls\":1}",
        "{\"childRuns\":true,\"modelCalls\":1,\"toolCalls\":1}",
        "{\"childRuns\":1.0,\"modelCalls\":1,\"toolCalls\":1}",
        "{\"childRuns\":-1,\"modelCalls\":1,\"toolCalls\":1}",
        "{\"childRuns\":2147483648,\"modelCalls\":1,\"toolCalls\":1}",
        "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1,\"other\":1}",
    };
    for (invalid_limits) |limits_text| {
        const limits = try json.parse(allocator, limits_text);
        const result = delegation.Delegation.init(allocator, .{ .integer = 1 }, limits, &.{}, &.{}, &.{}, null, &.{}, &.{}, false, 1, 64);
        var rejected = false;
        if (result) |_| {} else |err| {
            rejected = err == error.AgentInvalidOptions;
        }
        try support.checkFmt(rejected, "invalid explicit root limits {s}", .{limits_text});
        checks += 1;
    }
    const invalid_depths = [_]json.Json{
        .{ .null = {} },
        .{ .bool = true },
        .{ .float = 0.5 },
        .{ .integer = -1 },
        .{ .integer = 2147483648 },
    };
    for (invalid_depths) |depth| {
        const limits = try json.parse(allocator, "{\"childRuns\":0,\"modelCalls\":0,\"toolCalls\":0}");
        const result = delegation.Delegation.init(allocator, depth, limits, &.{}, &.{}, &.{}, null, &.{}, &.{}, false, 1, 64);
        var rejected = false;
        if (result) |_| {} else |err| {
            rejected = err == error.AgentInvalidOptions;
        }
        try support.check(rejected, "invalid depth");
        checks += 1;
    }
    const limits_text = try json.parse(allocator, "{\"childRuns\":1,\"modelCalls\":1,\"toolCalls\":1}");
    const manager = try delegation.Delegation.init(allocator, .{ .integer = 1 }, limits_text,
        &.{"read"}, &.{"read"}, &.{"read"}, null, &.{}, &.{}, false, 1, 64);
    const first = try manager.reserve(manager.root(), "modelCalls", "once", "", null, false);
    try support.check(std.mem.eql(u8, manager.release(first.reservation), "released"), "release reservation");
    checks += 1;
    const reused = try manager.reserve(manager.root(), "modelCalls", "once", "", null, false);
    try support.check(std.mem.eql(u8, reused.outcome, "reservation-denied"), "released identity cannot be reused");
    checks += 1;
    try support.check(std.mem.eql(u8, manager.dispatch(first.reservation), "reservation-denied"), "released handle cannot dispatch");
    checks += 1;
    const foreign = try delegation.Delegation.init(allocator, .{ .integer = 1 }, limits_text, &.{}, &.{}, &.{}, null, &.{}, &.{}, false, 1, 64);
    const foreign_admit = try manager.admit(foreign.root(), &.{}, null, &.{}, null, null);
    try support.check(std.mem.eql(u8, foreign_admit.outcome, "parent-denied"), "foreign parent handle denied");
    checks += 1;
    var snapshot_args = try json.parse(allocator, "{\"value\":\"original\"}");
    const snapshot_policies = [_]delegation.PolicyEntry{.{ .func = SnapshotPolicyCtx.authorize }};
    const snapshots = try delegation.Delegation.init(allocator, .{ .integer = 1 }, limits_text,
        &.{"read"}, &.{"read"}, &.{"read"}, null, &snapshot_policies, &.{}, false, 1, 64);
    const snapshot_action = models.Action{
        .kind = "tool.invoke",
        .session_id = "snapshot",
        .tool_name = "read",
        .arguments = try json.clone(allocator, snapshot_args),
    };
    const reserved = try snapshots.reserve(snapshots.root(), "toolCalls", "snapshot", "read", snapshot_action, true);
    try snapshot_args.object.put(allocator, "value", .{ .string = "changed" });
    try support.check(std.mem.eql(u8, reserved.outcome, "reserved") and
        std.mem.eql(u8, snapshots.dispatch(reserved.reservation), "dispatched"), "reservation owns private argument snapshot");
    checks += 1;
    std.debug.print("SPEC04 delegation root/reservation edges={d} passed\n", .{checks});
}
