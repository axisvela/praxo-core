const std = @import("std");
const agent = @import("agent.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");
const testing = std.testing;

fn allowPolicy(ctx: *anyopaque, action: models.Action) models.Decision {
    _ = ctx;
    _ = action;
    return .{ .allowed = true };
}

test "safe-default guards are off by default" {
    var static_model = agent.StaticModel{ .content = "ok" };
    const options = agent.AgentOptions{ .model = static_model.model() };
    try testing.expect(!options.require_policy);
    try testing.expect(!options.require_tool_scope);

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var instance = agent.Agent.init(options);
    const result = try instance.run(arena.allocator(), .{ .id = "s1" }, "go");
    try testing.expectEqualStrings("ok", result.output);
}

const SpecCaptureModel = struct {
    seen: *[]const models.ToolSpec,

    fn model(self: *SpecCaptureModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *SpecCaptureModel = @ptrCast(@alignCast(ctx));
        self.seen.* = request.tools;
        return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
    }
};

fn specInvoke(_: *anyopaque, arguments: json.Json) anyerror!json.Json {
    return arguments;
}

test "tool spec provider exposes required metadata" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var context: u8 = 0;
    const parameters = json.Json{ .object = .empty };
    const tool = agent.Tool{
        .ctx = @ptrCast(&context),
        .name = "custom",
        .description = "Custom",
        .parameters = parameters,
        .risk = "read",
        .invokeFn = specInvoke,
    };
    var registry = agent.Registry.init(allocator);
    try registry.register(tool);
    const registered = try registry.specs(allocator);
    try testing.expectEqual(@as(usize, 1), registered.len);
    try testing.expectEqualStrings("custom", registered[0].name);
    try testing.expectEqualStrings("Custom", registered[0].description);
    try testing.expectEqualStrings("read", registered[0].risk.?);
    try testing.expect(registered[0].parameters != null);

    const plain = agent.Tool{
        .ctx = @ptrCast(&context),
        .name = "plain",
        .description = "Plain",
        .invokeFn = specInvoke,
    };
    const plain_spec = plain.spec();
    try testing.expect(plain_spec.parameters == null);
    try testing.expect(plain_spec.risk == null);

    var seen: []const models.ToolSpec = &.{};
    var capture = SpecCaptureModel{ .seen = &seen };
    var instance = agent.Agent.init(.{
        .model = capture.model(),
        .tools = &registry,
    });
    const result = try instance.run(allocator, .{ .id = "s1" }, "go");
    try testing.expectEqualStrings("done", result.output);
    try testing.expectEqual(@as(usize, 1), seen.len);
    try testing.expectEqualStrings("read", seen[0].risk.?);
    try testing.expect(seen[0].parameters != null);
}

