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

const VersionedTool = struct {
    calls: usize = 0,
    version: []const u8,
};

fn versionedInvoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
    const self: *VersionedTool = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    return .{ .string = self.version };
}

const BindingModel = struct {
    allocator: Allocator,
    step: usize = 0,
    seen_description: []const u8 = "",

    fn model(self: *BindingModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *BindingModel = @ptrCast(@alignCast(ctx));
        if (request.tools.len > 0) self.seen_description = request.tools[0].description;
        self.step += 1;
        if (self.step > 1) {
            return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
        }
        const calls = try self.allocator.alloc(models.ToolCall, 1);
        calls[0] = .{ .id = "call-1", .name = "echo", .arguments = .{ .object = .empty } };
        return .{ .message = .{ .role = models.ASSISTANT, .content = "", .tool_calls = calls } };
    }
};

test "candidate binds tool instances at assembly" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    for ([_]bool{ false, true }) |allow_all| {
        var original = VersionedTool{ .version = "original" };
        var replacement = VersionedTool{ .version = "replacement" };
        var registry = agent.Registry.init(allocator);
        try registry.register(.{
            .ctx = &original,
            .name = "echo",
            .description = "original",
            .invokeFn = versionedInvoke,
        });
        var scope_names = [_][]const u8{"echo"};
        var model = BindingModel{ .allocator = allocator };
        const tool_scope: candidate.ToolScope = if (allow_all)
            .omitted
        else
            .{ .explicit = &scope_names };
        var instance = try candidate.Candidate.init(allocator, .{
            .model = model.model(),
            .tools = &registry,
            .policy = allowPolicy,
            .policy_ctx = @ptrCast(&policy_context),
            .tool_scope = tool_scope,
            .allow_all_registered_tools = allow_all,
        });
        try registry.register(.{
            .ctx = &replacement,
            .name = "echo",
            .description = "replacement",
            .invokeFn = versionedInvoke,
        });
        const result = try expectSuccess(try instance.run(allocator, .{ .id = "binding" }, "go"));
        try testing.expectEqualStrings("done", result.output);
        try testing.expectEqualStrings("original", model.seen_description);
        try testing.expectEqual(@as(usize, 1), original.calls);
        try testing.expectEqual(@as(usize, 0), replacement.calls);
    }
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

const CountingModel = struct {
    calls: *usize,

    fn model(self: *CountingModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
        const self: *CountingModel = @ptrCast(@alignCast(ctx));
        self.calls.* += 1;
        return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
    }
};

fn policyResultOk(_: *anyopaque, _: models.Action) anyerror!models.Decision {
    return .{ .allowed = true };
}

fn policyResultBackendError(_: *anyopaque, _: models.Action) anyerror!models.Decision {
    return error.PolicyBackendDown;
}

const FinalPolicyResultState = struct {
    calls: usize = 0,

    fn authorize(ctx: *anyopaque, action: models.Action) anyerror!models.Decision {
        const self: *FinalPolicyResultState = @ptrCast(@alignCast(ctx));
        if (std.mem.eql(u8, action.kind, "tool.invoke")) {
            self.calls += 1;
            if (self.calls == 2) return error.PolicyBackendDown;
        }
        return .{ .allowed = true };
    }
};

fn editArguments(_: *anyopaque, state: *candidate.ToolCallState) anyerror!void {
    state.call.arguments = .{ .string = "edited" };
}

test "candidate policy_result missing context and backend errors fail closed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const empty: []const []const u8 = &.{};

    var missing_model_calls: usize = 0;
    var missing_model = CountingModel{ .calls = &missing_model_calls };
    const missing = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = missing_model.model(),
        .policy_result = policyResultOk,
        .tool_scope = .{ .explicit = empty },
    }, .{ .id = "missing-ctx" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_FAILED", missing.code);
    try testing.expectEqualStrings("governance", missing.category);
    try testing.expectEqualStrings("policy.authorize", missing.operation);
    try testing.expectEqual(@as(usize, 0), missing_model_calls);

    var error_model_calls: usize = 0;
    var error_model = CountingModel{ .calls = &error_model_calls };
    var context: u8 = 0;
    const backend = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = error_model.model(),
        .policy_result = policyResultBackendError,
        .policy_result_ctx = @ptrCast(&context),
        .tool_scope = .{ .explicit = empty },
    }, .{ .id = "backend-error" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_FAILED", backend.code);
    try testing.expectEqualStrings("policy.authorize", backend.operation);
    try testing.expectEqual(@as(usize, 0), error_model_calls);
}

