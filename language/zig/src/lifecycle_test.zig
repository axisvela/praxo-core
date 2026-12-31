const std = @import("std");
const lifecycle = @import("lifecycle.zig");
const agent = @import("agent.zig");
const models = @import("models.zig");
const adapter = @import("otel_lifecycle.zig");
const otel = @import("otel.zig");

const Capture = struct {
    events: [128]lifecycle.Event = undefined,
    count: usize = 0,
    fail: bool = false,

    fn observe(ctx: *anyopaque, event: lifecycle.Event) !void {
        const self: *Capture = @ptrCast(@alignCast(ctx));
        self.events[self.count] = event;
        self.count += 1;
        if (self.fail) return error.ObserverFailed;
    }
    fn observer(self: *Capture) lifecycle.Observer {
        return .{ .ctx = self, .observeFn = observe };
    }
    fn kindCount(self: *Capture, kind: lifecycle.Kind, phase: lifecycle.Phase) usize {
        var count: usize = 0;
        for (self.events[0..self.count]) |event| {
            if (event.kind == kind and event.phase == phase) count += 1;
        }
        return count;
    }
    fn balanced(self: *Capture) !void {
        for (self.events[0..self.count]) |event| {
            if (event.phase != .start) continue;
            var matches: usize = 0;
            for (self.events[0..self.count]) |end| {
                if (end.id == event.id and end.phase == .end) matches += 1;
            }
            try std.testing.expectEqual(@as(usize, 1), matches);
        }
    }
};

fn denied(_: *anyopaque, _: models.Action) models.Decision {
    return .{ .allowed = false };
}

test "native lifecycle completed parentage and observer isolation" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var capture = Capture{ .fail = true };
    var model = agent.StaticModel{ .content = "secret output" };
    var runner = agent.Agent.init(.{ .model = model.model(), .lifecycle_observer = capture.observer() });
    const result = try runner.run(arena.allocator(), .{ .id = "session-private" }, "secret prompt");
    try std.testing.expectEqualStrings("secret output", result.output);
    try capture.balanced();
    try std.testing.expectEqual(@as(usize, 1), capture.kindCount(.model_attempt, .start));
    try std.testing.expectEqual(capture.events[0].id, capture.events[1].parent_id);
    try std.testing.expectEqual(capture.events[1].id, capture.events[2].parent_id);
    try std.testing.expectEqual(lifecycle.Outcome.completed, capture.events[capture.count - 1].outcome);
}

test "policy rejection has action but no provider attempt" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var capture = Capture{};
    var model = agent.StaticModel{ .content = "never" };
    var runner = agent.Agent.init(.{ .model = model.model(), .policy = denied, .policy_ctx = &capture, .lifecycle_observer = capture.observer() });
    try std.testing.expectError(error.PolicyError, runner.run(arena.allocator(), .{ .id = "s" }, "p"));
    try capture.balanced();
    try std.testing.expectEqual(@as(usize, 0), capture.kindCount(.model_attempt, .start));
    try std.testing.expectEqual(lifecycle.Outcome.policy_denied, capture.events[capture.count - 1].outcome);
}

const FailedModel = struct {
    failure: anyerror,
    fn generate(ctx: *anyopaque, _: models.Request) !models.Response {
        const self: *FailedModel = @ptrCast(@alignCast(ctx));
        return self.failure;
    }
};

test "provider failure cancellation and timeout close scopes" {
    for ([_]anyerror{ error.ProviderFailed, error.Cancelled, error.Timeout }) |failure| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var capture = Capture{};
        var model = FailedModel{ .failure = failure };
        var runner = agent.Agent.init(.{ .model = .{ .ctx = &model, .generateFn = FailedModel.generate }, .lifecycle_observer = capture.observer() });
        try std.testing.expectError(failure, runner.run(arena.allocator(), .{ .id = "s" }, "p"));
        try capture.balanced();
        try std.testing.expectEqual(lifecycle.outcomeFor(failure), capture.events[capture.count - 1].outcome);
    }
}

const Transport = struct {
    requests: usize = 0,
    fail: bool = false,
    saw_metrics: bool = false,
    fn send(ctx: *anyopaque, a: std.mem.Allocator, request: otel.HttpRequest) !otel.TransportResult {
        const self: *Transport = @ptrCast(@alignCast(ctx));
        self.requests += 1;
        const parsed = try std.json.parseFromSlice(std.json.Value, a, request.body, .{});
        if (parsed.value.object.contains("resourceMetrics")) self.saw_metrics = true;
        try std.testing.expect(std.mem.indexOf(u8, request.body, "private") == null);
        try std.testing.expect(std.mem.indexOf(u8, request.body, "secret") == null);
        if (self.fail) return error.TransportFailed;
        return .{ .status = 200, .body = "" };
    }
};

test "OTLP bounded queue explicit flush privacy failures and ownership" {
    var transport = Transport{};
    var sink = try adapter.LifecycleAdapter.init(std.testing.allocator, .{
        .endpoint = "http://localhost/v1/traces", .capacity = 1,
        .transport = .{ .ctx = &transport, .sendFn = Transport.send },
    });
    defer sink.deinit();
    var scope = lifecycle.Scope.init(sink.observer(), .run, "private-run", "private-session");
    scope.start();
    scope.finish(.completed);
    var second = lifecycle.Scope.init(sink.observer(), .run, "private-run", "private-session");
    second.start();
    second.finish(.timeout);
    try std.testing.expectEqual(@as(usize, 0), transport.requests);
    try std.testing.expectEqual(@as(u64, 1), sink.dropped);
    try sink.flush();
    try std.testing.expectEqual(@as(usize, 2), transport.requests);
    try std.testing.expect(transport.saw_metrics);
    transport.fail = true;
    var third = lifecycle.Scope.init(sink.observer(), .run, "private-run", "private-session");
    third.start();
    third.finish(.failed);
    try std.testing.expectError(error.OtelHttp, sink.flush());
    try std.testing.expectEqual(@as(usize, 0), sink.count);
    try std.testing.expectEqual(@as(u64, 2), sink.failures);
}

test "strict W3C context links and invalid init release allocations" {
    const valid = "00-11111111111111111111111111111111-2222222222222222-01";
    var sink = try adapter.LifecycleAdapter.init(std.testing.allocator, .{
        .endpoint = "http://localhost/v1/traces", .traceparent = valid, .tracestate = "vendor=opaque", .links = &.{valid},
    });
    defer sink.deinit();
    var scope = lifecycle.Scope.init(sink.observer(), .run, "r", "s");
    scope.start();
    scope.finish(.completed);
    const body = sink.queue[0].traces;
    try std.testing.expect(std.mem.indexOf(u8, body, "\"parentSpanId\":\"2222222222222222\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, body, "\"links\":[{") != null);
    try std.testing.expectError(error.CorrelationInvalid, adapter.LifecycleAdapter.init(std.testing.allocator, .{ .endpoint = "x", .traceparent = "00-00000000000000000000000000000000-2222222222222222-01" }));
    try std.testing.expectError(error.CorrelationInvalid, adapter.LifecycleAdapter.init(std.testing.allocator, .{ .endpoint = "x", .traceparent = valid, .tracestate = "a=x,a=y" }));
}
