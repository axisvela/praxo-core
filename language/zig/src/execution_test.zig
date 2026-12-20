const std = @import("std");
const agent = @import("agent.zig");
const candidate = @import("candidate.zig");
const execution = @import("execution.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");
const testing = std.testing;

const Allocator = std.mem.Allocator;

fn allowPolicy(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = true };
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

const EventLog = struct {
    types: std.array_list.Managed([]const u8),

    fn init(allocator: Allocator) EventLog {
        return .{ .types = std.array_list.Managed([]const u8).init(allocator) };
    }

    fn sink(self: *EventLog) runtime.EventSink {
        return .{ .ptr = self, .emitFn = emitFn };
    }

    fn emitFn(ctx: *anyopaque, event: models.Event) void {
        const self: *EventLog = @ptrCast(@alignCast(ctx));
        self.types.append(event.type) catch {};
    }
};

fn isCancellationProjection(part: models.StreamPart) bool {
    if (!std.mem.eql(u8, part.kind, models.STREAM_VALUES) or part.step != 0) return false;
    return std.mem.eql(u8, json.string(part.data, "status") orelse "", "cancelled");
}

const ProjectionLog = struct {
    allocator: Allocator,
    events: std.array_list.Managed([]const u8),
    parts: std.array_list.Managed(models.StreamPart),
    trace: std.array_list.Managed([]const u8),
    fail_on_cancelled: bool = false,
    cancelled_attempts: usize = 0,

    fn init(allocator: Allocator) ProjectionLog {
        return .{
            .allocator = allocator,
            .events = std.array_list.Managed([]const u8).init(allocator),
            .parts = std.array_list.Managed(models.StreamPart).init(allocator),
            .trace = std.array_list.Managed([]const u8).init(allocator),
        };
    }

    fn sink(self: *ProjectionLog) runtime.EventSink {
        return .{ .ptr = self, .emitFn = emitEventFn };
    }

    fn handler(self: *ProjectionLog) agent.StreamHandler {
        return .{ .ctx = self, .emitFn = emitStreamFn };
    }

    fn emitEventFn(ctx: *anyopaque, event: models.Event) void {
        const self: *ProjectionLog = @ptrCast(@alignCast(ctx));
        self.events.append(event.type) catch {};
        self.trace.append(std.fmt.allocPrint(self.allocator, "event:{s}", .{event.type}) catch return) catch {};
    }

    fn emitStreamFn(ctx: *anyopaque, part: models.StreamPart) anyerror!void {
        const self: *ProjectionLog = @ptrCast(@alignCast(ctx));
        try self.parts.append(part);
        if (isCancellationProjection(part)) {
            self.cancelled_attempts += 1;
            try self.trace.append("stream:cancelled");
            if (self.fail_on_cancelled) return error.StreamDown;
            return;
        }
        try self.trace.append(try std.fmt.allocPrint(self.allocator, "stream:{s}", .{part.kind}));
    }
};

const CompletionLog = struct {
    types: std.array_list.Managed([]const u8),
    token: ?*candidate.CancelToken = null,
    return_error: bool = false,

    fn init(allocator: Allocator) CompletionLog {
        return .{ .types = std.array_list.Managed([]const u8).init(allocator) };
    }

    fn sink(self: *CompletionLog) candidate.CompletionSink {
        return .{ .ctx = self, .emitFn = emitFn };
    }

    fn emitFn(ctx: *anyopaque, event: models.Event) !void {
        const self: *CompletionLog = @ptrCast(@alignCast(ctx));
        try self.types.append(event.type);
        if (self.token) |token| token.cancel();
        if (self.return_error) return error.CompletionDown;
    }
};

const RecordingTool = struct {
    allocator: Allocator,
    calls: usize = 0,
    last: ?json.Json = null,
    result: []const u8 = "result",

    fn tool(self: *RecordingTool, name: []const u8) agent.Tool {
        return .{ .ctx = self, .name = name, .description = "", .invokeFn = invoke };
    }

    fn invoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
        const self: *RecordingTool = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        self.last = try json.clone(self.allocator, arguments);
        return .{ .string = self.result };
    }
};

const ErroringTool = struct {
    calls: usize = 0,
};

fn erroringInvoke(ctx: *anyopaque, _: json.Json) anyerror!json.Json {
    const self: *ErroringTool = @ptrCast(@alignCast(ctx));
    self.calls += 1;
    return error.ToolBoom;
}

