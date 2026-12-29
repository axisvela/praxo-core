const std = @import("std");
const agent = @import("../agent.zig");
const candidate = @import("../candidate.zig");
const json = @import("../json.zig");
const models = @import("../models.zig");
const spec = @import("spec.zig");
const sync = @import("sync.zig");

const Allocator = std.mem.Allocator;

pub const PolicyFn = *const fn (ctx: *anyopaque, action: models.Action) models.Decision;
pub const PolicyResultFn = *const fn (ctx: *anyopaque, action: models.Action) anyerror!models.Decision;

pub const PolicyEntry = struct {
    ctx: ?*anyopaque = null,
    func: ?PolicyFn = null,
    result_func: ?PolicyResultFn = null,
};

pub const forbidden_reset_keys = [_][]const u8{
    "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy",
};

pub const Limits = struct {
    child_runs: i64 = 0,
    model_calls: i64 = 0,
    tool_calls: i64 = 0,
};

fn contains(values: []const []const u8, target: []const u8) bool {
    for (values) |value| {
        if (std.mem.eql(u8, value, target)) return true;
    }
    return false;
}

fn lessName(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

fn uniqueSorted(allocator: Allocator, values: []const []const u8) ![]const []const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    for (values) |value| {
        if (!contains(out.items, value)) try out.append(value);
    }
    std.mem.sort([]const u8, out.items, {}, lessName);
    return out.toOwnedSlice();
}

fn intersectNames(allocator: Allocator, left: []const []const u8, right: []const []const u8) ![]const []const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    for (left) |value| {
        if (contains(right, value) and !contains(out.items, value)) try out.append(value);
    }
    std.mem.sort([]const u8, out.items, {}, lessName);
    return out.toOwnedSlice();
}

fn jsonStringArray(allocator: Allocator, value: ?json.Json) ![]const []const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    const node = value orelse return &.{};
    if (node != .array) return &.{};
    for (node.array.items) |item| {
        if (item == .string) try out.append(item.string);
    }
    return out.toOwnedSlice();
}

fn unitIndex(unit: []const u8) ?usize {
    if (std.mem.eql(u8, unit, "childRuns")) return 0;
    if (std.mem.eql(u8, unit, "modelCalls")) return 1;
    if (std.mem.eql(u8, unit, "toolCalls")) return 2;
    return null;
}

pub const Parent = struct {
    manager: *Delegation,
    id: []const u8,
    depth_value: i64,
    tools_value: []const []const u8,
    delegable_value: []const []const u8,
    denied_value: []const []const u8,
    policies_value: []const PolicyEntry,
    policy_error_value: bool,
    cancelled_value: bool = false,
    parent_node: ?*Parent,

    pub fn depth(self: *const Parent) i64 {
        return self.depth_value;
    }

    pub fn tools(self: *const Parent) []const []const u8 {
        return self.tools_value;
    }

    pub fn isCancelled(self: *const Parent) bool {
        return self.cancelled_value;
    }
};

pub const Reservation = struct {
    node: *Parent,
    unit: []const u8,
    unit_index: usize,
    tool: []const u8,
    action: models.Action,
    has_action: bool,
    identity: []const u8,
};

pub const ReservationResult = struct {
    outcome: []const u8,
    reservation: ?*Reservation = null,
};

pub const Admission = struct {
    outcome: []const u8,
    parent: ?*Parent = null,
};

pub const TaskResult = struct {
    state: []const u8,
    result: models.RunResult = .{},
    error_code: []const u8 = "",
};

pub const Task = struct {
    manager: *Delegation,
    node: *Parent,
    model: agent.Model,
    session: models.Session,
    prompt: []const u8,
    policy: ?PolicyEntry,
    request: ?json.Json,
    interrupt_handler: ?agent.InterruptHandler,
    interrupt_on: []const []const u8,
    state_value: []const u8 = "queued",
    done_value: bool = false,
    result_value: models.RunResult = .{},
    error_value: ?anyerror = null,

    pub fn parent(self: *Task) *Parent {
        return self.node;
    }

    pub fn state(self: *Task) []const u8 {
        self.manager.mutex.lock();
        defer self.manager.mutex.unlock();
        return self.state_value;
    }

    pub fn done(self: *Task) bool {
        self.manager.mutex.lock();
        defer self.manager.mutex.unlock();
        return self.done_value;
    }

    pub fn wait(self: *Task, timeout_ms: i64) TaskResult {
        const deadline = sync.nowMs() + timeout_ms;
        while (true) {
            self.manager.mutex.lock();
            if (self.done_value) {
                const state_value = self.state_value;
                const result_value = self.result_value;
                const err = self.error_value;
                self.manager.mutex.unlock();
                return .{
                    .state = state_value,
                    .result = result_value,
                    .error_code = if (err) |err_value| rejectionCode(err_value) else "",
                };
            }
            self.manager.mutex.unlock();
            if (sync.nowMs() >= deadline) {
                return .{ .state = "timeout" };
            }
            sync.sleepMs(1);
        }
    }
};