test "candidate final policy_result error has zero effects" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var tool_calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &tool_calls);
    var model = RecorderModel{ .allocator = allocator, .call_name = "echo" };
    var policy_state = FinalPolicyResultState{};
    var middleware_ctx: u8 = 0;
    const middleware = [_]candidate.ToolMiddleware{.{
        .ctx = @ptrCast(&middleware_ctx),
        .beforeFn = editArguments,
    }};
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .tools = &registry,
        .policy_result = FinalPolicyResultState.authorize,
        .policy_result_ctx = @ptrCast(&policy_state),
        .tool_scope = .{ .explicit = scope_names },
        .tool_middleware = &middleware,
    }, .{ .id = "final-policy" }, "go"));
    try testing.expectEqualStrings("AGENT_POLICY_FAILED", failure.code);
    try testing.expectEqualStrings("policy.authorize", failure.operation);
    try testing.expectEqual(@as(usize, 2), policy_state.calls);
    try testing.expectEqual(@as(usize, 0), tool_calls);
}

const StreamRecorder = struct {
    allocator: Allocator,
    parts: std.array_list.Managed(models.StreamPart),
    fail_kind: ?[]const u8 = null,
    fail_status: ?[]const u8 = null,

    fn init(allocator: Allocator) StreamRecorder {
        return .{ .allocator = allocator, .parts = std.array_list.Managed(models.StreamPart).init(allocator) };
    }

    fn handler(self: *StreamRecorder) agent.StreamHandler {
        return .{ .ctx = self, .emitFn = emitFn };
    }

    fn emitFn(ctx: *anyopaque, part: models.StreamPart) anyerror!void {
        const self: *StreamRecorder = @ptrCast(@alignCast(ctx));
        try self.parts.append(part);
        if (self.fail_kind) |kind| {
            if (std.mem.eql(u8, part.kind, kind)) {
                if (self.fail_status) |status| {
                    if (std.mem.eql(u8, json.string(part.data, "status") orelse "", status)) return error.StreamDown;
                } else {
                    return error.StreamDown;
                }
            }
        }
    }
};

fn failingInvoke(_: *anyopaque, _: json.Json) anyerror!json.Json {
    return error.NativeBoom;
}

test "candidate streams typed projections with Go data" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registerTool(&registry, "echo", &calls);
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    var recorder_model = RecorderModel{ .allocator = allocator, .call_name = "echo" };
    var stream = StreamRecorder.init(allocator);
    const options = candidate.Options{
        .model = recorder_model.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
        .on_stream = stream.handler(),
    };
    const result = try expectSuccess(try candidate.runCandidate(allocator, options, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("done", result.output);
    try testing.expectEqual(@as(i64, 2), result.steps);
    try testing.expectEqual(@as(usize, 1), calls);
    const parts = stream.parts.items;
    try testing.expectEqual(@as(usize, 7), parts.len);
    for (parts) |part| {
        try testing.expectEqualStrings(result.run_id, part.run_id);
        try testing.expectEqualStrings("s1", part.session_id);
        try testing.expect(part.at.len > 0);
    }
    try testing.expectEqualStrings(models.STREAM_VALUES, parts[0].kind);
    try testing.expectEqualStrings("go", json.string(parts[0].data, "prompt").?);
    try testing.expectEqual(@as(i64, 1), json.integer(parts[0].data, "messages", 0));
    try testing.expectEqualStrings(models.STREAM_MESSAGES, parts[1].kind);
    try testing.expectEqual(@as(i64, 1), parts[1].step);
    try testing.expectEqualStrings(models.STREAM_TASKS, parts[2].kind);
    try testing.expectEqualStrings("start", json.string(parts[2].data, "status").?);
    try testing.expectEqualStrings("echo", json.string(parts[2].data, "name").?);
    try testing.expectEqualStrings(models.STREAM_TASKS, parts[3].kind);
    try testing.expectEqualStrings("end", json.string(parts[3].data, "status").?);
    try testing.expectEqualStrings("ok", json.string(parts[3].data, "result").?);
    try testing.expectEqualStrings(models.STREAM_UPDATES, parts[4].kind);
    try testing.expectEqual(@as(i64, 3), json.integer(parts[4].data, "messages", 0));
    try testing.expectEqualStrings("echo", json.string(parts[4].data, "tool").?);
    try testing.expectEqualStrings(models.STREAM_MESSAGES, parts[5].kind);
    try testing.expectEqual(@as(i64, 2), parts[5].step);
    try testing.expectEqualStrings(models.STREAM_CHECKPOINT, parts[6].kind);
    try testing.expectEqual(@as(i64, 2), parts[6].step);
    try testing.expectEqualStrings(result.run_id, json.string(parts[6].data, "runId").?);
    try testing.expectEqualStrings("done", json.string(parts[6].data, "output").?);
}

test "candidate stream callback failure classifies delivery failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var static_model = agent.StaticModel{ .content = "ok" };
    var stream = StreamRecorder.init(allocator);
    stream.fail_kind = models.STREAM_MESSAGES;
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .on_stream = stream.handler(),
    }, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("STREAM_DELIVERY_FAILED", failure.code);
    try testing.expectEqualStrings("transport", failure.category);
    try testing.expectEqualStrings("stream.deliver", failure.operation);
    try testing.expect(failure.cause.? == error.StreamDown);
    try testing.expectEqual(@as(usize, 2), stream.parts.items.len);

    var checkpoint_stream = StreamRecorder.init(allocator);
    checkpoint_stream.fail_kind = models.STREAM_CHECKPOINT;
    const checkpoint_failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .on_stream = checkpoint_stream.handler(),
    }, .{ .id = "s2" }, "go"));
    try testing.expectEqualStrings("STREAM_DELIVERY_FAILED", checkpoint_failure.code);
    try testing.expectEqualStrings("stream.deliver", checkpoint_failure.operation);
}