const ScriptedModel = struct {
    allocator: Allocator,
    first: models.Response,
    calls: usize = 0,
    requests: std.array_list.Managed([]models.Message),
    on_generate_ctx: ?*anyopaque = null,
    on_generate: ?*const fn (ctx: *anyopaque) void = null,
    streaming: bool = false,
    deltas: usize = 0,

    fn init(allocator: Allocator, first: models.Response) ScriptedModel {
        return .{ .allocator = allocator, .first = first, .requests = std.array_list.Managed([]models.Message).init(allocator) };
    }

    fn model(self: *ScriptedModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate, .streamFn = if (self.streaming) stream else null };
    }

    fn next(self: *ScriptedModel, request: models.Request) !models.Response {
        try self.requests.append(try self.allocator.dupe(models.Message, request.messages));
        self.calls += 1;
        if (self.on_generate) |callback| callback(self.on_generate_ctx.?);
        if (self.calls == 1) return self.first;
        return .{ .message = .{ .role = models.ASSISTANT, .content = "final" } };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *ScriptedModel = @ptrCast(@alignCast(ctx));
        return self.next(request);
    }

    fn stream(ctx: *anyopaque, request: models.Request, on_delta: agent.DeltaHandler) anyerror!models.Response {
        const self: *ScriptedModel = @ptrCast(@alignCast(ctx));
        self.deltas += 1;
        on_delta.emit("d");
        return self.next(request);
    }
};

const ReplaceMiddleware = struct {
    allocator: Allocator,

    fn middleware(self: *ReplaceMiddleware) candidate.ToolMiddleware {
        return .{ .ctx = self, .beforeFn = before };
    }

    fn before(ctx: *anyopaque, state: *candidate.ToolCallState) anyerror!void {
        const self: *ReplaceMiddleware = @ptrCast(@alignCast(ctx));
        if (!std.mem.eql(u8, state.call.id, "original-id")) return;
        state.call.id = "replacement-id";
        state.call.name = "replacement";
        var inner = std.json.ObjectMap.empty;
        try inner.put(self.allocator, "text", .{ .string = "edited" });
        var outer = std.json.ObjectMap.empty;
        try outer.put(self.allocator, "value", .{ .object = inner });
        state.call.arguments = .{ .object = outer };
    }
};

const DecisionContext = struct {
    decision: agent.InterruptDecision,
};

fn decide(ctx: *anyopaque, _: agent.Interrupt) agent.InterruptDecision {
    const self: *DecisionContext = @ptrCast(@alignCast(ctx));
    return self.decision;
}

fn nestedText(value: json.Json, key: []const u8, inner: []const u8) []const u8 {
    const node = json.get(value, key) orelse return "";
    return json.string(node, inner) orelse "";
}

test "EXEC-01 middleware replacement rewrites recorded calls and result ids" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;

    var inner = std.json.ObjectMap.empty;
    try inner.put(allocator, "text", .{ .string = "original" });
    var outer = std.json.ObjectMap.empty;
    try outer.put(allocator, "value", .{ .object = inner });
    var untouched_args = std.json.ObjectMap.empty;
    try untouched_args.put(allocator, "value", .{ .string = "untouched" });

    const calls = try allocator.alloc(models.ToolCall, 2);
    calls[0] = .{ .id = "original-id", .name = "echo", .arguments = .{ .object = outer } };
    calls[1] = .{ .id = "untouched-id", .name = "untouched", .arguments = .{ .object = untouched_args } };
    const proposal = models.Message{ .role = models.ASSISTANT, .content = "tool proposal", .tool_calls = calls };

    var echo = RecordingTool{ .allocator = allocator };
    var replacement = RecordingTool{ .allocator = allocator };
    var untouched = RecordingTool{ .allocator = allocator };
    var registry = agent.Registry.init(allocator);
    try registry.register(echo.tool("echo"));
    try registry.register(replacement.tool("replacement"));
    try registry.register(untouched.tool("untouched"));

    var model = ScriptedModel.init(allocator, .{ .message = proposal });
    var replace = ReplaceMiddleware{ .allocator = allocator };
    const tool_middleware = [_]candidate.ToolMiddleware{replace.middleware()};
    const scope_names: []const []const u8 = &[_][]const u8{ "echo", "replacement", "untouched" };
    const outcome = try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
        .tool_middleware = &tool_middleware,
    }, .{ .id = "exec01" }, "go");

    const result = try expectSuccess(outcome);
    try testing.expectEqualStrings("final", result.output);
    try testing.expectEqual(@as(usize, 2), model.requests.items.len);
    try testing.expectEqual(@as(usize, 1), replacement.calls);
    try testing.expectEqual(@as(usize, 0), echo.calls);
    try testing.expectEqual(@as(usize, 1), untouched.calls);
    try testing.expectEqualStrings("edited", nestedText(replacement.last.?, "value", "text"));

    try testing.expectEqualStrings("original-id", model.first.message.tool_calls[0].id);
    try testing.expectEqualStrings("original", nestedText(model.first.message.tool_calls[0].arguments, "value", "text"));

    const history = model.requests.items[1];
    try testing.expectEqual(@as(usize, 4), history.len);
    const assistant = history[1];
    try testing.expectEqualStrings(models.ASSISTANT, assistant.role);
    try testing.expectEqualStrings("tool proposal", assistant.content.?);
    try testing.expectEqual(@as(usize, 2), assistant.tool_calls.len);
    try testing.expectEqualStrings("replacement-id", assistant.tool_calls[0].id);
    try testing.expectEqualStrings("replacement", assistant.tool_calls[0].name);
    try testing.expectEqualStrings("edited", nestedText(assistant.tool_calls[0].arguments, "value", "text"));
    try testing.expectEqualStrings("untouched-id", assistant.tool_calls[1].id);
    try testing.expectEqualStrings("untouched", assistant.tool_calls[1].name);
    try testing.expectEqualStrings("untouched", json.string(assistant.tool_calls[1].arguments, "value").?);
    try testing.expectEqualStrings(models.TOOL, history[2].role);
    try testing.expectEqualStrings("replacement-id", history[2].tool_id.?);
    try testing.expectEqualStrings(models.TOOL, history[3].role);
    try testing.expectEqualStrings("untouched-id", history[3].tool_id.?);
}