pub const Delegation = struct {
    allocator: Allocator,
    mutex: sync.Mutex = .{},
    max_depth_value: i64,
    limits_value: Limits,
    consumed_value: [3]i64 = .{ 0, 0, 0 },
    effects_value: i64 = 0,
    nodes: std.array_list.Managed(*Parent),
    node_set: std.AutoHashMap(*Parent, void),
    identities: std.StringHashMap(void),
    reservations: std.StringHashMap(*Reservation),
    used_reservations: std.StringHashMap(void),
    frozen_tools: std.StringHashMap(agent.Tool),
    sequence: i64 = 0,
    workers: usize,
    queue_capacity: usize,
    active: usize = 0,
    paused: bool = false,
    queue: std.array_list.Managed(*Task),
    tasks: std.array_list.Managed(*Task),
    root_node: *Parent,

    pub fn init(
        allocator: Allocator,
        max_depth: json.Json,
        limits: json.Json,
        tools: []const []const u8,
        delegable: []const []const u8,
        ceiling: []const []const u8,
        registry: ?*agent.Registry,
        policies: []const PolicyEntry,
        denied_tools: []const []const u8,
        policy_error: bool,
        workers: usize,
        queue_capacity: usize,
    ) !*Delegation {
        if (max_depth != .integer or max_depth.integer < 0 or max_depth.integer > spec.MAX_PORTABLE_INT) {
            return error.AgentInvalidOptions;
        }
        if (limits != .object or limits.object.count() != 3) return error.AgentInvalidOptions;
        var parsed_limits = Limits{};
        const units = [_]struct { key: []const u8, field: *i64 }{
            .{ .key = "childRuns", .field = &parsed_limits.child_runs },
            .{ .key = "modelCalls", .field = &parsed_limits.model_calls },
            .{ .key = "toolCalls", .field = &parsed_limits.tool_calls },
        };
        for (units) |unit| {
            const value = limits.object.get(unit.key) orelse return error.AgentInvalidOptions;
            if (value != .integer or value.integer < 0 or value.integer > spec.MAX_PORTABLE_INT) {
                return error.AgentInvalidOptions;
            }
            unit.field.* = value.integer;
        }
        if (workers < 1 or workers > 1024 or queue_capacity < 1 or queue_capacity > spec.MAX_PORTABLE_INT) {
            return error.AgentInvalidOptions;
        }
        const self = try allocator.create(Delegation);
        const frozen = try intersectNames(allocator, tools, ceiling);
        var frozen_tools = std.StringHashMap(agent.Tool).init(allocator);
        if (registry) |reg| {
            for (frozen) |name| {
                const tool = reg.get(name) catch continue;
                try frozen_tools.put(name, tool);
            }
        }
        var root_policies = allocator.alloc(PolicyEntry, policies.len) catch return error.AgentInvalidOptions;
        for (policies, 0..) |policy, index| root_policies[index] = policy;
        self.* = .{
            .allocator = allocator,
            .max_depth_value = max_depth.integer,
            .limits_value = parsed_limits,
            .nodes = std.array_list.Managed(*Parent).init(allocator),
            .node_set = std.AutoHashMap(*Parent, void).init(allocator),
            .identities = std.StringHashMap(void).init(allocator),
            .reservations = std.StringHashMap(*Reservation).init(allocator),
            .used_reservations = std.StringHashMap(void).init(allocator),
            .frozen_tools = frozen_tools,
            .workers = workers,
            .queue_capacity = queue_capacity,
            .queue = std.array_list.Managed(*Task).init(allocator),
            .tasks = std.array_list.Managed(*Task).init(allocator),
            .root_node = undefined,
        };
        const created_root = try allocator.create(Parent);
        created_root.* = .{
            .manager = self,
            .id = "root",
            .depth_value = 0,
            .tools_value = try uniqueSorted(allocator, frozen),
            .delegable_value = try uniqueSorted(allocator, delegable),
            .denied_value = try uniqueSorted(allocator, denied_tools),
            .policies_value = root_policies,
            .policy_error_value = policy_error,
            .parent_node = null,
        };
        self.root_node = created_root;
        try self.nodes.append(created_root);
        try self.node_set.put(created_root, {});
        try self.identities.put("root", {});
        return self;
    }

    pub fn initFromRoot(
        allocator: Allocator,
        root_config: json.Json,
        registry: ?*agent.Registry,
        policies: []const PolicyEntry,
        workers: usize,
        queue_capacity: usize,
    ) !*Delegation {
        const max_depth = json.get(root_config, "maxDepth") orelse return error.AgentInvalidOptions;
        const limits = json.get(root_config, "limits") orelse return error.AgentInvalidOptions;
        const tools = try jsonStringArray(allocator, json.get(root_config, "tools"));
        const delegable = try jsonStringArray(allocator, json.get(root_config, "delegable"));
        const ceiling = try jsonStringArray(allocator, json.get(root_config, "ceiling"));
        const denied = try jsonStringArray(allocator, json.get(root_config, "deniedTools"));
        return init(allocator, max_depth, limits, tools, delegable, ceiling, registry, policies, denied,
            json.boolean(root_config, "policyError", false), workers, queue_capacity);
    }

    pub fn root(self: *Delegation) *Parent {
        return self.root_node;
    }

    pub fn maxDepth(self: *Delegation) i64 {
        return self.max_depth_value;
    }

    pub fn consumed(self: *Delegation) Limits {
        self.mutex.lock();
        defer self.mutex.unlock();
        return .{
            .child_runs = self.consumed_value[0],
            .model_calls = self.consumed_value[1],
            .tool_calls = self.consumed_value[2],
        };
    }

    pub fn effects(self: *Delegation) i64 {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.effects_value;
    }

    fn hasNodeLocked(self: *Delegation, node: ?*Parent) bool {
        const candidate_node = node orelse return false;
        return self.node_set.contains(candidate_node);
    }

    fn availableLocked(self: *Delegation, unit_index: usize) bool {
        var held: i64 = 0;
        var iterator = self.reservations.valueIterator();
        while (iterator.next()) |entry| {
            if (entry.*.unit_index == unit_index) held += 1;
        }
        const limit = switch (unit_index) {
            0 => self.limits_value.child_runs,
            1 => self.limits_value.model_calls,
            else => self.limits_value.tool_calls,
        };
        return self.consumed_value[unit_index] + held < limit;
    }

    fn admitLocked(
        self: *Delegation,
        parent: ?*Parent,
        tools: []const []const u8,
        identity: ?[]const u8,
        denied_tools: []const []const u8,
        policy: ?PolicyEntry,
        request: ?json.Json,
    ) !Admission {
        if (request) |request_node| {
            if (request_node == .object) {
                for (forbidden_reset_keys) |key| {
                    if (request_node.object.get(key) != null) {
                        return .{ .outcome = "reset-denied" };
                    }
                }
            }
        }
        if (!self.hasNodeLocked(parent)) return .{ .outcome = "parent-denied" };
        const parent_node = parent.?;
        if (parent_node.cancelled_value) return .{ .outcome = "cancelled" };
        const raw_id = if (identity) |value| value else "";
        var id = raw_id;
        if (id.len == 0) {
            self.sequence += 1;
            id = try std.fmt.allocPrint(self.allocator, "child-{d}", .{self.sequence});
        }
        if (self.identities.contains(id)) return .{ .outcome = "identity-denied" };
        if (parent_node.depth_value + 1 > self.max_depth_value) return .{ .outcome = "depth-denied" };
        const names = try uniqueSorted(self.allocator, tools);
        const allowed_scope = try intersectNames(self.allocator, parent_node.tools_value, parent_node.delegable_value);
        for (names) |name| {
            if (!contains(allowed_scope, name)) return .{ .outcome = "scope-denied" };
        }
        if (!self.availableLocked(0)) return .{ .outcome = "budget-denied" };
        self.consumed_value[0] += 1;
        var child_policies = std.array_list.Managed(PolicyEntry).init(self.allocator);
        for (parent_node.policies_value) |entry| try child_policies.append(entry);
        if (policy) |entry| try child_policies.append(entry);
        var combined_denied = std.array_list.Managed([]const u8).init(self.allocator);
        for (parent_node.denied_value) |entry| try combined_denied.append(entry);
        for (denied_tools) |entry| try combined_denied.append(entry);
        const node = try self.allocator.create(Parent);
        node.* = .{
            .manager = self,
            .id = id,
            .depth_value = parent_node.depth_value + 1,
            .tools_value = names,
            .delegable_value = try intersectNames(self.allocator, names, parent_node.delegable_value),
            .denied_value = try uniqueSorted(self.allocator, combined_denied.items),
            .policies_value = try child_policies.toOwnedSlice(),
            .policy_error_value = parent_node.policy_error_value,
            .parent_node = parent_node,
        };
        try self.nodes.append(node);
        try self.node_set.put(node, {});
        try self.identities.put(id, {});
        return .{ .outcome = "admitted", .parent = node };
    }

    pub fn admit(
        self: *Delegation,
        parent: ?*Parent,
        tools: []const []const u8,
        identity: ?[]const u8,
        denied_tools: []const []const u8,
        policy: ?PolicyEntry,
        request: ?json.Json,
    ) !Admission {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.admitLocked(parent, tools, identity, denied_tools, policy, request);
    }

    fn authorizeLocked(
        self: *Delegation,
        node: ?*Parent,
        unit: []const u8,
        tool: []const u8,
        action: ?models.Action,
        has_action: bool,
    ) []const u8 {
        if (!self.hasNodeLocked(node)) return "parent-denied";
        const current = node.?;
        if (current.cancelled_value) return "cancelled";
        if (!std.mem.eql(u8, unit, "modelCalls") and !std.mem.eql(u8, unit, "toolCalls")) return "unit-denied";
        if (std.mem.eql(u8, unit, "toolCalls") and !contains(current.tools_value, tool)) return "scope-denied";
        if (current.policy_error_value) return "policy-error";
        if (std.mem.eql(u8, unit, "toolCalls") and contains(current.denied_value, tool)) return "policy-denied";
        for (current.policies_value) |policy| {
            var pa = models.Action{ .kind = "", .session_id = "" };
            if (has_action) {
                if (action) |value| {
                    pa.kind = if (value.kind.len > 0) value.kind else (if (std.mem.eql(u8, unit, "modelCalls")) "model.generate" else "tool.invoke");
                    pa.session_id = value.session_id;
                    pa.tool_name = if (tool.len > 0) tool else value.tool_name;
                    pa.arguments = if (value.arguments) |arguments| json.clone(self.allocator, arguments) catch null else json.Json{ .object = std.json.ObjectMap.empty };
                }
            } else {
                pa.kind = if (std.mem.eql(u8, unit, "modelCalls")) "model.generate" else "tool.invoke";
                pa.tool_name = if (tool.len > 0) tool else null;
                pa.arguments = json.Json{ .object = std.json.ObjectMap.empty };
            }
            var decision: models.Decision = .{ .allowed = false };
            if (policy.result_func) |result_func| {
                decision = result_func(policy.ctx orelse undefined, pa) catch return "policy-error";
            } else if (policy.func) |func| {
                decision = func(policy.ctx orelse undefined, pa);
            } else {
                return "policy-error";
            }
            if (!decision.allowed) return "policy-denied";
        }
        return "allowed";
    }

    pub fn authorizeCode(
        self: *Delegation,
        node: ?*Parent,
        unit: []const u8,
        tool: []const u8,
        action: ?models.Action,
        has_action: bool,
    ) []const u8 {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.authorizeLocked(node, unit, tool, action, has_action);
    }

    fn reserveLocked(
        self: *Delegation,
        parent: ?*Parent,
        unit: []const u8,
        identity: []const u8,
        tool: []const u8,
        action: ?models.Action,
        has_action: bool,
    ) !ReservationResult {
        const auth = self.authorizeLocked(parent, unit, tool, action, has_action);
        if (!std.mem.eql(u8, auth, "allowed")) return .{ .outcome = auth };
        if (self.used_reservations.contains(identity)) return .{ .outcome = "reservation-denied" };
        const unit_index = unitIndex(unit) orelse return .{ .outcome = "unit-denied" };
        if (!self.availableLocked(unit_index)) return .{ .outcome = "budget-denied" };
        var saved = models.Action{ .kind = "", .session_id = "" };
        if (action) |value| {
            saved.kind = value.kind;
            saved.session_id = value.session_id;
            saved.tool_name = value.tool_name;
            saved.arguments = if (has_action) (if (value.arguments) |arguments| try json.clone(self.allocator, arguments) else json.Json{ .object = std.json.ObjectMap.empty }) else json.Json{ .object = std.json.ObjectMap.empty };
        } else {
            saved.arguments = json.Json{ .object = std.json.ObjectMap.empty };
        }
        const reservation = try self.allocator.create(Reservation);
        reservation.* = .{
            .node = parent.?,
            .unit = unit,
            .unit_index = unit_index,
            .tool = tool,
            .action = saved,
            .has_action = has_action,
            .identity = try self.allocator.dupe(u8, identity),
        };
        try self.used_reservations.put(reservation.identity, {});
        try self.reservations.put(reservation.identity, reservation);
        return .{ .outcome = "reserved", .reservation = reservation };
    }

    pub fn reserve(
        self: *Delegation,
        parent: ?*Parent,
        unit: []const u8,
        identity: []const u8,
        tool: []const u8,
        action: ?models.Action,
        has_action: bool,
    ) !ReservationResult {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.reserveLocked(parent, unit, identity, tool, action, has_action);
    }

    fn findReservationKeyLocked(self: *Delegation, target: ?*Reservation) ?[]const u8 {
        const wanted = target orelse return null;
        var iterator = self.reservations.iterator();
        while (iterator.next()) |entry| {
            if (entry.value_ptr.* == wanted) return entry.key_ptr.*;
        }
        return null;
    }

    fn dispatchLocked(self: *Delegation, target: ?*Reservation) []const u8 {
        const key = self.findReservationKeyLocked(target) orelse return "reservation-denied";
        const reservation = self.reservations.get(key).?;
        _ = self.reservations.remove(key);
        const auth = self.authorizeLocked(reservation.node, reservation.unit, reservation.tool, reservation.action, reservation.has_action);
        if (!std.mem.eql(u8, auth, "allowed")) return auth;
        self.consumed_value[reservation.unit_index] += 1;
        if (std.mem.eql(u8, reservation.unit, "toolCalls")) self.effects_value += 1;
        return "dispatched";
    }

    pub fn dispatch(self: *Delegation, target: ?*Reservation) []const u8 {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.dispatchLocked(target);
    }

    pub fn release(self: *Delegation, target: ?*Reservation) []const u8 {
        self.mutex.lock();
        defer self.mutex.unlock();
        const key = self.findReservationKeyLocked(target) orelse return "reservation-denied";
        _ = self.reservations.remove(key);
        return "released";
    }

    pub fn call(
        self: *Delegation,
        parent: ?*Parent,
        unit: []const u8,
        tool: []const u8,
        action: ?models.Action,
        has_action: bool,
    ) ![]const u8 {
        self.mutex.lock();
        defer self.mutex.unlock();
        self.sequence += 1;
        const key = try std.fmt.allocPrint(self.allocator, "call-{d}", .{self.sequence});
        const reserved = try self.reserveLocked(parent, unit, key, tool, action, has_action);
        if (!std.mem.eql(u8, reserved.outcome, "reserved")) return reserved.outcome;
        return self.dispatchLocked(reserved.reservation);
    }

    pub fn cancel(self: *Delegation, parent: ?*Parent) []const u8 {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (!self.hasNodeLocked(parent)) return "parent-denied";
        const target = parent.?;
        for (self.nodes.items) |node| {
            var current: ?*Parent = node;
            while (current) |cur| {
                if (cur == target) {
                    node.cancelled_value = true;
                    break;
                }
                current = cur.parent_node;
            }
        }
        var to_remove = std.array_list.Managed([]const u8).init(self.allocator);
        var iterator = self.reservations.iterator();
        while (iterator.next()) |entry| {
            if (entry.value_ptr.*.node.cancelled_value) to_remove.append(entry.key_ptr.*) catch {};
        }
        for (to_remove.items) |key| _ = self.reservations.remove(key);
        for (self.tasks.items) |task| {
            if (task.node.cancelled_value and std.mem.eql(u8, task.state_value, "queued")) {
                task.state_value = "cancelled";
                task.done_value = true;
            }
        }
        var queue_index: usize = 0;
        while (queue_index < self.queue.items.len) {
            const queued_task = self.queue.items[queue_index];
            if (queued_task.node.cancelled_value and std.mem.eql(u8, queued_task.state_value, "cancelled")) {
                _ = self.queue.orderedRemove(queue_index);
                continue;
            }
            queue_index += 1;
        }
        return "cancelled";
    }

    pub fn pause(self: *Delegation) void {
        self.mutex.lock();
        self.paused = true;
        self.mutex.unlock();
    }

    pub fn resumeQueue(self: *Delegation) void {
        self.mutex.lock();
        self.paused = false;
        self.pumpLocked();
        self.mutex.unlock();
    }

    pub fn isNodeCancelled(self: *Delegation, node: ?*Parent) bool {
        self.mutex.lock();
        defer self.mutex.unlock();
        if (!self.hasNodeLocked(node)) return true;
        return node.?.cancelled_value;
    }

    fn frozenTool(self: *Delegation, name: []const u8) ?agent.Tool {
        self.mutex.lock();
        defer self.mutex.unlock();
        return self.frozen_tools.get(name);
    }

    fn pumpLocked(self: *Delegation) void {
        while (!self.paused and self.active < self.workers) {
            var next_task: ?*Task = null;
            while (self.queue.items.len > 0) {
                const candidate_task = self.queue.orderedRemove(0);
                if (!std.mem.eql(u8, candidate_task.state_value, "queued")) continue;
                if (candidate_task.node.cancelled_value) {
                    candidate_task.state_value = "cancelled";
                    candidate_task.done_value = true;
                    continue;
                }
                next_task = candidate_task;
                break;
            }
            const task = next_task orelse return;
            task.state_value = "running";
            self.active += 1;
            const thread = std.Thread.spawn(.{}, taskWorker, .{task}) catch {
                self.active -= 1;
                task.state_value = "failed";
                task.done_value = true;
                return;
            };
            thread.detach();
        }
    }

    fn taskWorker(task: *Task) void {
        const manager = task.manager;
        var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena_state.deinit();
        const allocator = arena_state.allocator();
        var result: models.RunResult = .{};
        var failure: ?anyerror = null;
        if (manager.runAgent(allocator, task.node, task.model, task.session, task.prompt,
            task.interrupt_handler, task.interrupt_on)) |value| {
            result = value;
        } else |err| {
            failure = err;
        }
        manager.mutex.lock();
        if (!task.done_value) {
            if (task.node.cancelled_value) {
                task.result_value = .{};
                task.error_value = null;
                task.state_value = "cancelled";
            } else {
                task.result_value = result;
                task.error_value = failure;
                if (failure != null) {
                    task.state_value = "failed";
                } else {
                    task.state_value = "completed";
                }
            }
            task.done_value = true;
        }
        if (manager.active > 0) manager.active -= 1;
        manager.pumpLocked();
        manager.mutex.unlock();
    }

    pub fn launchAgent(
        self: *Delegation,
        parent: ?*Parent,
        tools: []const []const u8,
        model: agent.Model,
        session: models.Session,
        prompt: []const u8,
        policy: ?PolicyEntry,
        request: ?json.Json,
        interrupt_handler: ?agent.InterruptHandler,
        interrupt_on: []const []const u8,
    ) !*Task {
        self.mutex.lock();
        defer self.mutex.unlock();
        var queued_count: usize = 0;
        for (self.queue.items) |task| {
            if (std.mem.eql(u8, task.state_value, "queued")) queued_count += 1;
        }
        if (queued_count + self.active >= self.queue_capacity + self.workers) {
            return error.AgentInvalidOptions;
        }
        const admission = try self.admitLocked(parent, tools, null, &.{}, policy, request);
        if (admission.parent == null) {
            return rejectionFor(admission.outcome, "childRuns");
        }
        const task = try self.allocator.create(Task);
        var interrupt_copy: []const []const u8 = &.{};
        if (interrupt_on.len > 0) {
            const copy = try self.allocator.alloc([]const u8, interrupt_on.len);
            for (interrupt_on, 0..) |name, index| copy[index] = try self.allocator.dupe(u8, name);
            interrupt_copy = copy;
        }
        task.* = .{
            .manager = self,
            .node = admission.parent.?,
            .model = model,
            .session = session,
            .prompt = try self.allocator.dupe(u8, prompt),
            .policy = policy,
            .request = request,
            .interrupt_handler = interrupt_handler,
            .interrupt_on = interrupt_copy,
        };
        try self.tasks.append(task);
        try self.queue.append(task);
        self.pumpLocked();
        return task;
    }

    pub fn launchAgentFromJson(
        self: *Delegation,
        parent: ?*Parent,
        tools: []const []const u8,
        model: agent.Model,
        session: models.Session,
        prompt: []const u8,
    ) !*Task {
        return self.launchAgent(parent, tools, model, session, prompt, null, null, null, &.{});
    }

    pub fn runAgent(
        self: *Delegation,
        allocator: Allocator,
        node: *Parent,
        model: agent.Model,
        session: models.Session,
        prompt: []const u8,
        interrupt_handler: ?agent.InterruptHandler,
        interrupt_on: []const []const u8,
    ) !models.RunResult {
        if (!self.hasNodeLocked(node)) return error.AgentInvalidOptions;
        var registry = agent.Registry.init(allocator);
        const model_wrapper = try allocator.create(BudgetModel);
        model_wrapper.* = .{ .manager = self, .node = node, .inner = model };
        for (node.tools_value) |name| {
            const inner = self.frozenTool(name) orelse continue;
            const tool_wrapper = try allocator.create(BudgetTool);
            tool_wrapper.* = .{
                .manager = self,
                .node = node,
                .inner = inner,
                .session_id = session.id,
                .name_value = inner.name,
            };
            try registry.register(.{
                .ctx = tool_wrapper,
                .name = inner.name,
                .description = inner.description,
                .parameters = inner.parameters,
                .risk = inner.risk,
                .invokeFn = budgetToolInvoke,
            });
        }
        const registry_ptr = try allocator.create(agent.Registry);
        registry_ptr.* = registry;
        const policy_wrapper = try allocator.create(PolicyWrapper);
        policy_wrapper.* = .{ .manager = self, .node = node };
        var options = candidate.Options{
            .model = .{ .ctx = model_wrapper, .generateFn = budgetModelGenerate },
            .tools = registry_ptr,
            .policy_result = policyResult,
            .policy_result_ctx = policy_wrapper,
            .tool_scope = .{ .explicit = node.tools_value },
            .allow_all_registered_tools = false,
            .require_policy = true,
            .allow_no_policy = false,
            .max_steps = 8,
        };
        if (interrupt_handler) |handler| options.on_interrupt_decision = handler;
        if (interrupt_on.len > 0) options.interrupt_on = interrupt_on;
        var instance = try candidate.Candidate.init(allocator, options);
        const outcome = try instance.run(allocator, session, prompt);
        switch (outcome) {
            .ok => |result| {
                if (self.isNodeCancelled(node)) return error.AgentCancelled;
                return result;
            },
            .failed => |failure| {
                return failureToError(failure);
            },
        }
    }
};