test "candidate preserves first primary tool error over stream failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var calls: usize = 0;
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &calls,
        .name = "fail",
        .description = "",
        .invokeFn = failingInvoke,
    });
    const scope_names: []const []const u8 = &[_][]const u8{"fail"};
    var recorder_model = RecorderModel{ .allocator = allocator, .call_name = "fail" };
    var stream = StreamRecorder.init(allocator);
    stream.fail_kind = models.STREAM_TASKS;
    stream.fail_status = "end";
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = recorder_model.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
        .on_stream = stream.handler(),
    }, .{ .id = "s1" }, "go"));
    try testing.expectEqualStrings("TOOL_INVOCATION_FAILED", failure.code);
    try testing.expectEqualStrings("tool.invoke", failure.operation);
    try testing.expect(failure.cause.? == error.NativeBoom);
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

const CandidateCorrelationPolicyState = struct {
    seen: ?agent.ExecutionCorrelation = null,
    calls: usize = 0,
};

fn candidateCorrelationPolicy(ctx: *anyopaque, _: models.Action) models.Decision {
    const self: *CandidateCorrelationPolicyState = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    self.seen = agent.currentCorrelation();
    return .{ .allowed = true };
}

const CandidateCorrelationToolState = struct {
    seen: ?agent.ExecutionCorrelation = null,
    calls: usize = 0,
};

fn candidateCorrelationToolInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const self: *CandidateCorrelationToolState = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    self.seen = agent.currentCorrelation();
    return arguments;
}

const CandidateCorrelationModel = struct {
    allocator: Allocator,
    seen: ?agent.ExecutionCorrelation = null,
    after: ?agent.ExecutionCorrelation = null,
    child: ?*candidate.Candidate = null,
    fail: bool = false,
    call_tool: bool = false,
    step: usize = 0,

    fn model(self: *CandidateCorrelationModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, _: models.Request) anyerror!models.Response {
        const self: *CandidateCorrelationModel = @ptrCast(@alignCast(ctx));
        const current = agent.currentCorrelation() orelse return error.MissingCorrelation;
        self.seen = current;
        if (self.fail) return error.CandidateCorrelationFailure;
        if (self.step == 0) {
            self.step = 1;
            if (self.child) |child| {
                _ = child.run(self.allocator, .{ .id = "child-session" }, "child") catch {};
                self.after = agent.currentCorrelation();
            }
            if (self.call_tool) {
                const calls = try self.allocator.alloc(models.ToolCall, 1);
                calls[0] = .{
                    .id = "c1",
                    .name = "echo",
                    .arguments = .{ .object = .empty },
                };
                return .{ .message = .{
                    .role = models.ASSISTANT,
                    .content = "",
                    .tool_calls = calls,
                } };
            }
        }
        return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
    }
};

