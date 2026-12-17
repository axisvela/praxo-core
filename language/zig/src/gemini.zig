const std = @import("std");
const agent = @import("agent.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const compat = @import("openaicompat.zig");
const http_budget = @import("http_budget.zig");

const Allocator = std.mem.Allocator;

pub const Adapter = struct {
    allocator: Allocator,
    base_url: []const u8,
    model: []const u8,
    api_key: []const u8 = "",
    max_output_tokens: i64 = 0,
    transport: ?compat.Transport = null,

    pub fn init(allocator: Allocator, base_url: []const u8, model: []const u8) Adapter {
        return .{ .allocator = allocator, .base_url = base_url, .model = model };
    }

    pub fn payload(self: *const Adapter, request: models.Request) !json.Json {
        var system = std.json.Array.init(self.allocator);
        var contents = std.json.Array.init(self.allocator);
        var pending = std.json.Array.init(self.allocator);
        var names = std.StringHashMap([]const u8).init(self.allocator);
        for (request.messages) |message| {
            if (std.mem.eql(u8, message.role, models.SYSTEM)) {
                if (message.content) |text| {
                    if (text.len > 0) {
                        var part = std.json.ObjectMap.empty;
                        try part.put(self.allocator, "text", .{ .string = text });
                        try system.append(.{ .object = part });
                    }
                }
                continue;
            }
            if (std.mem.eql(u8, message.role, models.TOOL)) {
                const id = message.tool_id orelse "";
                const name = names.get(id) orelse if (id.len > 0) id else "tool";
                var response = std.json.ObjectMap.empty;
                try response.put(self.allocator, "result", .{ .string = message.content orelse "" });
                var function = std.json.ObjectMap.empty;
                try function.put(self.allocator, "name", .{ .string = name });
                try function.put(self.allocator, "response", .{ .object = response });
                var part = std.json.ObjectMap.empty;
                try part.put(self.allocator, "functionResponse", .{ .object = function });
                try pending.append(.{ .object = part });
                continue;
            }
            if (pending.items.len > 0) {
                var group = std.json.ObjectMap.empty;
                try group.put(self.allocator, "role", .{ .string = "user" });
                try group.put(self.allocator, "parts", .{ .array = pending });
                try contents.append(.{ .object = group });
                pending = std.json.Array.init(self.allocator);
            }
            const parts = try messageParts(self.allocator, message);
            if (parts.array.items.len > 0) {
                var item = std.json.ObjectMap.empty;
                try item.put(self.allocator, "role", .{ .string = if (std.mem.eql(u8, message.role, models.ASSISTANT)) "model" else "user" });
                try item.put(self.allocator, "parts", parts);
                try contents.append(.{ .object = item });
            }
            for (message.tool_calls) |call| {
                if (call.id.len > 0 and call.name.len > 0) {
                    try names.put(call.id, call.name);
                }
            }
        }
        if (pending.items.len > 0) {
            var group = std.json.ObjectMap.empty;
            try group.put(self.allocator, "role", .{ .string = "user" });
            try group.put(self.allocator, "parts", .{ .array = pending });
            try contents.append(.{ .object = group });
        }
        var root = std.json.ObjectMap.empty;
        try root.put(self.allocator, "contents", .{ .array = contents });
        if (system.items.len > 0) {
            var instruction = std.json.ObjectMap.empty;
            try instruction.put(self.allocator, "parts", .{ .array = system });
            try root.put(self.allocator, "system_instruction", .{ .object = instruction });
        }
        if (request.tools.len > 0) {
            var declarations = std.json.Array.init(self.allocator);
            for (request.tools) |tool| {
                var item = std.json.ObjectMap.empty;
                try item.put(self.allocator, "name", .{ .string = tool.name });
                try item.put(self.allocator, "description", .{ .string = tool.description });
                try item.put(self.allocator, "parameters", tool.parameters orelse .{ .object = .empty });
                try declarations.append(.{ .object = item });
            }
            var group = std.json.ObjectMap.empty;
            try group.put(self.allocator, "functionDeclarations", .{ .array = declarations });
            var tools = std.json.Array.init(self.allocator);
            try tools.append(.{ .object = group });
            try root.put(self.allocator, "tools", .{ .array = tools });
            const mode = if (request.tool_choice) |choice|
                if (std.mem.eql(u8, choice, "required")) "ANY" else if (std.mem.eql(u8, choice, "none")) "NONE" else "AUTO"
            else
                "AUTO";
            var config = std.json.ObjectMap.empty;
            var calling = std.json.ObjectMap.empty;
            try calling.put(self.allocator, "mode", .{ .string = mode });
            try config.put(self.allocator, "functionCallingConfig", .{ .object = calling });
            try root.put(self.allocator, "toolConfig", .{ .object = config });
        }
        if (self.max_output_tokens > 0) {
            var generation = std.json.ObjectMap.empty;
            try generation.put(self.allocator, "maxOutputTokens", .{ .integer = self.max_output_tokens });
            try root.put(self.allocator, "generationConfig", .{ .object = generation });
        }
        return .{ .object = root };
    }

    pub fn parseResponse(self: *const Adapter, data: json.Json) !models.Response {
        if (json.get(data, "error") != null) return compat.ProviderError.ProviderHttp;
        const candidates = json.array(data, "candidates");
        if (candidates.len == 0) return compat.ProviderError.ProviderHttp;
        const candidate = candidates[0];
        const content = json.get(candidate, "content") orelse json.Json{ .null = {} };
        var text = std.array_list.Managed(u8).init(self.allocator);
        var calls = std.array_list.Managed(models.ToolCall).init(self.allocator);
        var call_index: usize = 0;
        for (json.array(content, "parts")) |part| {
            if (json.string(part, "text")) |value| try text.appendSlice(value);
            if (json.get(part, "functionCall")) |call| {
                if (call != .object) continue;
                var arguments = json.Json{ .object = .empty };
                if (json.get(call, "args")) |args| {
                    if (args == .object) arguments = args;
                }
                call_index += 1;
                try calls.append(.{
                    .id = try std.fmt.allocPrint(self.allocator, "call-{d}", .{call_index}),
                    .name = json.string(call, "name") orelse "",
                    .arguments = arguments,
                });
            }
        }
        const usage = json.get(data, "usageMetadata") orelse json.Json{ .null = {} };
        return .{
            .message = .{
                .role = models.ASSISTANT,
                .content = try text.toOwnedSlice(),
                .tool_calls = try calls.toOwnedSlice(),
            },
            .usage = .{
                .input_tokens = json.integerStrict(usage, "promptTokenCount", 0) catch return compat.ProviderError.ProviderJson,
                .output_tokens = json.integerStrict(usage, "candidatesTokenCount", 0) catch return compat.ProviderError.ProviderJson,
                .cached_tokens = json.integerStrict(usage, "cachedContentTokenCount", 0) catch return compat.ProviderError.ProviderJson,
            },
            .finish_reason = json.string(candidate, "finishReason"),
        };
    }

    pub fn generate(self: *Adapter, request: models.Request) !models.Response {
        if (self.base_url.len == 0 or self.api_key.len == 0 or self.model.len == 0) return compat.ProviderError.ProviderBaseUrlRequired;
        const request_payload = try self.payload(request);
        const path = try std.fmt.allocPrint(self.allocator, "/v1beta/models/{s}:generateContent", .{self.model});
        const result = if (self.transport) |transport|
            try transport.send(self.allocator, path, request_payload)
        else
            try self.post(path, request_payload, false);
        if (result.status < 200 or result.status >= 300) return compat.ProviderError.ProviderHttp;
        const data = json.parse(self.allocator, result.body) catch return compat.ProviderError.ProviderJson;
        return self.parseResponse(data);
    }

    pub fn generateStream(self: *Adapter, request: models.Request, on_delta: agent.DeltaHandler) !models.Response {
        if (self.base_url.len == 0 or self.api_key.len == 0 or self.model.len == 0) return compat.ProviderError.ProviderBaseUrlRequired;
        const request_payload = try self.payload(request);
        const path = try std.fmt.allocPrint(self.allocator, "/v1beta/models/{s}:streamGenerateContent?alt=sse", .{self.model});
        const result = if (self.transport) |transport|
            try transport.send(self.allocator, path, request_payload)
        else
            try self.post(path, request_payload, true);
        if (result.status < 200 or result.status >= 300) return compat.ProviderError.ProviderHttp;
        return self.parseSse(result.body, on_delta);
    }

    pub fn asModel(self: *Adapter) agent.Model {
        return .{
            .ctx = self,
            .generateFn = generateModel,
            .streamFn = generateStreamModel,
        };
    }

    fn generateStreamModel(ctx: *anyopaque, request: models.Request, on_delta: agent.DeltaHandler) anyerror!models.Response {
        const self: *Adapter = @ptrCast(@alignCast(ctx));
        return self.generateStream(request, on_delta);
    }

    fn parseSse(self: *Adapter, text: []const u8, on_delta: agent.DeltaHandler) !models.Response {
        var content = std.array_list.Managed(u8).init(self.allocator);
        var calls = std.array_list.Managed(models.ToolCall).init(self.allocator);
        var input_tokens: i64 = 0;
        var output_tokens: i64 = 0;
        var cached_tokens: i64 = 0;
        var finish_reason: ?[]const u8 = null;
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \r\t");
            if (!std.mem.startsWith(u8, line, "data:")) continue;
            const chunk = std.mem.trim(u8, line[5..], " \r\t");
            if (chunk.len == 0 or std.mem.eql(u8, chunk, "[DONE]")) continue;
            const event = json.parse(self.allocator, chunk) catch return compat.ProviderError.ModelStream;
            if (event != .object) continue;
            if (json.get(event, "error") != null) return compat.ProviderError.ModelStream;
            if (json.get(event, "usageMetadata")) |usage| {
                input_tokens = json.integer(usage, "promptTokenCount", input_tokens);
                output_tokens = json.integer(usage, "candidatesTokenCount", output_tokens);
                cached_tokens = json.integer(usage, "cachedContentTokenCount", cached_tokens);
            }
            const candidates = json.array(event, "candidates");
            if (candidates.len == 0) continue;
            const candidate = candidates[0];
            if (json.string(candidate, "finishReason")) |reason| {
                if (reason.len > 0) finish_reason = reason;
            }
            const candidate_content = json.get(candidate, "content") orelse json.Json{ .null = {} };
            for (json.array(candidate_content, "parts")) |part| {
                if (json.string(part, "text")) |piece| {
                    if (piece.len > 0) {
                        try content.appendSlice(piece);
                        on_delta.emit(piece);
                    }
                }
                if (json.get(part, "functionCall")) |call| {
                    if (call != .object) continue;
                    var arguments = json.Json{ .object = .empty };
                    if (json.get(call, "args")) |args| {
                        if (args == .object) arguments = args;
                    }
                    try calls.append(.{
                        .id = try std.fmt.allocPrint(self.allocator, "call-{d}", .{calls.items.len + 1}),
                        .name = json.string(call, "name") orelse "",
                        .arguments = arguments,
                    });
                }
            }
        }
        if (finish_reason == null) return compat.ProviderError.ModelStream;
        return .{
            .message = .{
                .role = models.ASSISTANT,
                .content = try content.toOwnedSlice(),
                .tool_calls = try calls.toOwnedSlice(),
            },
            .usage = .{
                .input_tokens = input_tokens,
                .output_tokens = output_tokens,
                .cached_tokens = cached_tokens,
            },
            .finish_reason = finish_reason,
        };
    }

    fn generateModel(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *Adapter = @ptrCast(@alignCast(ctx));
        return self.generate(request);
    }

    fn post(self: *Adapter, path: []const u8, request_payload: json.Json, stream: bool) !compat.TransportResult {
        const base = std.mem.trimEnd(u8, self.base_url, "/");
        const url = try std.fmt.allocPrint(self.allocator, "{s}{s}", .{ base, path });
        defer self.allocator.free(url);
        const body = try json.stringify(self.allocator, request_payload);
        defer self.allocator.free(body);
        var client = std.http.Client{
            .allocator = self.allocator,
            .io = std.Io.Threaded.global_single_threaded.io(),
        };
        defer client.deinit();
        var key_buffer: [512]u8 = undefined;
        const key_header = try std.fmt.bufPrint(&key_buffer, "{s}", .{self.api_key});
        const headers = [_]std.http.Header{
            .{ .name = "content-type", .value = "application/json" },
            .{ .name = "x-goog-api-key", .value = key_header },
        };
        const limit = if (stream) http_budget.stream_limit else http_budget.response_limit;
        const result = http_budget.fetch(self.allocator, &client, .{
            .location = .{ .url = url },
            .method = .POST,
            .payload = body,
            .extra_headers = &headers,
        }, limit) catch |err| switch (err) {
            error.ResponseTooLarge => return compat.ProviderError.ProviderHttp,
            else => return err,
        };
        return .{ .status = result.status, .body = result.body };
    }
};