test "EXEC-01 hitl edit rewrites recorded arguments and keeps proposal intact" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;

    var original_args = std.json.ObjectMap.empty;
    try original_args.put(allocator, "value", .{ .string = "original" });
    const calls = try allocator.alloc(models.ToolCall, 1);
    calls[0] = .{ .id = "call-1", .name = "echo", .arguments = .{ .object = original_args } };
    const proposal = models.Message{ .role = models.ASSISTANT, .content = "proposal", .tool_calls = calls };

    var edited_args = std.json.ObjectMap.empty;
    try edited_args.put(allocator, "value", .{ .string = "edited" });
    var decision_context = DecisionContext{ .decision = .{ .action = agent.INTERRUPT_EDIT, .arguments = .{ .object = edited_args } } };

    var echo = RecordingTool{ .allocator = allocator };
    var registry = agent.Registry.init(allocator);
    try registry.register(echo.tool("echo"));

    var model = ScriptedModel.init(allocator, .{ .message = proposal });
    const scope_names: []const []const u8 = &[_][]const u8{"echo"};
    const interrupt_on: []const []const u8 = &[_][]const u8{"echo"};
    const outcome = try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
        .interrupt_on = interrupt_on,
        .on_interrupt_decision = .{ .ctx = &decision_context, .decideFn = decide },
    }, .{ .id = "exec01-hitl" }, "go");

    _ = try expectSuccess(outcome);
    try testing.expectEqual(@as(usize, 1), echo.calls);
    try testing.expectEqualStrings("edited", json.string(echo.last.?, "value").?);
    try testing.expectEqualStrings("original", json.string(model.first.message.tool_calls[0].arguments, "value").?);

    const history = model.requests.items[1];
    try testing.expectEqual(@as(usize, 3), history.len);
    try testing.expectEqualStrings("call-1", history[1].tool_calls[0].id);
    try testing.expectEqualStrings("edited", json.string(history[1].tool_calls[0].arguments, "value").?);
    try testing.expectEqualStrings(models.TOOL, history[2].role);
    try testing.expectEqualStrings("call-1", history[2].tool_id.?);
}

const OrderEntry = struct {
    log: *std.array_list.Managed([]const u8),
    before: []const u8,
    after: []const u8,

    fn middleware(self: *OrderEntry) candidate.ModelMiddleware {
        return .{ .ctx = self, .callFn = call };
    }

    fn call(ctx: *anyopaque, next: candidate.ModelHandler, request: models.Request, on_delta: ?agent.DeltaHandler) anyerror!models.Response {
        const self: *OrderEntry = @ptrCast(@alignCast(ctx));
        self.log.append(self.before) catch {};
        const response = try next.call(request, on_delta);
        self.log.append(self.after) catch {};
        return response;
    }
};

