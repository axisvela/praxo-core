const std = @import("std");
const agent = @import("agent.zig");
const models = @import("models.zig");
const json = @import("json.zig");
const kelivela = @import("kelivela.zig");

pub const Session = struct {
    allocator: std.mem.Allocator,
    client: kelivela.Client,
    sandbox_id: []const u8,
    cleanup: []const u8,

    pub fn tools(self: *Session) [5]agent.Tool {
        return .{
            .{ .ctx = self, .name = "fs.read", .description = "Read a UTF-8 file from the remote sandbox.", .invokeFn = readInvoke },
            .{ .ctx = self, .name = "fs.write", .description = "Write a UTF-8 file in the remote sandbox.", .invokeFn = writeInvoke },
            .{ .ctx = self, .name = "fs.list", .description = "List files in a remote sandbox directory.", .invokeFn = listInvoke },
            .{ .ctx = self, .name = "fs.delete", .description = "Delete a file or directory in the remote sandbox.", .invokeFn = deleteInvoke },
            .{ .ctx = self, .name = "fs.execute", .description = "Execute a command in the remote sandbox.", .invokeFn = executeInvoke },
        };
    }
};

fn readInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const session: *Session = @ptrCast(@alignCast(ctx));
    const path = json.string(arguments, "path") orelse return error.InvalidArgument;
    const value = try session.client.readFile(session.sandbox_id, path);
    const encoded = kelivela.getString(value, "contentBase64", null) orelse return error.InvalidResponse;
    const size = try std.base64.standard.Decoder.calcSizeForSlice(encoded);
    const data = try session.allocator.alloc(u8, size);
    try std.base64.standard.Decoder.decode(data, encoded);
    var object = std.json.ObjectMap.empty;
    try object.put(session.allocator, "path", .{ .string = path });
    try object.put(session.allocator, "content", .{ .string = data });
    try object.put(session.allocator, "bytes", .{ .integer = @intCast(data.len) });
    return .{ .object = object };
}

fn writeInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const session: *Session = @ptrCast(@alignCast(ctx));
    const path = json.string(arguments, "path") orelse return error.InvalidArgument;
    const content = json.string(arguments, "content") orelse return error.InvalidArgument;
    const value = try session.client.writeFile(session.sandbox_id, path, content);
    return value;
}

fn listInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const session: *Session = @ptrCast(@alignCast(ctx));
    const path = json.string(arguments, "path") orelse "";
    return session.client.listEntries(session.sandbox_id, path);
}

fn deleteInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const session: *Session = @ptrCast(@alignCast(ctx));
    const path = json.string(arguments, "path") orelse return error.InvalidArgument;
    const recursive = if (json.get(arguments, "recursive")) |value| switch (value) { .bool => |flag| flag, else => false } else false;
    try session.client.deleteFile(session.sandbox_id, path, recursive);
    var object = std.json.ObjectMap.empty;
    try object.put(session.allocator, "path", .{ .string = path });
    try object.put(session.allocator, "status", .{ .string = "deleted" });
    return .{ .object = object };
}

fn executeInvoke(ctx: *anyopaque, arguments: json.Json) anyerror!json.Json {
    const session: *Session = @ptrCast(@alignCast(ctx));
    var body = std.json.ObjectMap.empty;
    try body.put(session.allocator, "kind", .{ .string = "command" });
    const command = json.get(arguments, "argv") orelse json.get(arguments, "command") orelse return error.InvalidArgument;
    try body.put(session.allocator, "argv", command);
    const operation = try session.client.submitOperation(session.sandbox_id,
        try std.fmt.allocPrint(session.allocator, "run-{d}", .{std.time.nanoTimestamp()}), .{ .object = body });
    const id = kelivela.getString(operation, "id", null) orelse return error.InvalidResponse;
    const result = try session.client.waitOperation(id, 35_000);
    return result;
}
