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