const OrderModel = struct {
    log: *std.array_list.Managed([]const u8),
    calls: usize = 0,

    fn model(self: *OrderModel) agent.Model {
        return .{ .ctx = self, .generateFn = generate, .streamFn = stream };
    }

    fn response() models.Response {
        return .{ .message = .{ .role = models.ASSISTANT, .content = "final" } };
    }

    fn generate(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        _ = request;
        const self: *OrderModel = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        self.log.append("base:generate") catch {};
        return response();
    }

    fn stream(ctx: *anyopaque, request: models.Request, on_delta: agent.DeltaHandler) anyerror!models.Response {
        _ = request;
        _ = on_delta;
        const self: *OrderModel = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        self.log.append("base:stream") catch {};
        return response();
    }
};

fn deltaNoop(ctx: *anyopaque, _: []const u8) void {
    _ = ctx;
}

test "EXEC-02 streaming and non-streaming share model middleware ordering" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};

    var plain_log = std.array_list.Managed([]const u8).init(allocator);
    var plain_first = OrderEntry{ .log = &plain_log, .before = "mw1:before", .after = "mw1:after" };
    var plain_second = OrderEntry{ .log = &plain_log, .before = "mw2:before", .after = "mw2:after" };
    const plain_middleware = [_]candidate.ModelMiddleware{ plain_first.middleware(), plain_second.middleware() };
    var plain_model = OrderModel{ .log = &plain_log };
    _ = try expectSuccess(try candidate.runCandidate(allocator, .{
        .model = plain_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .model_middleware = &plain_middleware,
    }, .{ .id = "exec02-plain" }, "go"));

    var stream_log = std.array_list.Managed([]const u8).init(allocator);
    var stream_first = OrderEntry{ .log = &stream_log, .before = "mw1:before", .after = "mw1:after" };
    var stream_second = OrderEntry{ .log = &stream_log, .before = "mw2:before", .after = "mw2:after" };
    const stream_middleware = [_]candidate.ModelMiddleware{ stream_first.middleware(), stream_second.middleware() };
    var stream_model = OrderModel{ .log = &stream_log };
    var delta_ctx: u8 = 0;
    _ = try expectSuccess(try candidate.runCandidate(allocator, .{
        .model = stream_model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .model_middleware = &stream_middleware,
        .on_delta = .{ .ctx = &delta_ctx, .emitFn = deltaNoop },
    }, .{ .id = "exec02-stream" }, "go"));

    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "mw1:before", "mw2:before", "base:generate", "mw2:after", "mw1:after" },
        plain_log.items,
    );
    try testing.expectEqualSlices(
        []const u8,
        &[_][]const u8{ "mw1:before", "mw2:before", "base:stream", "mw2:after", "mw1:after" },
        stream_log.items,
    );
}

const ObservationLog = struct {
    names: std.array_list.Managed([]const u8),
    values: std.array_list.Managed(?json.Json),

    fn init(allocator: Allocator) ObservationLog {
        return .{
            .names = std.array_list.Managed([]const u8).init(allocator),
            .values = std.array_list.Managed(?json.Json).init(allocator),
        };
    }

    fn handler(self: *ObservationLog) candidate.ToolResultHandler {
        return .{ .ctx = self, .observeFn = observe };
    }

    fn observe(ctx: *anyopaque, observation: candidate.ToolObservation) void {
        const self: *ObservationLog = @ptrCast(@alignCast(ctx));
        self.names.append(observation.call.name) catch {};
        self.values.append(observation.value) catch {};
    }
};

test "EXEC-03 every started batch outcome is observed after an earlier failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;

    const calls = try allocator.alloc(models.ToolCall, 2);
    calls[0] = .{ .id = "one", .name = "fail", .arguments = .{ .object = .empty } };
    calls[1] = .{ .id = "two", .name = "ok", .arguments = .{ .object = .empty } };
    const proposal = models.Message{ .role = models.ASSISTANT, .tool_calls = calls };

    var failing = ErroringTool{};
    var ok = RecordingTool{ .allocator = allocator, .result = "ok-result" };
    var registry = agent.Registry.init(allocator);
    try registry.register(.{ .ctx = &failing, .name = "fail", .description = "", .invokeFn = erroringInvoke });
    try registry.register(ok.tool("ok"));

    var model = ScriptedModel.init(allocator, .{ .message = proposal });
    var observations = ObservationLog.init(allocator);
    const scope_names: []const []const u8 = &[_][]const u8{ "fail", "ok" };
    const outcome = try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .tools = &registry,
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
        .on_tool_result = observations.handler(),
    }, .{ .id = "exec03" }, "go");

    const failure = try expectFailure(outcome);
    try testing.expectEqualStrings("TOOL_INVOCATION_FAILED", failure.code);
    try testing.expect(failure.cause.? == error.ToolBoom);
    try testing.expectEqual(@as(usize, 1), failing.calls);
    try testing.expectEqual(@as(usize, 1), ok.calls);
    try testing.expectEqual(@as(usize, 1), model.calls);
    try testing.expectEqual(@as(usize, 2), observations.names.items.len);
    try testing.expectEqualStrings("fail", observations.names.items[0]);
    try testing.expectEqualStrings("ok", observations.names.items[1]);
    try testing.expect(observations.values.items[0] == null);
    try testing.expect(observations.values.items[1] != null);
    try testing.expectEqualStrings("ok-result", observations.values.items[1].?.string);
}

