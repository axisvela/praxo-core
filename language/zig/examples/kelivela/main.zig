const std = @import("std");
const kelivela = @import("../../src/kelivela.zig");
const adapter = @import("../../src/kelivela_adapter.zig");
const json = @import("../../src/json.zig");

const State = struct {
    allocator: std.mem.Allocator,
    stored: ?[]u8 = null,
};

fn send(ctx: *anyopaque, method: []const u8, url: []const u8,
    _: []const std.http.Header, body: ?[]const u8) !kelivela.Response {
    const state: *State = @ptrCast(@alignCast(ctx));
    if (std.mem.indexOf(u8, url, "/files") != null) {
        if (std.mem.eql(u8, method, "PUT")) {
            var parsed = try std.json.parseFromSlice(std.json.Value,
                state.allocator, body orelse "", .{});
            defer parsed.deinit();
            const encoded = parsed.value.object.get("contentBase64").?.string;
            state.stored = try state.allocator.dupe(u8, encoded);
            return .{ .status = 200, .body = try state.allocator.dupe(u8,
                "{\"path\":\"notes.txt\",\"name\":\"notes.txt\"}") };
        }
        const encoded = state.stored orelse "";
        return .{ .status = 200, .body = try std.fmt.allocPrint(state.allocator,
            "{{\"path\":\"notes.txt\",\"contentBase64\":\"{s}\"}}", .{encoded}) };
    }
    if (std.mem.indexOf(u8, url, "/operations/") != null) {
        return .{ .status = 200, .body = try state.allocator.dupe(u8,
            "{\"id\":\"op-demo\",\"state\":\"succeeded\",\"exitCode\":0,\"stdout\":\"ok\\n\",\"stderr\":\"\"}") };
    }
    if (std.mem.indexOf(u8, url, "/operations") != null) {
        return .{ .status = 202, .body = try state.allocator.dupe(u8,
            "{\"id\":\"op-demo\",\"state\":\"queued\"}") };
    }
    return .{ .status = 404, .body = try state.allocator.dupe(u8,
        "{\"error\":{\"code\":\"NOT_FOUND\"}}") };
}

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var state = State{ .allocator = allocator };
    const client = try kelivela.Client.initWithTransport(allocator,
        "http://127.0.0.1:18080", "demo-token",
        .{ .ctx = &state, .sendFn = send });
    var session = adapter.Session{
        .allocator = allocator,
        .client = client,
        .sandbox_id = "sbx-demo",
        .cleanup = "destroy",
    };
    const tools = session.tools();

    var write_args = try std.json.parseFromSlice(json.Json, allocator,
        "{\"path\":\"notes.txt\",\"content\":\"hello from KELIVELA\"}", .{});
    defer write_args.deinit();
    _ = try tools[1].invoke(write_args.value);

    var read_args = try std.json.parseFromSlice(json.Json, allocator,
        "{\"path\":\"notes.txt\"}", .{});
    defer read_args.deinit();
    const result = try tools[0].invoke(read_args.value);
    const content = json.string(result, "content") orelse return error.InvalidResponse;
    if (!std.mem.eql(u8, content, "hello from KELIVELA")) return error.InvalidResponse;

    std.debug.print("kelivela example: ok\n", .{});
}