const BudgetModel = struct {
    manager: *Delegation,
    node: *Parent,
    inner: agent.Model,
};

fn budgetModelGenerate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
    const self: *BudgetModel = @ptrCast(@alignCast(ctx));
    const outcome = try self.manager.call(self.node, "modelCalls", "", null, false);
    if (!std.mem.eql(u8, outcome, "dispatched")) return rejectionFor(outcome, "modelCalls");
    const response = try self.inner.generate(request);
    if (self.manager.isNodeCancelled(self.node)) return error.AgentCancelled;
    return response;
}

const BudgetTool = struct {
    manager: *Delegation,
    node: *Parent,
    inner: agent.Tool,
    session_id: []const u8,
    name_value: []const u8,
};

fn budgetToolInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const self: *BudgetTool = @ptrCast(@alignCast(ctx));
    const allocator = std.heap.smp_allocator;
    const snapshot = try json.clone(allocator, arguments);
    const action = models.Action{
        .kind = "tool.invoke",
        .session_id = self.session_id,
        .tool_name = self.name_value,
        .arguments = snapshot,
    };
    const outcome = try self.manager.call(self.node, "toolCalls", self.name_value, action, true);
    if (!std.mem.eql(u8, outcome, "dispatched")) return rejectionFor(outcome, "toolCalls");
    const value = try self.inner.invoke(snapshot);
    if (self.manager.isNodeCancelled(self.node)) return error.AgentCancelled;
    return value;
}