fn cancelOnGenerate(ctx: *anyopaque) void {
    const token: *candidate.CancelToken = @ptrCast(@alignCast(ctx));
    token.cancel();
}

test "EXEC-04 cancellation versus terminal commit yields a single terminal event" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};

    var token = candidate.CancelToken{};
    var pre_events = EventLog.init(allocator);
    var pre_model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "final" } });
    pre_model.on_generate = cancelOnGenerate;
    pre_model.on_generate_ctx = &token;
    const pre_failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = pre_model.model(),
        .events = pre_events.sink(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .cancel = &token,
    }, .{ .id = "exec04-pre" }, "go"));
    try testing.expectEqualStrings("AGENT_CANCELLED", pre_failure.code);
    try testing.expect(pre_failure.state == candidate.ExecutionState.cancelled);
    try testing.expect(pre_failure.effect == candidate.EffectCertainty.unknown);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{ "run.started", "run.failed" }, pre_events.types.items);

    var committed_token = candidate.CancelToken{};
    var committed_events = EventLog.init(allocator);
    var completion = CompletionLog.init(allocator);
    completion.token = &committed_token;
    var committed_model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "final" } });
    _ = try expectSuccess(try candidate.runCandidate(allocator, .{
        .model = committed_model.model(),
        .events = committed_events.sink(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .completion_sink = completion.sink(),
        .cancel = &committed_token,
    }, .{ .id = "exec04-committed" }, "go"));
    try testing.expectEqualSlices([]const u8, &[_][]const u8{"run.started"}, committed_events.types.items);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{"run.completed"}, completion.types.items);
    for (committed_events.types.items) |event_type| {
        try testing.expect(!std.mem.eql(u8, event_type, "run.failed"));
    }
}

test "P0-2 cancellation emits typed values projection before run.failed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};

    var token = candidate.CancelToken{};
    var model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "final" } });
    model.on_generate = cancelOnGenerate;
    model.on_generate_ctx = &token;
    var log = ProjectionLog.init(allocator);
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .events = log.sink(),
        .on_stream = log.handler(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .cancel = &token,
    }, .{ .id = "p02-projection" }, "go"));

    try testing.expectEqualStrings("AGENT_CANCELLED", failure.code);
    try testing.expectEqualStrings("lifecycle", failure.category);
    try testing.expectEqualStrings("run.execute", failure.operation);
    try testing.expect(failure.state == candidate.ExecutionState.cancelled);
    try testing.expectEqual(@as(usize, 1), log.cancelled_attempts);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{ "run.started", "run.failed" }, log.events.items);

    var projection_count: usize = 0;
    for (log.parts.items) |part| {
        if (!isCancellationProjection(part)) continue;
        projection_count += 1;
        try testing.expectEqual(@as(i64, 0), part.step);
        try testing.expectEqualStrings("p02-projection", part.session_id);
        try testing.expect(part.run_id.len > 0);
        try testing.expect(part.data == .object);
        try testing.expectEqual(@as(usize, 2), part.data.object.count());
        try testing.expectEqualStrings("cancelled", json.string(part.data, "status").?);
        try testing.expectEqualStrings("AGENT_CANCELLED", json.string(part.data, "reason").?);
    }
    try testing.expectEqual(@as(usize, 1), projection_count);
    var cancelled_index: ?usize = null;
    var failed_index: ?usize = null;
    for (log.trace.items, 0..) |entry, index| {
        if (std.mem.eql(u8, entry, "stream:cancelled")) cancelled_index = index;
        if (std.mem.eql(u8, entry, "event:run.failed")) failed_index = index;
    }
    try testing.expect(cancelled_index != null);
    try testing.expect(failed_index != null);
    try testing.expect(cancelled_index.? < failed_index.?);

    var failing_token = candidate.CancelToken{};
    var failing_model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "final" } });
    failing_model.on_generate = cancelOnGenerate;
    failing_model.on_generate_ctx = &failing_token;
    var failing_log = ProjectionLog.init(allocator);
    failing_log.fail_on_cancelled = true;
    const preserved = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = failing_model.model(),
        .events = failing_log.sink(),
        .on_stream = failing_log.handler(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .cancel = &failing_token,
    }, .{ .id = "p02-stream-failure" }, "go"));
    try testing.expectEqualStrings("AGENT_CANCELLED", preserved.code);
    try testing.expectEqualStrings("lifecycle", preserved.category);
    try testing.expectEqualStrings("run.execute", preserved.operation);
    try testing.expect(preserved.state == candidate.ExecutionState.cancelled);
    try testing.expectEqual(@as(usize, 1), failing_log.cancelled_attempts);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{ "run.started", "run.failed" }, failing_log.events.items);
}