fn messageParts(allocator: Allocator, message: models.Message) !json.Json {
    var parts = std.json.Array.init(allocator);
    if (message.content) |text| {
        if (text.len > 0) {
            var part = std.json.ObjectMap.empty;
            try part.put(allocator, "text", .{ .string = text });
            try parts.append(.{ .object = part });
        }
    }
    for (message.content_blocks) |block| {
        if (std.mem.eql(u8, block.type, "text")) {
            if (block.text) |text| {
                if (text.len > 0) {
                    var part = std.json.ObjectMap.empty;
                    try part.put(allocator, "text", .{ .string = text });
                    try parts.append(.{ .object = part });
                }
            }
        }
    }
    for (message.tool_calls) |call| {
        var function = std.json.ObjectMap.empty;
        try function.put(allocator, "name", .{ .string = call.name });
        try function.put(allocator, "args", call.arguments);
        var part = std.json.ObjectMap.empty;
        try part.put(allocator, "functionCall", .{ .object = function });
        try parts.append(.{ .object = part });
    }
    return .{ .array = parts };
}

test "gemini maps request and response" {
    const allocator = std.heap.page_allocator;
    var captured_path: []const u8 = "";
    const Context = struct {
        path: *[]const u8,
        fn send(ctx: *anyopaque, allocator_value: Allocator, path: []const u8, payload: json.Json) anyerror!compat.TransportResult {
            _ = allocator_value;
            _ = payload;
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.path.* = path;
            return .{ .status = 200, .body = "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hello\"},{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":3,\"candidatesTokenCount\":4}}" };
        }
    };
    var context = Context{ .path = &captured_path };
    var adapter = Adapter.init(allocator, "https://example.test", "gemini-test");
    adapter.api_key = "gk";
    adapter.transport = .{ .ctx = &context, .sendFn = Context.send };
    const request = models.Request{
        .messages = &.{
            .{ .role = models.SYSTEM, .content = "be brief" },
            .{ .role = models.USER, .content = "hi" },
        },
        .tools = &.{.{ .name = "echo", .description = "Echo" }},
        .tool_choice = "auto",
    };
    const response = try adapter.generate(request);
    try std.testing.expect(std.mem.indexOf(u8, captured_path, ":generateContent") != null);
    try std.testing.expectEqualStrings("hello", response.message.content.?);
    try std.testing.expectEqual(@as(i64, 3), response.usage.input_tokens);
    try std.testing.expectEqualStrings("echo", response.message.tool_calls[0].name);
}