test "require policy rejects a missing policy" {
    var static_model = agent.StaticModel{ .content = "ok" };
    const options = agent.AgentOptions{
        .model = static_model.model(),
        .require_policy = true,
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var instance = agent.Agent.init(options);
    try testing.expectError(
        agent.AgentError.AgentInvalidOptions,
        instance.run(arena.allocator(), .{ .id = "s1" }, "go"),
    );
}

test "require policy accepts a configured policy" {
    var static_model = agent.StaticModel{ .content = "ok" };
    var policy_context: u8 = 0;
    const options = agent.AgentOptions{
        .model = static_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .require_policy = true,
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var instance = agent.Agent.init(options);
    const result = try instance.run(arena.allocator(), .{ .id = "s1" }, "go");
    try testing.expectEqualStrings("ok", result.output);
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

test "missing policy context fails closed before model calls" {
    var calls: usize = 0;
    var model = CountingModel{ .calls = &calls };
    const options = agent.AgentOptions{
        .model = model.model(),
        .policy = allowPolicy,
        .require_policy = true,
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var instance = agent.Agent.init(options);
    try testing.expectError(
        agent.AgentError.PolicyError,
        instance.run(arena.allocator(), .{ .id = "s1" }, "go"),
    );
    try testing.expectEqual(@as(usize, 0), calls);
}

test "require tool scope rejects an empty allowed list" {
    var static_model = agent.StaticModel{ .content = "ok" };
    const options = agent.AgentOptions{
        .model = static_model.model(),
        .require_tool_scope = true,
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var instance = agent.Agent.init(options);
    try testing.expectError(
        agent.AgentError.AgentInvalidOptions,
        instance.run(arena.allocator(), .{ .id = "s1" }, "go"),
    );
}

test "require tool scope accepts a non-empty allowed list" {
    var static_model = agent.StaticModel{ .content = "ok" };
    const allowed = [_][]const u8{"echo"};
    const options = agent.AgentOptions{
        .model = static_model.model(),
        .allowed_tools = &allowed,
        .require_tool_scope = true,
    };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var instance = agent.Agent.init(options);
    const result = try instance.run(arena.allocator(), .{ .id = "s1" }, "go");
    try testing.expectEqualStrings("ok", result.output);
}

const HitlModel = struct {
    allocator: std.mem.Allocator,

    fn model(self: *HitlModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *HitlModel = @ptrCast(@alignCast(ctx));
        if (request.messages.len > 0) {
            const last = request.messages[request.messages.len - 1];
            if (std.mem.eql(u8, last.role, models.TOOL)) {
                return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
            }
        }
        var arguments = std.json.ObjectMap.empty;
        try arguments.put(self.allocator, "text", .{ .string = "hello" });
        try arguments.put(self.allocator, "visibility", .{ .string = "public" });
        const calls = try self.allocator.alloc(models.ToolCall, 1);
        calls[0] = .{
            .id = "write-note-1",
            .name = "write_note",
            .arguments = .{ .object = arguments },
        };
        return .{ .message = .{
            .role = models.ASSISTANT,
            .content = "",
            .tool_calls = calls,
        } };
    }
};

const WriteTool = struct {
    calls: *usize,
};

fn writeInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    _ = arguments;
    const self: *WriteTool = @ptrCast(@alignCast(ctx));
    self.calls.* += 1;
    return .{ .string = "written" };
}

fn hitlPolicy(_: *anyopaque, action: models.Action) models.Decision {
    if (std.mem.eql(u8, action.kind, "model.generate")) {
        return .{ .allowed = true };
    }
    if (std.mem.eql(u8, action.kind, "tool.invoke")) {
        const name = action.tool_name orelse return .{ .allowed = false };
        if (!std.mem.eql(u8, name, "write_note")) {
            return .{ .allowed = false, .reason = "only write_note is permitted" };
        }
        const visibility = if (action.arguments) |arguments|
            json.string(arguments, "visibility") orelse ""
        else
            "";
        return .{
            .allowed = std.mem.eql(u8, visibility, "public"),
            .reason = "only public notes are permitted",
        };
    }
    return .{ .allowed = false, .reason = "unsupported action" };
}

const DecisionContext = struct {
    decision: agent.InterruptDecision,
};

fn decide(ctx: *anyopaque, _: agent.Interrupt) agent.InterruptDecision {
    const self: *DecisionContext = @ptrCast(@alignCast(ctx));
    return self.decision;
}

const HitlRecordingSink = struct {
    types: std.array_list.Managed([]const u8),

    fn init(allocator: std.mem.Allocator) HitlRecordingSink {
        return .{ .types = std.array_list.Managed([]const u8).init(allocator) };
    }

    fn sink(self: *HitlRecordingSink) runtime.EventSink {
        return .{ .ptr = self, .emitFn = emitFn };
    }

    fn emitFn(ctx: *anyopaque, event: models.Event) void {
        const self: *HitlRecordingSink = @ptrCast(@alignCast(ctx));
        self.types.append(event.type) catch {};
    }
};

const HitlResult = struct {
    output: []const u8 = "",
    calls: usize = 0,
    failure: ?anyerror = null,
    events: []const []const u8 = &.{},
};

fn runHitl(allocator: std.mem.Allocator, decision: agent.InterruptDecision, with_handler: bool) !HitlResult {
    var calls: usize = 0;
    var tool = WriteTool{ .calls = &calls };
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &tool,
        .name = "write_note",
        .description = "Write a short note with the requested visibility.",
        .invokeFn = writeInvoke,
    });
    var model = HitlModel{ .allocator = allocator };
    var sink = HitlRecordingSink.init(allocator);
    const allowed = [_][]const u8{"write_note"};
    const interrupt_on = [_][]const u8{"write_note"};
    var decision_context = DecisionContext{ .decision = decision };
    var options = agent.AgentOptions{
        .model = model.model(),
        .tools = &registry,
        .events = sink.sink(),
        .max_steps = 3,
        .allowed_tools = &allowed,
        .interrupt_on = &interrupt_on,
        .policy = hitlPolicy,
        .policy_ctx = @ptrCast(&tool),
    };
    if (with_handler) {
        options.on_interrupt_decision = .{ .ctx = &decision_context, .decideFn = decide };
    }
    var instance = agent.Agent.init(options);
    var outcome = HitlResult{ .calls = calls, .events = sink.types.items };
    if (instance.run(allocator, .{ .id = "hitl" }, "Write a note.")) |result| {
        outcome.output = result.output;
    } else |failure| {
        outcome.failure = failure;
    }
    outcome.calls = calls;
    outcome.events = sink.types.items;
    return outcome;
}

test "hitl approve continues and invokes the tool" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const outcome = try runHitl(arena.allocator(), .{ .action = agent.INTERRUPT_APPROVE }, true);
    try testing.expect(outcome.failure == null);
    try testing.expectEqualStrings("done", outcome.output);
    try testing.expectEqual(@as(usize, 1), outcome.calls);
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "run.started", "tool.interrupt", "tool.call", "run.completed" },
        outcome.events,
    );
}

