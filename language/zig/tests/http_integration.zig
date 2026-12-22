const std = @import("std");
const praxo = @import("praxo");
const json = praxo.json;
const mcp = praxo.mcp;

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(allocator);
    if (argv.len < 3) return error.Usage;
    const scenario = argv[1];
    const base = argv[2];
    const endpoint = try std.fmt.allocPrint(allocator, "{s}/{s}/mcp", .{ base, scenario });
    var http_transport = mcp.HttpTransport.init(allocator, endpoint) catch return error.SetupFailed;
    var client = mcp.Client.init(allocator, http_transport.transport(), "2025-03-26", "0.6.0", 1000);
    if (std.mem.eql(u8, scenario, "accepted")) {
        try client.start();
        const tools = try client.listTools();
        if (tools.len != 1) return error.ExpectedToolCount;
        const tool_args = try json.parse(allocator, "{\"text\":\"hi\"}");
        const result = try client.callTool("echo", tool_args);
        switch (result) {
            .string => |text| if (!std.mem.eql(u8, text, "ok")) return error.ExpectedResult,
            else => return error.ExpectedResult,
        }
        client.close();
        std.debug.print("ok accepted\n", .{});
        return;
    }
    _ = client.start() catch |err| {
        if (err == mcp.McpError.McpTransport) {
            std.debug.print("ok {s}\n", .{scenario});
            return;
        }
        return err;
    };
    return error.ExpectedFailure;
}