test "gemini reassembles stream" {
    const allocator = std.heap.page_allocator;
    const Context = struct {
        fn send(ctx: *anyopaque, allocator_value: Allocator, path: []const u8, payload: json.Json) anyerror!compat.TransportResult {
            _ = ctx;
            _ = allocator_value;
            _ = payload;
            try std.testing.expect(std.mem.indexOf(u8, path, ":streamGenerateContent") != null);
            try std.testing.expect(std.mem.indexOf(u8, path, "alt=sse") != null);
            return .{ .status = 200, .body =
                "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}\n\n" ++
                "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"},{\"functionCall\":{\"name\":\"echo\",\"args\":{\"text\":\"hi\"}}}]},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4,\"candidatesTokenCount\":2,\"cachedContentTokenCount\":1}}" };
        }
    };
    var context: u8 = 0;
    var adapter = Adapter.init(allocator, "https://example.test", "gemini-test");
    adapter.api_key = "gk";
    adapter.transport = .{ .ctx = &context, .sendFn = Context.send };
    const Collector = struct {
        var deltas: [8][]const u8 = undefined;
        var count: usize = 0;
        fn emit(ctx: *anyopaque, delta: []const u8) void {
            _ = ctx;
            if (@This().count >= @This().deltas.len) return;
            @This().deltas[@This().count] = delta;
            @This().count += 1;
        }
    };
    Collector.count = 0;
    const response = try adapter.generateStream(
        .{ .messages = &.{.{ .role = models.USER, .content = "hi" }} },
        .{ .ctx = undefined, .emitFn = Collector.emit },
    );
    try std.testing.expectEqual(@as(usize, 2), Collector.count);
    try std.testing.expectEqualStrings("he", Collector.deltas[0]);
    try std.testing.expectEqualStrings("llo", Collector.deltas[1]);
    try std.testing.expectEqualStrings("hello", response.message.content.?);
    try std.testing.expectEqual(@as(i64, 4), response.usage.input_tokens);
    try std.testing.expectEqual(@as(i64, 2), response.usage.output_tokens);
    try std.testing.expectEqual(@as(i64, 1), response.usage.cached_tokens);
    try std.testing.expectEqualStrings("STOP", response.finish_reason.?);
    try std.testing.expectEqualStrings("echo", response.message.tool_calls[0].name);
    try std.testing.expectEqualStrings("hi", response.message.tool_calls[0].arguments.object.get("text").?.string);
}

test "gemini rejects stream without terminal finish reason" {
    const allocator = std.heap.page_allocator;
    const Context = struct {
        fn send(ctx: *anyopaque, allocator_value: Allocator, path: []const u8, payload: json.Json) anyerror!compat.TransportResult {
            _ = ctx;
            _ = allocator_value;
            _ = payload;
            _ = path;
            return .{ .status = 200, .body =
                "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"he\"}]}}]}\n\n" ++
                "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"llo\"}]}}],\"usageMetadata\":{\"promptTokenCount\":4,\"candidatesTokenCount\":2}}" };
        }
    };
    var context: u8 = 0;
    var adapter = Adapter.init(allocator, "https://example.test", "gemini-test");
    adapter.api_key = "gk";
    adapter.transport = .{ .ctx = &context, .sendFn = Context.send };
    try std.testing.expectError(compat.ProviderError.ModelStream, adapter.generateStream(
        .{ .messages = &.{.{ .role = models.USER, .content = "hi" }} },
        .{ .ctx = undefined, .emitFn = struct {
            fn emit(ctx: *anyopaque, delta: []const u8) void {
                _ = ctx;
                _ = delta;
            }
        }.emit },
    ));
}