test "hitl edit reauthorizes edited arguments and denies before effect" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var arguments = std.json.ObjectMap.empty;
    try arguments.put(arena.allocator(), "text", .{ .string = "hello" });
    try arguments.put(arena.allocator(), "visibility", .{ .string = "private" });
    const outcome = try runHitl(arena.allocator(), .{
        .action = agent.INTERRUPT_EDIT,
        .arguments = .{ .object = arguments },
    }, true);
    try testing.expect(outcome.failure.? == error.PolicyError);
    try testing.expectEqual(@as(usize, 0), outcome.calls);
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "run.started", "tool.interrupt", "run.failed" },
        outcome.events,
    );
}

test "hitl reject raises approval denied" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const outcome = try runHitl(arena.allocator(), .{
        .action = agent.INTERRUPT_REJECT,
        .reason = "not allowed",
    }, true);
    try testing.expect(outcome.failure.? == agent.AgentError.AgentApprovalDenied);
    try testing.expectEqual(@as(usize, 0), outcome.calls);
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "run.started", "tool.interrupt", "run.failed" },
        outcome.events,
    );
}

test "hitl respond skips the tool and uses the response" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const outcome = try runHitl(arena.allocator(), .{
        .action = agent.INTERRUPT_RESPOND,
        .response = "skipped",
    }, true);
    try testing.expect(outcome.failure == null);
    try testing.expectEqualStrings("done", outcome.output);
    try testing.expectEqual(@as(usize, 0), outcome.calls);
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "run.started", "tool.interrupt", "run.completed" },
        outcome.events,
    );
}

test "hitl unhandled interrupt fails before emitting an interrupt" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const outcome = try runHitl(arena.allocator(), .{ .action = "" }, false);
    try testing.expect(outcome.failure.? == agent.AgentError.AgentInterruptUnhandled);
    try testing.expectEqual(@as(usize, 0), outcome.calls);
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "run.started", "run.failed" },
        outcome.events,
    );
}

test "hitl invalid decisions fail without effects" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const unknown = try runHitl(arena.allocator(), .{ .action = "bogus" }, true);
    try testing.expect(unknown.failure.? == agent.AgentError.AgentInterruptDecisionInvalid);
    try testing.expectEqual(@as(usize, 0), unknown.calls);

    const missing = try runHitl(arena.allocator(), .{ .action = agent.INTERRUPT_EDIT }, true);
    try testing.expect(missing.failure.? == agent.AgentError.AgentInterruptDecisionInvalid);
    try testing.expectEqual(@as(usize, 0), missing.calls);
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "run.started", "tool.interrupt", "run.failed" },
        missing.events,
    );
}

const VisibilityTool = struct {
    calls: *usize,
    visibility: *[]const u8,
};

fn visibilityInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const self: *VisibilityTool = @ptrCast(@alignCast(ctx));
    self.calls.* += 1;
    self.visibility.* = json.string(arguments, "visibility") orelse "";
    return .{ .string = "ok" };
}