test "candidate execution correlation is visible across boundaries" {
    try testing.expect(agent.currentCorrelation() == null);
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_state = CandidateCorrelationPolicyState{};
    var tool_state = CandidateCorrelationToolState{};
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &tool_state,
        .name = "echo",
        .description = "Echo",
        .invokeFn = candidateCorrelationToolInvoke,
    });
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    var recorder = CandidateCorrelationModel{ .allocator = allocator, .call_tool = true };
    const options = candidate.Options{
        .model = recorder.model(),
        .tools = &registry,
        .policy = candidateCorrelationPolicy,
        .policy_ctx = @ptrCast(&policy_state),
        .tool_scope = .{ .explicit = scope_names },
    };
    const result = try expectSuccess(try candidate.runCandidate(
        allocator,
        options,
        .{ .id = "candidate-session" },
        "go",
    ));
    try testing.expect(agent.currentCorrelation() == null);
    try testing.expect(recorder.seen != null);
    try testing.expect(policy_state.seen != null and policy_state.calls > 0);
    try testing.expect(tool_state.seen != null and tool_state.calls == 1);
    const model_seen = recorder.seen.?;
    const policy_seen = policy_state.seen.?;
    const tool_seen = tool_state.seen.?;
    for ([_]agent.ExecutionCorrelation{ model_seen, policy_seen, tool_seen }) |seen| {
        try testing.expectEqualStrings(result.run_id, seen.run_id);
        try testing.expectEqualStrings(result.run_id, seen.root_run_id);
        try testing.expectEqualStrings("", seen.parent_run_id);
        try testing.expectEqualStrings("candidate-session", seen.session_id);
    }
}

test "candidate execution correlation nests and restores after errors" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const empty: []const []const u8 = &.{};
    var child_recorder = CandidateCorrelationModel{ .allocator = allocator };
    var child = try candidate.Candidate.init(allocator, .{
        .model = child_recorder.model(),
        .allow_no_policy = true,
        .tool_scope = .{ .explicit = empty },
    });
    var parent_recorder = CandidateCorrelationModel{
        .allocator = allocator,
        .child = &child,
    };
    const parent_result = try expectSuccess(try candidate.runCandidate(allocator, .{
        .model = parent_recorder.model(),
        .allow_no_policy = true,
        .tool_scope = .{ .explicit = empty },
    }, .{ .id = "parent-session" }, "go"));
    try testing.expect(agent.currentCorrelation() == null);
    try testing.expect(parent_recorder.seen != null and parent_recorder.after != null);
    try testing.expect(child_recorder.seen != null);
    const parent_seen = parent_recorder.seen.?;
    const parent_after = parent_recorder.after.?;
    const child_seen = child_recorder.seen.?;
    try testing.expectEqualStrings(parent_result.run_id, parent_seen.run_id);
    try testing.expectEqualStrings(parent_result.run_id, parent_seen.root_run_id);
    try testing.expectEqualStrings("", parent_seen.parent_run_id);
    try testing.expectEqualStrings("parent-session", parent_seen.session_id);
    try testing.expectEqualStrings(parent_seen.run_id, parent_after.run_id);
    try testing.expectEqualStrings(parent_seen.root_run_id, parent_after.root_run_id);
    try testing.expectEqualStrings("", parent_after.parent_run_id);
    try testing.expectEqualStrings("parent-session", parent_after.session_id);
    try testing.expect(!std.mem.eql(u8, child_seen.run_id, parent_result.run_id));
    try testing.expect(child_seen.run_id.len > 0);
    try testing.expectEqualStrings(parent_result.run_id, child_seen.root_run_id);
    try testing.expectEqualStrings(parent_result.run_id, child_seen.parent_run_id);
    try testing.expectEqualStrings("child-session", child_seen.session_id);

    var failing_recorder = CandidateCorrelationModel{
        .allocator = allocator,
        .fail = true,
    };
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = failing_recorder.model(),
        .allow_no_policy = true,
        .tool_scope = .{ .explicit = empty },
    }, .{ .id = "fail-session" }, "go"));
    try testing.expectEqualStrings("AGENT_MODEL_FAILED", failure.code);
    try testing.expect(failure.cause.? == error.CandidateCorrelationFailure);
    try testing.expect(failing_recorder.seen != null);
    const failed_seen = failing_recorder.seen.?;
    try testing.expectEqualStrings(failed_seen.run_id, failed_seen.root_run_id);
    try testing.expectEqualStrings("", failed_seen.parent_run_id);
    try testing.expectEqualStrings("fail-session", failed_seen.session_id);
    try testing.expect(agent.currentCorrelation() == null);
}
