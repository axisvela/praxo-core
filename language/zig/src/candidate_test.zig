const std = @import("std");
const agent = @import("agent.zig");
const candidate = @import("candidate.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");
const testing = std.testing;

const Allocator = std.mem.Allocator;

fn allowPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = true };
}

fn denyPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = false };
}

fn allowModelDenyTool(_: *anyopaque, action: models.Action) models.Decision {
    return .{ .allowed = std.mem.eql(u8, action.kind, "model.generate") };
}

fn countInvoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
    const counter: *usize = @ptrCast(@alignCast(ctx));
    counter.* += 1;
    return .{ .string = "ok" };
}

fn failingGenerate(_: *anyopaque, _: models.Request) anyerror!models.Response {
    return error.NativeBoom;
}

const Mutator = struct {
    slot: *[]const u8,
    value: []const u8,
};

const RecorderModel = struct {
    allocator: Allocator,
    tools_seen: usize = 0,
    call_name: []const u8 = "",
    mutate: ?Mutator = null,
    add_registry: ?*agent.Registry = null,
    add_name: []const u8 = "",
    add_counter: ?*usize = null,

    fn model(self: *RecorderModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *RecorderModel = @ptrCast(@alignCast(ctx));
        self.tools_seen = request.tools.len;
        if (self.mutate) |mutator| {
            self.mutate = null;
            mutator.slot.* = mutator.value;
        }
        if (self.add_registry) |registry| {
            self.add_registry = null;
            const counter = self.add_counter orelse return error.MissingCounter;
            try registry.register(.{
                .ctx = counter,
                .name = self.add_name,
                .description = "",
                .invokeFn = countInvoke,
            });
        }
        if (request.messages.len > 0) {
            const last = request.messages[request.messages.len - 1];
            if (std.mem.eql(u8, last.role, models.TOOL)) {
                return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
            }
        }
        if (self.call_name.len == 0) {
            return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
        }
        const calls = try self.allocator.alloc(models.ToolCall, 1);
        calls[0] = .{ .id = "call-1", .name = self.call_name, .arguments = .{ .object = .empty } };
        return .{ .message = .{
            .role = models.ASSISTANT,
            .content = "",
            .tool_calls = calls,
        } };
    }
};

const RecordingSink = struct {
    events: std.array_list.Managed(models.Event),

    fn init(allocator: Allocator) RecordingSink {
        return .{ .events = std.array_list.Managed(models.Event).init(allocator) };
    }

    fn sink(self: *RecordingSink) runtime.EventSink {
        return .{ .ptr = self, .emitFn = emitFn };
    }

    fn emitFn(ctx: *anyopaque, event: models.Event) void {
        const self: *RecordingSink = @ptrCast(@alignCast(ctx));
        self.events.append(event) catch {};
    }
};

const DeltaRecorder = struct {
    count: usize = 0,
};

fn recordDelta(ctx: *anyopaque, _: []const u8) void {
    const self: *DeltaRecorder = @ptrCast(@alignCast(ctx));
    self.count += 1;
}

fn expectFailure(outcome: candidate.Outcome) !candidate.Failure {
    return switch (outcome) {
        .failed => |failure| failure,
        .ok => error.ExpectedFailure,
    };
}

fn expectSuccess(outcome: candidate.Outcome) !models.RunResult {
    return switch (outcome) {
        .ok => |result| result,
        .failed => error.ExpectedSuccess,
    };
}

fn registerTool(registry: *agent.Registry, name: []const u8, counter: *usize) !void {
    try registry.register(.{
        .ctx = counter,
        .name = name,
        .description = "",
        .invokeFn = countInvoke,
    });
}