const PolicyWrapper = struct {
    manager: *Delegation,
    node: *Parent,
};

fn policyResult(ctx: *anyopaque, action: models.Action) anyerror!models.Decision {
    const self: *PolicyWrapper = @ptrCast(@alignCast(ctx));
    const is_tool = std.mem.eql(u8, action.kind, "tool.invoke");
    const unit = if (is_tool) "toolCalls" else "modelCalls";
    const tool = action.tool_name orelse "";
    const result = self.manager.authorizeCode(self.node, unit, tool, action, true);
    if (std.mem.eql(u8, result, "allowed")) return .{ .allowed = true };
    if (std.mem.eql(u8, result, "cancelled")) return error.AgentCancelled;
    if (std.mem.eql(u8, result, "policy-denied")) return .{ .allowed = false, .reason = "delegation policy denied" };
    if (std.mem.eql(u8, result, "policy-error")) return error.PolicyError;
    if (std.mem.eql(u8, result, "scope-denied")) return error.AgentToolNotAllowed;
    return rejectionFor(result, unit);
}

pub fn rejectionFor(outcome: []const u8, unit: []const u8) anyerror {
    if (std.mem.eql(u8, outcome, "scope-denied")) {
        if (std.mem.eql(u8, unit, "childRuns")) return error.AgentInvalidOptions;
        return error.AgentToolNotAllowed;
    }
    if (std.mem.eql(u8, outcome, "policy-denied")) return error.AgentApprovalDenied;
    if (std.mem.eql(u8, outcome, "policy-error")) return error.PolicyError;
    if (std.mem.eql(u8, outcome, "cancelled")) return error.AgentCancelled;
    if (std.mem.eql(u8, outcome, "budget-denied")) {
        if (std.mem.eql(u8, unit, "modelCalls")) return error.AgentModelCallLimit;
        if (std.mem.eql(u8, unit, "toolCalls")) return error.AgentToolCallLimit;
        return error.AgentInvalidOptions;
    }
    if (std.mem.eql(u8, outcome, "policy-denied")) return error.AgentApprovalDenied;
    return error.AgentInvalidOptions;
}