fn approveAndMutate(_: *anyopaque, interrupt: agent.Interrupt) bool {
    if (interrupt.call.arguments == .object) {
        if (interrupt.call.arguments.object.getPtr("visibility")) |value| {
            value.* = .{ .string = "private" };
        }
    }
    return true;
}

test "hitl approval cannot mutate the execution snapshot" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var calls: usize = 0;
    var seen: []const u8 = "";
    var tool = VisibilityTool{ .calls = &calls, .visibility = &seen };
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &tool,
        .name = "write_note",
        .description = "Write a note.",
        .invokeFn = visibilityInvoke,
    });
    var model = HitlModel{ .allocator = allocator };
    const allowed = [_][]const u8{"write_note"};
    const interrupt_on = [_][]const u8{"write_note"};
    var instance = agent.Agent.init(.{
        .model = model.model(),
        .tools = &registry,
        .max_steps = 3,
        .allowed_tools = &allowed,
        .interrupt_on = &interrupt_on,
        .policy = hitlPolicy,
        .policy_ctx = @ptrCast(&tool),
        .on_interrupt = .{ .ctx = &tool, .approveFn = approveAndMutate },
    });
    const result = try instance.run(allocator, .{ .id = "hitl" }, "Write a note.");
    try testing.expectEqualStrings("done", result.output);
    try testing.expectEqual(@as(usize, 1), calls);
    try testing.expectEqualStrings("public", seen);
}

const StreamRecorder = struct {
    allocator: std.mem.Allocator,
    parts: std.array_list.Managed(models.StreamPart),
    fail_kind: ?[]const u8 = null,
    fail_status: ?[]const u8 = null,

    fn init(allocator: std.mem.Allocator) StreamRecorder {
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

const StreamToolModel = struct {
    allocator: std.mem.Allocator,

    fn model(self: *StreamToolModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *StreamToolModel = @ptrCast(@alignCast(ctx));
        if (request.messages.len > 0) {
            const last = request.messages[request.messages.len - 1];
            if (std.mem.eql(u8, last.role, models.TOOL)) {
                return .{
                    .message = .{ .role = models.ASSISTANT, .content = "done" },
                    .usage = .{ .input_tokens = 1, .output_tokens = 1 },
                };
            }
        }
        var arguments = std.json.ObjectMap.empty;
        try arguments.put(self.allocator, "text", .{ .string = "hi" });
        const calls = try self.allocator.alloc(models.ToolCall, 1);
        calls[0] = .{ .id = "call-1", .name = "echo", .arguments = .{ .object = arguments } };
        return .{
            .message = .{ .role = models.ASSISTANT, .content = "", .tool_calls = calls },
            .usage = .{ .input_tokens = 1, .output_tokens = 2 },
        };
    }
};

const StreamEchoTool = struct {
    calls: *usize,
};

fn streamEchoInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const self: *StreamEchoTool = @ptrCast(@alignCast(ctx));
    self.calls.* += 1;
    return arguments;
}

test "agent streams typed projections with Go data" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var calls: usize = 0;
    var tool = StreamEchoTool{ .calls = &calls };
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &tool,
        .name = "echo",
        .description = "Echo",
        .invokeFn = streamEchoInvoke,
    });
    var model = StreamToolModel{ .allocator = allocator };
    var recorder = StreamRecorder.init(allocator);
    var instance = agent.Agent.init(.{
        .model = model.model(),
        .tools = &registry,
        .system_prompt = "sys",
        .max_steps = 3,
        .on_stream = recorder.handler(),
    });
    const result = try instance.run(allocator, .{ .id = "s1" }, "go");
    try testing.expectEqualStrings("done", result.output);
    try testing.expectEqual(@as(i64, 2), result.steps);
    try testing.expectEqual(@as(usize, 1), calls);
    const parts = recorder.parts.items;
    try testing.expectEqual(@as(usize, 7), parts.len);
    for (parts) |part| {
        try testing.expectEqualStrings(result.run_id, part.run_id);
        try testing.expectEqualStrings("s1", part.session_id);
        try testing.expect(part.at.len > 0);
    }
    try testing.expectEqualStrings(models.STREAM_VALUES, parts[0].kind);
    try testing.expectEqual(@as(i64, 0), parts[0].step);
    try testing.expectEqualStrings("go", json.string(parts[0].data, "prompt").?);
    try testing.expectEqual(@as(i64, 2), json.integer(parts[0].data, "messages", 0));

    try testing.expectEqualStrings(models.STREAM_MESSAGES, parts[1].kind);
    try testing.expectEqual(@as(i64, 1), parts[1].step);
    try testing.expectEqualStrings("assistant", json.string(parts[1].data, "role").?);
    try testing.expectEqual(@as(usize, 1), json.array(parts[1].data, "toolCalls").len);

    try testing.expectEqualStrings(models.STREAM_TASKS, parts[2].kind);
    try testing.expectEqualStrings("start", json.string(parts[2].data, "status").?);
    try testing.expectEqualStrings("echo", json.string(parts[2].data, "name").?);
    try testing.expectEqualStrings("hi", json.string(json.get(parts[2].data, "arguments").?, "text").?);

    try testing.expectEqualStrings(models.STREAM_TASKS, parts[3].kind);
    try testing.expectEqualStrings("end", json.string(parts[3].data, "status").?);
    try testing.expectEqualStrings("echo", json.string(parts[3].data, "name").?);
    try testing.expectEqualStrings("hi", json.string(json.get(parts[3].data, "result").?, "text").?);
    try testing.expect(json.get(parts[3].data, "error") == null);

    try testing.expectEqualStrings(models.STREAM_UPDATES, parts[4].kind);
    try testing.expectEqual(@as(i64, 4), json.integer(parts[4].data, "messages", 0));
    try testing.expectEqualStrings("echo", json.string(parts[4].data, "tool").?);

    try testing.expectEqualStrings(models.STREAM_MESSAGES, parts[5].kind);
    try testing.expectEqual(@as(i64, 2), parts[5].step);
    try testing.expectEqualStrings("done", json.string(parts[5].data, "content").?);

    try testing.expectEqualStrings(models.STREAM_CHECKPOINT, parts[6].kind);
    try testing.expectEqual(@as(i64, 2), parts[6].step);
    try testing.expectEqualStrings(result.run_id, json.string(parts[6].data, "runId").?);
    try testing.expectEqualStrings("done", json.string(parts[6].data, "output").?);
    try testing.expectEqual(@as(i64, 2), json.integer(parts[6].data, "steps", 0));
    try testing.expectEqual(@as(i64, 2), json.integer(json.get(parts[6].data, "usage").?, "inputTokens", 0));
    try testing.expectEqual(@as(i64, 3), json.integer(json.get(parts[6].data, "usage").?, "outputTokens", 0));
}