const CleanupLog = struct {
    calls: usize = 0,

    fn handler(self: *CleanupLog) candidate.CleanupHandler {
        return .{ .ctx = self, .runFn = run };
    }

    fn run(ctx: *anyopaque, _: candidate.Failure) anyerror!void {
        const self: *CleanupLog = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        return error.CleanupBoom;
    }
};

test "EXEC-05 first primary error survives secondary cleanup failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;

    const calls = try allocator.alloc(models.ToolCall, 1);
    calls[0] = .{ .id = "one", .name = "fail", .arguments = .{ .object = .empty } };
    const proposal = models.Message{ .role = models.ASSISTANT, .tool_calls = calls };

    var failing = ErroringTool{};
    var registry = agent.Registry.init(allocator);
    try registry.register(.{ .ctx = &failing, .name = "fail", .description = "", .invokeFn = erroringInvoke });

    var model = ScriptedModel.init(allocator, .{ .message = proposal });
    var cleanup = CleanupLog{};
    var events = EventLog.init(allocator);
    const scope_names: []const []const u8 = &[_][]const u8{"fail"};
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .tools = &registry,
        .events = events.sink(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = scope_names },
        .on_cleanup = cleanup.handler(),
    }, .{ .id = "exec05" }, "go"));

    try testing.expectEqualStrings("TOOL_INVOCATION_FAILED", failure.code);
    try testing.expect(failure.cause.? == error.ToolBoom);
    try testing.expect(failure.secondary.? == error.CleanupBoom);
    try testing.expectEqual(@as(usize, 1), cleanup.calls);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{ "run.started", "tool.call", "run.failed" }, events.types.items);
}

test "EXEC-06 completion delivery failure keeps committed outcome without run.failed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};

    var model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "final" } });
    var events = EventLog.init(allocator);
    var completion = CompletionLog.init(allocator);
    completion.return_error = true;
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .events = events.sink(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .completion_sink = completion.sink(),
    }, .{ .id = "exec06" }, "go"));

    try testing.expectEqualStrings("SINK_DELIVERY_FAILED", failure.code);
    try testing.expectEqualStrings("transport", failure.category);
    try testing.expectEqualStrings("sink.emit", failure.operation);
    try testing.expect(failure.state == candidate.ExecutionState.completed);
    try testing.expect(failure.effect == candidate.EffectCertainty.committed);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{"run.started"}, events.types.items);
    try testing.expectEqualSlices([]const u8, &[_][]const u8{"run.completed"}, completion.types.items);
    for (events.types.items) |event_type| {
        try testing.expect(!std.mem.eql(u8, event_type, "run.failed"));
    }
}

test "ERR-03 effect certainty is independent of code and never authorizes retry" {
    const cancelled = candidate.classify(.cancel, null);
    try testing.expect(cancelled.effect == candidate.EffectCertainty.unknown);
    try testing.expect(!cancelled.retryAuthorized(true));

    const deadline = candidate.classify(.deadline, null);
    try testing.expect(deadline.effect == candidate.EffectCertainty.unknown);
    try testing.expect(!candidate.retryAuthorized(deadline.effect, true));

    const generic = candidate.classify(.tool_failure, null);
    try testing.expect(generic.effect == candidate.EffectCertainty.unknown);

    var no_effect = candidate.classify(.tool_failure, null);
    no_effect.effect = .no_effect;
    try testing.expectEqualStrings("no-effect", no_effect.effect.label());
    try testing.expect(no_effect.retryAuthorized(true));
    try testing.expect(!no_effect.retryAuthorized(false));

    var committed = candidate.classify(.sink_failure, null);
    committed.effect = .committed;
    try testing.expectEqualStrings("committed", committed.effect.label());
    try testing.expect(!committed.retryAuthorized(true));

    try testing.expectEqualStrings("unknown", candidate.EffectCertainty.unknown.label());
}

