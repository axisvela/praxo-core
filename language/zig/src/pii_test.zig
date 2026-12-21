const std = @import("std");
const json = @import("json.zig");
const middleware = @import("middleware.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");

const CaptureSink = struct {
    captured: *?models.Event,

    fn emit(ptr: *anyopaque, event: models.Event) void {
        const self: *CaptureSink = @ptrCast(@alignCast(ptr));
        self.captured.* = event;
    }
};

test "pii" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const got = try middleware.PiiRedactor.redact(arena.allocator(), "email a@b.com");
    try std.testing.expectEqualStrings("email [REDACTED:email]", got);
}

test "pii redacted sink copies event data" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var captured: ?models.Event = null;
    var capture = CaptureSink{ .captured = &captured };
    var wrapped = runtime.PiiRedactedSink.init(allocator, .{
        .ptr = &capture,
        .emitFn = CaptureSink.emit,
    });
    const data = try json.parse(allocator, "{\"email\":\"a@b.com\",\"nested\":{\"note\":\"ssn 123-45-6789\"}}");
    const original = models.Event{
        .type = "tool",
        .session_id = "s1",
        .run_id = "r1",
        .data = data,
    };
    wrapped.sink().emit(original);
    try std.testing.expectEqualStrings("a@b.com", json.string(data, "email").?);
    const delivered = captured.?;
    const delivered_data = delivered.data.?;
    try std.testing.expectEqualStrings("[REDACTED:email]", json.string(delivered_data, "email").?);
    const nested = json.get(delivered_data, "nested").?;
    try std.testing.expectEqualStrings("ssn [REDACTED:ssn]", json.string(nested, "note").?);
    try std.testing.expectEqualStrings("tool", delivered.type);
    try std.testing.expectEqualStrings("s1", delivered.session_id);
    try std.testing.expectEqualStrings("r1", delivered.run_id.?);
}

test "pii redacted sink fails closed when redaction bounds are exceeded" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const cases = [_]json.Json{
        blk: {
            var root = std.json.ObjectMap.empty;
            try root.put(allocator, "value", .{ .string = "a@b.com" });
            var nested = json.Json{ .object = root };
            for (0..33) |_| {
                var wrapper = std.json.ObjectMap.empty;
                try wrapper.put(allocator, "nested", nested);
                nested = .{ .object = wrapper };
            }
            break :blk nested;
        },
        blk: {
            var items = std.json.Array.init(allocator);
            for (0..4096) |_| try items.append(.{ .string = "x" });
            var root = std.json.ObjectMap.empty;
            try root.put(allocator, "items", .{ .array = items });
            break :blk .{ .object = root };
        },
        blk: {
            const large = try allocator.alloc(u8, (1 << 20) + 1);
            @memset(large, 'x');
            var root = std.json.ObjectMap.empty;
            try root.put(allocator, "value", .{ .string = large });
            break :blk .{ .object = root };
        },
    };
    for (cases) |data| {
        var captured: ?models.Event = null;
        var capture = CaptureSink{ .captured = &captured };
        var wrapped = runtime.PiiRedactedSink.init(allocator, .{
            .ptr = &capture,
            .emitFn = CaptureSink.emit,
        });
        const original = models.Event{
            .type = "tool",
            .session_id = "s1",
            .data = data,
        };
        try std.testing.expectError(error.PolicyError, wrapped.emit(original));
        try std.testing.expect(wrapped.last_error != null);
        try std.testing.expectEqualStrings("POLICY_ERROR", wrapped.last_error.?);
        try std.testing.expect(captured == null);
    }
}
