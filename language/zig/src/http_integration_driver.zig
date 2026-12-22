const std = @import("std");
const praxo = @import("praxo.zig");
const anthropic = @import("anthropic.zig");
const gemini = @import("gemini.zig");
const json = praxo.json;
const mcp = praxo.mcp;

const DeltaSink = struct {
    total: usize = 0,

    fn emit(ctx: *anyopaque, delta: []const u8) void {
        const self: *DeltaSink = @ptrCast(@alignCast(ctx));
        self.total += delta.len;
    }

    fn handler(self: *DeltaSink) praxo.agent.DeltaHandler {
        return .{ .ctx = self, .emitFn = emit };
    }
};

fn expectProviderCode(err: anyerror, expected: []const u8) !void {
    const code = praxo.openaicompat.providerCode(err);
    if (!std.mem.eql(u8, code, expected)) return error.UnexpectedErrorCode;
}

fn expectOtelCode(err: anyerror, expected: []const u8) !void {
    const code = praxo.otel.errorCode(err);
    if (!std.mem.eql(u8, code, expected)) return error.UnexpectedErrorCode;
}

fn runProviderScenario(allocator: std.mem.Allocator, scenario: []const u8, base: []const u8, prefix: []const u8, timeout_ms: u64) !void {
    const url = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ base, prefix });
    var openai = praxo.openaicompat.Adapter.init(allocator, url, "test");
    openai.api_key = "key";
    openai.timeout_ms = timeout_ms;
    var claude = anthropic.Adapter.init(allocator, url, "claude-test");
    claude.api_key = "key";
    claude.timeout_ms = timeout_ms;
    var gemini_adapter = gemini.Adapter.init(allocator, url, "test");
    gemini_adapter.api_key = "key";
    gemini_adapter.timeout_ms = timeout_ms;
    const request = praxo.models.Request{
        .messages = &.{.{ .role = praxo.models.USER, .content = "hi" }},
    };
    if (std.mem.eql(u8, scenario, "success")) {
        const openai_response = try openai.generate(request);
        if (!std.mem.eql(u8, openai_response.message.content orelse "", "hello")) return error.UnexpectedContent;
        var openai_deltas = DeltaSink{};
        const openai_stream = try openai.generateStream(request, openai_deltas.handler());
        if (!std.mem.eql(u8, openai_stream.message.content orelse "", "hello") or openai_deltas.total != 5) return error.UnexpectedStream;
        const claude_response = try claude.generate(request);
        if (!std.mem.eql(u8, claude_response.message.content orelse "", "hello")) return error.UnexpectedContent;
        var claude_deltas = DeltaSink{};
        const claude_stream = try claude.generateStream(request, claude_deltas.handler());
        if (!std.mem.eql(u8, claude_stream.message.content orelse "", "hello") or claude_deltas.total != 5) return error.UnexpectedStream;
        const gemini_response = try gemini_adapter.generate(request);
        if (!std.mem.eql(u8, gemini_response.message.content orelse "", "hello")) return error.UnexpectedContent;
        var gemini_deltas = DeltaSink{};
        const gemini_stream = try gemini_adapter.generateStream(request, gemini_deltas.handler());
        if (!std.mem.eql(u8, gemini_stream.message.content orelse "", "hello") or gemini_deltas.total != 5) return error.UnexpectedStream;
        std.debug.print("ok provider_success\n", .{});
        return;
    }
    if (openai.generate(request)) |_| {
        return error.ExpectedFailure;
    } else |err| {
        try expectProviderCode(err, "PROVIDER_HTTP");
    }
    if (claude.generate(request)) |_| {
        return error.ExpectedFailure;
    } else |err| {
        try expectProviderCode(err, "PROVIDER_HTTP");
    }
    if (gemini_adapter.generate(request)) |_| {
        return error.ExpectedFailure;
    } else |err| {
        try expectProviderCode(err, "PROVIDER_HTTP");
    }
    std.debug.print("ok provider_{s}\n", .{scenario});
}