test "OBS-01 metric labels are bounded to code, category and operation" {
    const failure = candidate.classify(.tool_failure, null);
    const labels = candidate.metricLabels(failure);
    try testing.expectEqualStrings(failure.code, labels.code);
    try testing.expectEqualStrings(failure.category, labels.category);
    try testing.expectEqualStrings(failure.operation, labels.operation);

    const same = candidate.metricLabels(candidate.classify(.tool_failure, null));
    try testing.expectEqualStrings(labels.code, same.code);
    try testing.expectEqualStrings(labels.category, same.category);
    try testing.expectEqualStrings(labels.operation, same.operation);

    try testing.expect(candidate.metricLabelAllowed("code"));
    try testing.expect(candidate.metricLabelAllowed("category"));
    try testing.expect(candidate.metricLabelAllowed("operation"));
    for ([_][]const u8{ "run_id", "session_id", "message", "tool_name", "url", "arguments", "cause" }) |key| {
        try testing.expect(!candidate.metricLabelAllowed(key));
    }
}

const DeadlineProbe = struct {
    remaining: ?i64 = null,
    owned: bool = false,
};

fn probeDeadline(ctx: *anyopaque) void {
    const self: *DeadlineProbe = @ptrCast(@alignCast(ctx));
    self.remaining = execution.remainingTimeMs();
    self.owned = execution.deadlineOwned();
}

const Sleeper = struct {
    ms: u64,
};

fn sleepModelCall(ctx: *anyopaque) void {
    const self: *Sleeper = @ptrCast(@alignCast(ctx));
    const io = std.Io.Threaded.global_single_threaded.io();
    std.Io.sleep(io, std.Io.Duration.fromMilliseconds(@intCast(self.ms)), .awake) catch {};
}

fn failingGenerate(_: *anyopaque, _: models.Request) anyerror!models.Response {
    return error.NativeBoom;
}

const FailingLedger = struct {
    calls: usize = 0,

    fn ledger(self: *FailingLedger) execution.OutcomeLedger {
        return .{ .ctx = self, .recordFn = recordFn };
    }

    fn recordFn(ctx: *anyopaque, _: execution.OutcomeRecord) anyerror!void {
        const self: *FailingLedger = @ptrCast(@alignCast(ctx));
        self.calls += 1;
        return error.LedgerUnavailable;
    }
};

test "deadline propagates and records success outcome" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var probe = DeadlineProbe{};
    var model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "done" } });
    model.on_generate = probeDeadline;
    model.on_generate_ctx = &probe;
    var ledger = execution.MemoryOutcomeLedger.init(allocator);
    const result = try expectSuccess(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .deadline_ms = 1000,
        .outcome_ledger = ledger.ledger(),
    }, .{ .id = "deadline-success" }, "go"));
    try testing.expectEqualStrings("done", result.output);
    try testing.expect(probe.remaining != null and probe.remaining.? > 0);
    try testing.expect(probe.owned);
    try testing.expect(!execution.deadlineExpired());
    try testing.expect(!execution.deadlineOwned());
    const records = ledger.allRecords();
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("succeeded", records[0].state);
    try testing.expectEqualStrings("OK", records[0].reason);
    try testing.expect(records[0].effect_certainty == .unknown);
    try testing.expect(!records[0].retry_authorized);
}

test "expired deadline maps to deadline failure and ledger record" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var sleeper = Sleeper{ .ms = 60 };
    var model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "late" } });
    model.on_generate = sleepModelCall;
    model.on_generate_ctx = &sleeper;
    var ledger = execution.MemoryOutcomeLedger.init(allocator);
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .deadline_ms = 15,
        .outcome_ledger = ledger.ledger(),
    }, .{ .id = "deadline-expired" }, "go"));
    try testing.expectEqualStrings("AGENT_DEADLINE_EXCEEDED", failure.code);
    try testing.expectEqualStrings("lifecycle", failure.category);
    try testing.expectEqualStrings("run.execute", failure.operation);
    try testing.expect(!execution.deadlineExpired());
    try testing.expect(!execution.deadlineOwned());
    const records = ledger.allRecords();
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("failed", records[0].state);
    try testing.expectEqualStrings("AGENT_DEADLINE_EXCEEDED", records[0].reason);

    const rejected = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .deadline_ms = 0,
    }, .{ .id = "deadline-nonpositive" }, "go"));
    try testing.expectEqualStrings("AGENT_DEADLINE_EXCEEDED", rejected.code);
}