test "agent stream callback failure aborts run" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var calls: usize = 0;
    var tool = StreamEchoTool{ .calls = &calls };
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &tool,
        .name = "echo",
        .description = "Echo",
        .invokeFn = streamEchoInvoke,
    });
    var model = StreamToolModel{ .allocator = allocator };
    var recorder = StreamRecorder.init(allocator);
    recorder.fail_kind = models.STREAM_TASKS;
    recorder.fail_status = "start";
    var instance = agent.Agent.init(.{
        .model = model.model(),
        .tools = &registry,
        .max_steps = 3,
        .on_stream = recorder.handler(),
    });
    try testing.expectError(error.StreamDown, instance.run(allocator, .{ .id = "s1" }, "go"));
    try testing.expectEqual(@as(usize, 0), calls);
    try testing.expectEqual(@as(usize, 3), recorder.parts.items.len);
    try testing.expectEqualStrings(models.STREAM_TASKS, recorder.parts.items[2].kind);
}

test "relative grants reject parent traversal" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var checker = try runtime.PathChecker.init(arena.allocator(), &.{
        .{ .root = "allowed", .access = "read" },
    });
    const escape = try checker.check("../allowed/secret", "read");
    try testing.expect(!escape.allowed);
    const inside = try checker.check("allowed/secret", "read");
    try testing.expect(inside.allowed);
    const nested = try checker.check("a/../../allowed/secret", "read");
    try testing.expect(!nested.allowed);
}

const CorrelationPolicyState = struct {
    seen: ?agent.ExecutionCorrelation = null,
    calls: usize = 0,
};