fn runEventScenario(allocator: std.mem.Allocator, scenario: []const u8, base: []const u8, prefix: []const u8, timeout_ms: u64) !void {
    const url = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ base, prefix });
    const event = praxo.models.Event{
        .type = "tool.call",
        .session_id = "s1",
        .run_id = "run-1",
        .data = try json.parse(allocator, "{\"name\":\"echo\"}"),
    };
    var harmovela = praxo.harmovela.Sink.init(allocator, url);
    harmovela.timeout_ms = timeout_ms;
    var otel = praxo.otel.Sink.init(allocator, try std.fmt.allocPrint(allocator, "{s}/v1/traces", .{url}));
    otel.allowed_data_keys = &.{"name"};
    otel.timeout_ms = timeout_ms;
    var metrics = praxo.otel.Metrics.init(allocator, try std.fmt.allocPrint(allocator, "{s}/v1/metrics", .{url}));
    metrics.timeout_ms = timeout_ms;
    const labels = try json.parse(allocator, "{\"code\":\"AGENT_MAX_STEPS\",\"category\":\"resource\",\"operation\":\"run.execute\"}");
    if (std.mem.eql(u8, scenario, "success")) {
        try harmovela.emit(event);
        try otel.emit(event);
        try metrics.recordFailure(labels);
        std.debug.print("ok event_success\n", .{});
        return;
    }
    var harmovela_error: ?anyerror = null;
    harmovela.emit(event) catch |err| {
        harmovela_error = err;
    };
    if (harmovela_error == null) return error.ExpectedFailure;
    if (harmovela_error.? != praxo.harmovela.SinkError.HarmovelaHttp) return harmovela_error.?;
    var otel_error: ?anyerror = null;
    otel.emit(event) catch |err| {
        otel_error = err;
    };
    if (otel_error == null) return error.ExpectedFailure;
    try expectOtelCode(otel_error.?, "OTEL_HTTP");
    var metrics_error: ?anyerror = null;
    metrics.recordFailure(labels) catch |err| {
        metrics_error = err;
    };
    if (metrics_error == null) return error.ExpectedFailure;
    try expectOtelCode(metrics_error.?, "OTEL_HTTP");
    std.debug.print("ok event_{s}\n", .{scenario});
}

fn runMcpScenario(allocator: std.mem.Allocator, scenario: []const u8, base: []const u8, prefix: []const u8, timeout_ms: u64, expected_code: []const u8) !void {
    const endpoint = try std.fmt.allocPrint(allocator, "{s}/{s}/mcp", .{ base, prefix });
    var http_transport = mcp.HttpTransport.init(allocator, endpoint) catch return error.SetupFailed;
    var client = mcp.Client.init(allocator, http_transport.transport(), "2025-03-26", "0.6.0", timeout_ms);
    if (std.mem.eql(u8, scenario, "success")) {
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
        std.debug.print("ok mcp_success\n", .{});
        return;
    }
    var mcp_error: ?anyerror = null;
    client.start() catch |err| {
        mcp_error = err;
    };
    if (mcp_error == null) return error.ExpectedFailure;
    if (mcp_error.? != mcp.McpError.McpTransport) return mcp_error.?;
    if (!std.mem.eql(u8, expected_code, "McpTransport")) return error.UnexpectedErrorCode;
    std.debug.print("ok mcp_{s}\n", .{scenario});
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(allocator);
    if (argv.len < 3) return error.Usage;
    const scenario = argv[1];
    const base = argv[2];
    if (std.mem.eql(u8, scenario, "provider_success")) {
        try runProviderScenario(allocator, "success", base, "ok", 3000);
    } else if (std.mem.eql(u8, scenario, "provider_redirect")) {
        try runProviderScenario(allocator, "redirect", base, "redirect", 3000);
    } else if (std.mem.eql(u8, scenario, "provider_timeout")) {
        try runProviderScenario(allocator, "timeout", base, "slow", 200);
    } else if (std.mem.eql(u8, scenario, "event_success")) {
        try runEventScenario(allocator, "success", base, "ok", 3000);
    } else if (std.mem.eql(u8, scenario, "event_redirect")) {
        try runEventScenario(allocator, "redirect", base, "redirect", 3000);
    } else if (std.mem.eql(u8, scenario, "event_timeout")) {
        try runEventScenario(allocator, "timeout", base, "slow", 200);
    } else if (std.mem.eql(u8, scenario, "mcp_success")) {
        try runMcpScenario(allocator, "success", base, "ok", 3000, "");
    } else if (std.mem.eql(u8, scenario, "mcp_redirect")) {
        try runMcpScenario(allocator, "redirect", base, "redirect", 3000, "McpTransport");
    } else if (std.mem.eql(u8, scenario, "mcp_timeout")) {
        try runMcpScenario(allocator, "timeout", base, "slow", 300, "McpTransport");
    } else {
        return error.UnknownScenario;
    }
}