test "candidate missing policy requires an independent opt-out" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const empty: []const []const u8 = &.{};
    var static_model = agent.StaticModel{ .content = "ok" };
    const base = candidate.Options{
        .model = static_model.model(),
        .tool_scope = .{ .explicit = empty },
    };

    const rejected = try expectFailure(try candidate.runCandidate(allocator, base, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_REQUIRED", rejected.code);
    try testing.expectEqualStrings("configuration", rejected.category);
    try testing.expectEqualStrings("run.validate", rejected.operation);

    var opted_out = base;
    opted_out.allow_no_policy = true;
    _ = try expectSuccess(try candidate.runCandidate(allocator, opted_out, .{ .id = "s2" }, "go"));

    var strict = opted_out;
    strict.require_policy = true;
    const strict_failure = try expectFailure(try candidate.runCandidate(allocator, strict, .{ .id = "s3" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_REQUIRED", strict_failure.code);
}

test "candidate omitted scope rejects and explicit empty scope is valid" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);

    var recorder = RecorderModel{ .allocator = allocator };
    const omitted = candidate.Options{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
    };
    const rejected = try expectFailure(try candidate.runCandidate(allocator, omitted, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_SCOPE_REQUIRED", rejected.code);
    try testing.expectEqualStrings("run.validate", rejected.operation);

    const empty: []const []const u8 = &.{};
    var explicit_recorder = RecorderModel{ .allocator = allocator };
    const explicit_empty = candidate.Options{
        .model = explicit_recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
    };
    const result = try expectSuccess(try candidate.runCandidate(allocator, explicit_empty, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("done", result.output);
    try testing.expectEqual(@as(usize, 0), explicit_recorder.tools_seen);
}

test "candidate policy and scope opt-outs are independent" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var static_model = agent.StaticModel{ .content = "ok" };

    const policy_only = candidate.Options{
        .model = static_model.model(),
        .allow_no_policy = true,
        .tool_scope = .omitted,
    };
    const scope_failure = try expectFailure(try candidate.runCandidate(allocator, policy_only, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_SCOPE_REQUIRED", scope_failure.code);

    const scope_only = candidate.Options{
        .model = static_model.model(),
        .allow_all_registered_tools = true,
        .tool_scope = .omitted,
    };
    const policy_failure = try expectFailure(try candidate.runCandidate(allocator, scope_only, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_REQUIRED", policy_failure.code);
}

test "candidate all-registered scope snapshots names at assembly" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);

    var late_recorder = RecorderModel{ .allocator = allocator, .call_name = "late" };
    var stale = try candidate.Candidate.init(allocator, .{
        .model = late_recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .allow_all_registered_tools = true,
    });
    try registerTool(&registry, "late", &calls);
    const denied = try expectFailure(try stale.run(allocator, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_NOT_ALLOWED", denied.code);
    try testing.expectEqual(@as(usize, 0), calls);

    var registry_two = agent.Registry.init(allocator);
    try registerTool(&registry_two, "echo", &calls);
    var echo_recorder = RecorderModel{ .allocator = allocator, .call_name = "echo" };
    var current = try candidate.Candidate.init(allocator, .{
        .model = echo_recorder.model(),
        .tools = &registry_two,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .allow_all_registered_tools = true,
    });
    _ = try expectSuccess(try current.run(allocator, .{ .id = "s2" }, "go"));
    try testing.expectEqual(@as(usize, 1), calls);
}

test "candidate copies effective scope at run entry" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var scope_names = [_][]const u8{"echo"};
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);
    try registerTool(&registry, "late", &calls);

    var recorder = RecorderModel{
        .allocator = allocator,
        .call_name = "late",
        .mutate = .{ .slot = &scope_names[0], .value = "late" },
    };
    var instance = try candidate.Candidate.init(allocator, .{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = &scope_names },
    });
    const failure = try expectFailure(try instance.run(allocator, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_NOT_ALLOWED", failure.code);
    try testing.expectEqual(@as(usize, 0), calls);
}

test "candidate freezes registry membership at run entry" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    var recorder = RecorderModel{
        .allocator = allocator,
        .call_name = "echo",
        .add_registry = &registry,
        .add_name = "echo",
        .add_counter = &calls,
    };
    const options = candidate.Options{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("TOOL_NOT_FOUND", failure.code);
    try testing.expectEqualStrings("tool.resolve", failure.operation);
    try testing.expectEqual(@as(usize, 0), calls);
}

test "candidate rejects conflicting or invalid scope options" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var static_model = agent.StaticModel{ .content = "ok" };

    const conflict = candidate.Options{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .allow_all_registered_tools = true,
    };
    const conflict_failure = try expectFailure(try candidate.runCandidate(allocator, conflict, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_INVALID_OPTIONS", conflict_failure.code);

    const invalid_names: []const []const u8 = &[_][]const u8{""};
    const invalid = candidate.Options{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = invalid_names },
    };
    const invalid_failure = try expectFailure(try candidate.runCandidate(allocator, invalid, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("AGENT_INVALID_OPTIONS", invalid_failure.code);
    try testing.expectEqualStrings("run.validate", invalid_failure.operation);
}

test "candidate require tool scope rejects the all-tools opt-out" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var static_model = agent.StaticModel{ .content = "ok" };
    const options = candidate.Options{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .allow_all_registered_tools = true,
        .require_tool_scope = true,
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_SCOPE_REQUIRED", failure.code);
}

test "candidate classification preserves trusted identity and local causes" {
    const trusted = candidate.classify(.tool_failure, agent.AgentError.AgentToolNotAllowed);
    try testing.expectEqualStrings("AGENT_TOOL_NOT_ALLOWED", trusted.code);
    try testing.expectEqualStrings("governance", trusted.category);
    try testing.expectEqualStrings("tool.authorize", trusted.operation);
    try testing.expect(trusted.cause.? == agent.AgentError.AgentToolNotAllowed);

    const fallback = candidate.classify(.tool_failure, error.NativeBoom);
    try testing.expectEqualStrings("TOOL_INVOCATION_FAILED", fallback.code);
    try testing.expectEqualStrings("tool", fallback.category);
    try testing.expectEqualStrings("tool.invoke", fallback.operation);
    try testing.expect(fallback.cause.? == error.NativeBoom);

    const kept = candidate.preserve(trusted);
    try testing.expectEqualStrings(trusted.code, kept.code);
    try testing.expectEqualStrings(trusted.category, kept.category);
    try testing.expectEqualStrings(trusted.operation, kept.operation);
    try testing.expect(kept.cause.? == trusted.cause.?);
}

test "candidate unsupported streaming is distinct from delivery failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    const unsupported = candidate.classify(.model_unsupported, null);
    const delivery = candidate.classify(.stream_delivery_failure, null);
    try testing.expectEqualStrings("MODEL_OPERATION_UNSUPPORTED", unsupported.code);
    try testing.expectEqualStrings("model", unsupported.category);
    try testing.expectEqualStrings("model.stream", unsupported.operation);
    try testing.expectEqualStrings("STREAM_DELIVERY_FAILED", delivery.code);
    try testing.expectEqualStrings("transport", delivery.category);
    try testing.expectEqualStrings("stream.deliver", delivery.operation);

    var static_model = agent.StaticModel{ .content = "ok" };
    var delta = DeltaRecorder{};
    const options = candidate.Options{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .on_delta = .{ .ctx = &delta, .emitFn = recordDelta },
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("MODEL_OPERATION_UNSUPPORTED", failure.code);
    try testing.expectEqual(@as(usize, 0), delta.count);
}

test "candidate distinguishes policy denial from scope denial" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var static_model = agent.StaticModel{ .content = "ok" };
    const denied_policy = candidate.Options{
        .model = static_model.model(),
        .policy = denyPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
    };
    const policy_failure = try expectFailure(try candidate.runCandidate(allocator, denied_policy, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_DENIED", policy_failure.code);
    try testing.expectEqualStrings("policy.authorize", policy_failure.operation);

    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    var recorder = RecorderModel{ .allocator = allocator, .call_name = "late" };
    const outside_scope = candidate.Options{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
    };
    const scope_failure = try expectFailure(try candidate.runCandidate(allocator, outside_scope, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_NOT_ALLOWED", scope_failure.code);
    try testing.expectEqualStrings("tool.authorize", scope_failure.operation);
    try testing.expectEqual(@as(usize, 0), calls);
}

test "candidate policy denial blocks an in-scope tool" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    var recorder = RecorderModel{ .allocator = allocator, .call_name = "echo" };
    const options = candidate.Options{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowModelDenyTool,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_DENIED", failure.code);
    try testing.expectEqualStrings("policy.authorize", failure.operation);
    try testing.expectEqual(@as(usize, 0), calls);
}

test "candidate all-tools opt-out does not bypass policy denial" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);
    var recorder = RecorderModel{ .allocator = allocator, .call_name = "echo" };
    const options = candidate.Options{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowModelDenyTool,
        .policy_ctx = @ptrCast(&policy_context),
        .allow_all_registered_tools = true,
        .tool_scope = .omitted,
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_DENIED", failure.code);
    try testing.expectEqualStrings("policy.authorize", failure.operation);
    try testing.expectEqual(@as(usize, 0), calls);
}

test "candidate retained options cannot remove policy after construction" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var static_model = agent.StaticModel{ .content = "ok" };

    var instance = try candidate.Candidate.init(allocator, .{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
    });
    instance.options.policy = null;
    instance.options.allow_no_policy = true;
    const failure = try expectFailure(try instance.run(allocator, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_REQUIRED", failure.code);
    try testing.expectEqualStrings("run.validate", failure.operation);

    var opted_out = try candidate.Candidate.init(allocator, .{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .allow_no_policy = true,
        .tool_scope = .{ .explicit = empty },
    });
    opted_out.options.policy = null;
    const result = try expectSuccess(try opted_out.run(allocator, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("ok", result.output);
}

test "candidate retained options cannot widen scope after construction" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);
    try registerTool(&registry, "late", &calls);
    var narrow = [_][]const u8{"echo"};
    var wide = [_][]const u8{ "echo", "late" };
    var recorder = RecorderModel{ .allocator = allocator, .call_name = "late" };

    var instance = try candidate.Candidate.init(allocator, .{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = &narrow },
    });
    instance.options.tool_scope = .{ .explicit = &wide };
    const failure = try expectFailure(try instance.run(allocator, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_NOT_ALLOWED", failure.code);
    try testing.expectEqualStrings("tool.authorize", failure.operation);
    try testing.expectEqual(@as(usize, 0), calls);

    var opted_wide = try candidate.Candidate.init(allocator, .{
        .model = recorder.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = &narrow },
    });
    opted_wide.options.tool_scope = .omitted;
    opted_wide.options.allow_all_registered_tools = true;
    const scope_failure = try expectFailure(try opted_wide.run(allocator, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_SCOPE_REQUIRED", scope_failure.code);
    try testing.expectEqual(@as(usize, 0), calls);
}

test "candidate retained require flags are not defeated after construction" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const empty: []const []const u8 = &.{};
    var static_model = agent.StaticModel{ .content = "ok" };

    var policy_instance = try candidate.Candidate.init(allocator, .{
        .model = static_model.model(),
        .allow_no_policy = true,
        .require_policy = true,
        .tool_scope = .{ .explicit = empty },
    });
    policy_instance.options.require_policy = false;
    const policy_failure = try expectFailure(try policy_instance.run(allocator, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_REQUIRED", policy_failure.code);

    var policy_context: u8 = 0;
    var scope_instance = try candidate.Candidate.init(allocator, .{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .allow_all_registered_tools = true,
        .require_tool_scope = true,
    });
    scope_instance.options.require_tool_scope = false;
    const scope_failure = try expectFailure(try scope_instance.run(allocator, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("AGENT_TOOL_SCOPE_REQUIRED", scope_failure.code);
}

test "candidate run.failed uses an allowlisted projection" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var dummy: u8 = 0;
    const empty: []const []const u8 = &.{};
    var sink = RecordingSink.init(allocator);
    const options = candidate.Options{
        .model = .{ .ctx = @ptrCast(&dummy), .generateFn = failingGenerate },
        .events = sink.sink(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("AGENT_MODEL_FAILED", failure.code);
    try testing.expectEqualStrings("model", failure.category);
    try testing.expectEqualStrings("model.generate", failure.operation);
    try testing.expect(failure.cause.? == error.NativeBoom);

    var found = false;
    for (sink.events.items) |event| {
        if (!std.mem.eql(u8, event.type, "run.failed")) continue;
        found = true;
        const data = event.data orelse return error.MissingProjection;
        try testing.expect(data == .object);
        try testing.expectEqual(@as(usize, 3), data.object.count());
        try testing.expectEqualStrings("AGENT_MODEL_FAILED", json.string(data, "code") orelse "");
        try testing.expectEqualStrings("model", json.string(data, "category") orelse "");
        try testing.expectEqualStrings("model.generate", json.string(data, "operation") orelse "");
        try testing.expect(!json.has(data, "cause"));
        try testing.expect(!json.has(data, "message"));
        try testing.expect(!json.has(data, "stack"));
    }
    try testing.expect(found);
}
