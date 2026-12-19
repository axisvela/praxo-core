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