fn rejectionCode(err: anyerror) []const u8 {
    return switch (err) {
        error.AgentInvalidOptions => "AGENT_INVALID_OPTIONS",
        error.AgentModelCallLimit => "AGENT_MODEL_CALL_LIMIT",
        error.AgentToolCallLimit => "AGENT_TOOL_CALL_LIMIT",
        error.AgentCancelled => "AGENT_CANCELLED",
        error.AgentToolNotAllowed => "AGENT_TOOL_NOT_ALLOWED",
        error.AgentApprovalDenied => "AGENT_APPROVAL_DENIED",
        error.AgentPolicyDenied => "AGENT_POLICY_DENIED",
        error.PolicyError => "POLICY_ERROR",
        error.AgentMaxSteps => "AGENT_MAX_STEPS",
        else => "AGENT_INVALID_OPTIONS",
    };
}

fn failureToError(failure: @import("../contract.zig").Failure) anyerror {
    if (std.mem.eql(u8, failure.code, "AGENT_POLICY_DENIED")) return error.AgentPolicyDenied;
    if (std.mem.eql(u8, failure.code, "POLICY_ERROR")) return error.PolicyError;
    if (std.mem.eql(u8, failure.code, "AGENT_MODEL_CALL_LIMIT")) return error.AgentModelCallLimit;
    if (std.mem.eql(u8, failure.code, "AGENT_TOOL_CALL_LIMIT")) return error.AgentToolCallLimit;
    if (std.mem.eql(u8, failure.code, "AGENT_CANCELLED")) return error.AgentCancelled;
    if (std.mem.eql(u8, failure.code, "AGENT_TOOL_NOT_ALLOWED")) return error.AgentToolNotAllowed;
    if (std.mem.eql(u8, failure.code, "AGENT_INVALID_OPTIONS")) return error.AgentInvalidOptions;
    if (std.mem.eql(u8, failure.code, "AGENT_APPROVAL_DENIED")) return error.AgentApprovalDenied;
    return error.AgentInvalidOptions;
}