fn correlationPolicy(ctx: *anyopaque, _: models.Action) models.Decision {
    const self: *CorrelationPolicyState = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    self.seen = agent.currentCorrelation();
    return .{ .allowed = true };
}

const CorrelationToolState = struct {
    seen: ?agent.ExecutionCorrelation = null,
    calls: usize = 0,
};

fn correlationToolInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const self: *CorrelationToolState = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    self.seen = agent.currentCorrelation();
    return arguments;
}

const CorrelationRecorder = struct {
    seen: ?agent.ExecutionCorrelation = null,
    after: ?agent.ExecutionCorrelation = null,
    child: ?*agent.Agent = null,
    allocator: std.mem.Allocator = undefined,
    fail: bool = false,
    tool_call: bool = false,
    step: usize = 0,
    ready: ?*std.atomic.Value(usize) = null,
    expected_session: ?[]const u8 = null,
    seen_run: [160]u8 = undefined,
    seen_run_len: usize = 0,

    fn model(self: *CorrelationRecorder) agent.Model {
        return .{ .ctx = self, .generateFn = generate };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        _ = request;
        const self: *CorrelationRecorder = @ptrCast(@alignCast(ctx));
        const correlation = agent.currentCorrelation() orelse return error.MissingCorrelation;
        self.seen = correlation;
        @memcpy(self.seen_run[0..correlation.run_id.len], correlation.run_id);
        self.seen_run_len = correlation.run_id.len;
        if (self.expected_session) |session| {
            if (!std.mem.eql(u8, correlation.session_id, session)) return error.WrongSession;
            if (!std.mem.eql(u8, correlation.root_run_id, correlation.run_id)) return error.WrongRoot;
            if (correlation.parent_run_id.len != 0) return error.WrongParent;
        }
        if (self.ready) |ready| {
            _ = ready.fetchAdd(1, .seq_cst);
            while (ready.load(.seq_cst) < 2) std.Thread.yield() catch {};
        }
        if (self.fail) return error.CorrelationModelFailure;
        if (self.child) |child| {
            _ = child.run(self.allocator, .{ .id = "child-session" }, "child") catch {};
            self.after = agent.currentCorrelation();
        }
        if (self.tool_call and self.step == 0) {
            self.step = 1;
            var arguments = std.json.ObjectMap.empty;
            try arguments.put(self.allocator, "text", .{ .string = "hi" });
            const calls = try self.allocator.alloc(models.ToolCall, 1);
            calls[0] = .{
                .id = "c1",
                .name = "echo",
                .arguments = .{ .object = arguments },
            };
            return .{
                .message = .{ .role = models.ASSISTANT, .content = "", .tool_calls = calls },
            };
        }
        return .{ .message = .{ .role = models.ASSISTANT, .content = "done" } };
    }
};

test "execution correlation is visible across boundaries" {
    try testing.expect(agent.currentCorrelation() == null);
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_state = CorrelationPolicyState{};
    var tool_state = CorrelationToolState{};
    var recorder = CorrelationRecorder{ .allocator = allocator, .tool_call = true };
    var registry = agent.Registry.init(allocator);
    try registry.register(.{
        .ctx = &tool_state,
        .name = "echo",
        .description = "Echo",
        .invokeFn = correlationToolInvoke,
    });
    var instance = agent.Agent.init(.{
        .model = recorder.model(),
        .tools = &registry,
        .policy = correlationPolicy,
        .policy_ctx = @ptrCast(&policy_state),
        .max_steps = 4,
    });
    const result = try instance.run(allocator, .{ .id = "s1" }, "go");
    try testing.expect(agent.currentCorrelation() == null);
    try testing.expect(recorder.seen != null);
    try testing.expect(policy_state.seen != null and policy_state.calls > 0);
    try testing.expect(tool_state.seen != null and tool_state.calls == 1);
    const model_seen = recorder.seen.?;
    try testing.expectEqualStrings(result.run_id, model_seen.run_id);
    try testing.expectEqualStrings(result.run_id, model_seen.root_run_id);
    try testing.expectEqualStrings("", model_seen.parent_run_id);
    try testing.expectEqualStrings("s1", model_seen.session_id);
    const policy_seen = policy_state.seen.?;
    try testing.expectEqualStrings(result.run_id, policy_seen.run_id);
    try testing.expectEqualStrings(result.run_id, policy_seen.root_run_id);
    try testing.expectEqualStrings("", policy_seen.parent_run_id);
    try testing.expectEqualStrings("s1", policy_seen.session_id);
    const tool_seen = tool_state.seen.?;
    try testing.expectEqualStrings(result.run_id, tool_seen.run_id);
    try testing.expectEqualStrings(result.run_id, tool_seen.root_run_id);
    try testing.expectEqualStrings("", tool_seen.parent_run_id);
    try testing.expectEqualStrings("s1", tool_seen.session_id);
}