test "cancellation records cancelled outcome" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    const empty: []const []const u8 = &.{};
    var token = candidate.CancelToken{};
    var model = ScriptedModel.init(allocator, .{ .message = .{ .role = models.ASSISTANT, .content = "final" } });
    model.on_generate = cancelOnGenerate;
    model.on_generate_ctx = &token;
    var ledger = execution.MemoryOutcomeLedger.init(allocator);
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = model.model(),
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .cancel = &token,
        .outcome_ledger = ledger.ledger(),
    }, .{ .id = "deadline-cancel" }, "go"));
    try testing.expectEqualStrings("AGENT_CANCELLED", failure.code);
    try testing.expect(failure.state == .cancelled);
    const records = ledger.allRecords();
    try testing.expectEqual(@as(usize, 1), records.len);
    try testing.expectEqualStrings("cancelled", records[0].state);
    try testing.expectEqualStrings("AGENT_CANCELLED", records[0].reason);
}

test "ledger failure preserves primary error as secondary" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var dummy: u8 = 0;
    const empty: []const []const u8 = &.{};
    var failing = FailingLedger{};
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = .{ .ctx = @ptrCast(&dummy), .generateFn = failingGenerate },
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .outcome_ledger = failing.ledger(),
    }, .{ .id = "ledger-failure" }, "go"));
    try testing.expectEqualStrings("AGENT_MODEL_FAILED", failure.code);
    try testing.expect(failure.cause.? == error.NativeBoom);
    try testing.expectEqual(@as(usize, 1), failing.calls);
    try testing.expectEqual(@as(usize, 1), failure.secondaryErrors().len);
    try testing.expectEqual(failure.secondaryErrors()[0], error.LedgerUnavailable);
}

test "after-run cleanup failure is preserved as secondary" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var policy_context: u8 = 0;
    var dummy: u8 = 0;
    const empty: []const []const u8 = &.{};
    var cleanup = CleanupLog{};
    const failure = try expectFailure(try candidate.runCandidate(allocator, .{
        .model = .{ .ctx = @ptrCast(&dummy), .generateFn = failingGenerate },
        .policy = allowPolicy,
        .policy_ctx = @ptrCast(&policy_context),
        .tool_scope = .{ .explicit = empty },
        .on_cleanup = cleanup.handler(),
    }, .{ .id = "after-run-secondary" }, "go"));
    try testing.expectEqualStrings("AGENT_MODEL_FAILED", failure.code);
    try testing.expect(failure.cause.? == error.NativeBoom);
    try testing.expectEqual(@as(usize, 1), cleanup.calls);
    try testing.expect(failure.secondary.? == error.CleanupBoom);
    try testing.expectEqual(@as(usize, 1), failure.secondaryErrors().len);
    try testing.expectEqual(failure.secondaryErrors()[0], error.CleanupBoom);
}

test "outcome ledger validates records and effect certainty" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var ledger = execution.MemoryOutcomeLedger.init(allocator);
    const valid = execution.OutcomeRecord{
        .run_id = "run-1",
        .session_id = "s1",
        .state = "succeeded",
        .reason = "OK",
        .effect_certainty = .unknown,
        .retry_authorized = false,
    };
    try ledger.recordOutcome(valid);
    try testing.expect(ledger.loadOutcome("run-1") != null);
    const committed = execution.OutcomeRecord{
        .run_id = "run-1",
        .session_id = "s1",
        .state = "failed",
        .reason = "AGENT_DEADLINE_EXCEEDED",
        .effect_certainty = .committed,
        .retry_authorized = true,
    };
    try ledger.recordOutcome(committed);
    try testing.expectEqual(@as(usize, 1), ledger.allRecords().len);
    try testing.expect(ledger.allRecords()[0].effect_certainty == .committed);
    try testing.expect(ledger.allRecords()[0].retry_authorized);
    const no_effect = execution.OutcomeRecord{
        .run_id = "run-2",
        .session_id = "s1",
        .state = "cancelled",
        .reason = "AGENT_CANCELLED",
        .effect_certainty = .no_effect,
        .retry_authorized = true,
    };
    try ledger.recordOutcome(no_effect);
    try testing.expectEqual(@as(usize, 2), ledger.allRecords().len);

    var invalid = valid;
    invalid.run_id = "";
    try testing.expectError(error.InvalidOutcome, ledger.recordOutcome(invalid));
    invalid = valid;
    invalid.state = "completed";
    try testing.expectError(error.InvalidOutcome, ledger.recordOutcome(invalid));
    invalid = valid;
    invalid.reason = "";
    try testing.expectError(error.InvalidOutcome, ledger.recordOutcome(invalid));
    invalid = valid;
    invalid.retry_authorized = true;
    try testing.expectError(error.InvalidOutcome, ledger.recordOutcome(invalid));
}