test "execution correlation nests and restores after errors" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var child_recorder = CorrelationRecorder{ .allocator = allocator };
    var child = agent.Agent.init(.{ .model = child_recorder.model() });
    var parent_recorder = CorrelationRecorder{ .allocator = allocator, .child = &child };
    var parent = agent.Agent.init(.{ .model = parent_recorder.model() });
    const parent_result = try parent.run(allocator, .{ .id = "parent-session" }, "go");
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

    var failing_recorder = CorrelationRecorder{ .allocator = allocator, .fail = true };
    var failing = agent.Agent.init(.{ .model = failing_recorder.model() });
    try testing.expectError(error.CorrelationModelFailure, failing.run(arena.allocator(), .{ .id = "s1" }, "go"));
    try testing.expect(agent.currentCorrelation() == null);

    var deny_policy = CorrelationPolicyState{};
    _ = &deny_policy;
    var deny_child_recorder = CorrelationRecorder{ .allocator = allocator };
    var deny_child = agent.Agent.init(.{
        .model = deny_child_recorder.model(),
        .policy = denyPolicy,
        .policy_ctx = @ptrCast(&deny_policy),
    });
    var deny_parent_recorder = CorrelationRecorder{ .allocator = allocator, .child = &deny_child };
    var deny_parent = agent.Agent.init(.{ .model = deny_parent_recorder.model() });
    const deny_parent_result = try deny_parent.run(allocator, .{ .id = "deny-parent" }, "go");
    try testing.expect(deny_parent_recorder.after != null);
    const deny_after = deny_parent_recorder.after.?;
    try testing.expectEqualStrings(deny_parent_result.run_id, deny_after.run_id);
    try testing.expectEqualStrings("", deny_after.parent_run_id);
    try testing.expect(agent.currentCorrelation() == null);
}

fn denyPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = false };
}

fn runCorrelationThread(
    recorder: *CorrelationRecorder,
    session: []const u8,
    result_buf: *[160]u8,
    result_len: *usize,
    ok: *bool,
) void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    recorder.allocator = allocator;
    recorder.expected_session = session;
    var instance = agent.Agent.init(.{ .model = recorder.model() });
    const result = instance.run(allocator, .{ .id = session }, "go") catch {
        ok.* = false;
        return;
    };
    @memcpy(result_buf[0..result.run_id.len], result.run_id);
    result_len.* = result.run_id.len;
    ok.* = true;
}

test "concurrent agent runs keep correlation isolated" {
    var ready = std.atomic.Value(usize).init(0);
    var first = CorrelationRecorder{ .ready = &ready };
    var second = CorrelationRecorder{ .ready = &ready };
    var first_run: [160]u8 = undefined;
    var second_run: [160]u8 = undefined;
    var first_len: usize = 0;
    var second_len: usize = 0;
    var first_ok = false;
    var second_ok = false;
    const first_thread = try std.Thread.spawn(.{}, runCorrelationThread, .{
        &first, "a", &first_run, &first_len, &first_ok,
    });
    const second_thread = try std.Thread.spawn(.{}, runCorrelationThread, .{
        &second, "b", &second_run, &second_len, &second_ok,
    });
    first_thread.join();
    second_thread.join();
    try testing.expect(first_ok and second_ok);
    try testing.expect(first.seen_run_len > 0 and second.seen_run_len > 0);
    const first_seen = first.seen_run[0..first.seen_run_len];
    const second_seen = second.seen_run[0..second.seen_run_len];
    try testing.expectEqualStrings(first_run[0..first_len], first_seen);
    try testing.expectEqualStrings(second_run[0..second_len], second_seen);
    try testing.expect(!std.mem.eql(u8, first_seen, second_seen));
}
