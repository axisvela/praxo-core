const std = @import("std");
const agent = @import("agent.zig");
const http_budget = @import("http_budget.zig");
const json = @import("json.zig");
const models = @import("models.zig");

const Allocator = std.mem.Allocator;

pub const ProviderError = error{
    ProviderBaseUrlRequired,
    ProviderHttp,
    ProviderJson,
    ModelStream,
};

pub const TransportResult = struct {
    status: u16,
    body: []const u8,
};

pub const Transport = struct {
    ctx: *anyopaque,
    sendFn: *const fn (ctx: *anyopaque, allocator: Allocator, path: []const u8, payload: json.Json) anyerror!TransportResult,

    pub fn send(self: Transport, allocator: Allocator, path: []const u8, payload: json.Json) !TransportResult {
        return self.sendFn(self.ctx, allocator, path, payload);
    }
};

pub const Adapter = struct {
    allocator: Allocator,
    base_url: []const u8,
    model: []const u8,
    api_key: []const u8 = "",
    transport: ?Transport = null,

    pub fn init(allocator: Allocator, base_url: []const u8, model: []const u8) Adapter {
        return .{ .allocator = allocator, .base_url = base_url, .model = model };
    }

    pub fn payload(self: *const Adapter, request: models.Request) !json.Json {
        var root = std.json.ObjectMap.empty;
        try root.put(self.allocator, "model", .{ .string = self.model });
        var messages = std.json.Array.init(self.allocator);
        for (request.messages) |message| {
            try messages.append(try messagePayload(self.allocator, message));
        }
        try root.put(self.allocator, "messages", .{ .array = messages });
        if (request.tools.len > 0) {
            var tools = std.json.Array.init(self.allocator);
            for (request.tools) |tool| {
                try tools.append(try toolPayload(self.allocator, tool));
            }
            try root.put(self.allocator, "tools", .{ .array = tools });
        }
        if (request.tool_choice) |choice| {
            if (choice.len > 0) {
                try root.put(self.allocator, "tool_choice", .{ .string = choice });
            }
        }
        return .{ .object = root };
    }

    pub fn parseResponse(self: *const Adapter, data: json.Json) !models.Response {
        if (json.get(data, "error")) |provider_error| {
            if (provider_error == .object) return ProviderError.ProviderHttp;
        }
        const choices = json.array(data, "choices");
        if (choices.len == 0) return ProviderError.ProviderJson;
        const choice = choices[0];
        const message = json.get(choice, "message") orelse return ProviderError.ProviderJson;
        if (message != .object) return ProviderError.ProviderJson;
        var tool_calls = std.array_list.Managed(models.ToolCall).init(self.allocator);
        for (json.array(message, "tool_calls")) |call| {
            const function = json.get(call, "function") orelse continue;
            const raw_arguments = json.string(function, "arguments") orelse "";
            var arguments = json.Json{ .object = .empty };
            if (raw_arguments.len > 0) {
                arguments = json.parse(self.allocator, raw_arguments) catch return ProviderError.ProviderJson;
                if (arguments != .object) return ProviderError.ProviderJson;
            }
            try tool_calls.append(.{
                .id = json.string(call, "id") orelse "",
                .name = json.string(function, "name") orelse "",
                .arguments = arguments,
            });
        }
        const usage = json.get(data, "usage") orelse json.Json{ .null = {} };
        return .{
            .message = .{
                .role = models.ASSISTANT,
                .content = json.string(message, "content") orelse "",
                .tool_calls = try tool_calls.toOwnedSlice(),
            },
            .usage = .{
                .input_tokens = json.integerStrict(usage, "prompt_tokens", 0) catch return ProviderError.ProviderJson,
                .output_tokens = json.integerStrict(usage, "completion_tokens", 0) catch return ProviderError.ProviderJson,
            },
            .finish_reason = json.string(choice, "finish_reason"),
        };
    }

    pub fn generate(self: *Adapter, request: models.Request) !models.Response {
        if (self.base_url.len == 0) return ProviderError.ProviderBaseUrlRequired;
        const request_payload = try self.payload(request);
        const body = try json.stringify(self.allocator, request_payload);
        const result = if (self.transport) |transport|
            try transport.send(self.allocator, "/chat/completions", request_payload)
        else
            try self.post(body, false);
        if (result.status < 200 or result.status >= 300) return ProviderError.ProviderHttp;
        const data = json.parse(self.allocator, result.body) catch return ProviderError.ProviderJson;
        return self.parseResponse(data);
    }

    pub fn generateStream(self: *Adapter, request: models.Request, on_delta: agent.DeltaHandler) !models.Response {
        if (self.base_url.len == 0) return ProviderError.ProviderBaseUrlRequired;
        var request_payload = try self.payload(request);
        if (request_payload == .object) {
            try request_payload.object.put(self.allocator, "stream", .{ .bool = true });
        }
        const body = try json.stringify(self.allocator, request_payload);
        const result = if (self.transport) |transport|
            try transport.send(self.allocator, "/chat/completions", request_payload)
        else
            try self.post(body, true);
        if (result.status < 200 or result.status >= 300) return ProviderError.ProviderHttp;
        return self.parseSse(result.body, on_delta);
    }

    pub fn asModel(self: *Adapter) agent.Model {
        return .{
            .ctx = self,
            .generateFn = generateModel,
            .streamFn = generateStreamModel,
        };
    }

    fn generateModel(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *Adapter = @ptrCast(@alignCast(ctx));
        return self.generate(request);
    }

    fn generateStreamModel(ctx: *anyopaque, request: models.Request, on_delta: agent.DeltaHandler) anyerror!models.Response {
        const self: *Adapter = @ptrCast(@alignCast(ctx));
        return self.generateStream(request, on_delta);
    }

    fn parseSse(self: *Adapter, text: []const u8, on_delta: agent.DeltaHandler) !models.Response {
        var content = std.array_list.Managed(u8).init(self.allocator);
        var input_tokens: i64 = 0;
        var output_tokens: i64 = 0;
        var done = false;

        const Partial = struct {
            id: std.array_list.Managed(u8),
            name: std.array_list.Managed(u8),
            arguments: std.array_list.Managed(u8),
            used: bool = false,
        };
        var slots: [8]Partial = undefined;
        for (&slots) |*slot| {
            slot.* = .{
                .id = std.array_list.Managed(u8).init(self.allocator),
                .name = std.array_list.Managed(u8).init(self.allocator),
                .arguments = std.array_list.Managed(u8).init(self.allocator),
            };
        }

        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \r\t");
            if (!std.mem.startsWith(u8, line, "data:")) continue;
            const chunk = std.mem.trim(u8, line[5..], " \r\t");
            if (chunk.len == 0) continue;
            if (std.mem.eql(u8, chunk, "[DONE]")) {
                done = true;
                break;
            }
            const event = json.parse(self.allocator, chunk) catch return ProviderError.ModelStream;
            if (event != .object) continue;
            if (json.object(event, "usage")) |usage| {
                input_tokens = json.integerStrict(.{ .object = usage }, "prompt_tokens", input_tokens) catch return ProviderError.ProviderJson;
                output_tokens = json.integerStrict(.{ .object = usage }, "completion_tokens", output_tokens) catch return ProviderError.ProviderJson;
            }
            for (json.array(event, "choices")) |choice| {
                if (json.object(choice, "delta")) |delta| {
                    const delta_value = json.Json{ .object = delta };
                    if (json.string(delta_value, "content")) |piece| {
                        if (piece.len > 0) {
                            try content.appendSlice(piece);
                            on_delta.emit(piece);
                        }
                    }
                    for (json.array(delta_value, "tool_calls")) |item| {
                        const raw_index = json.integerStrict(item, "index", @as(i64, @intCast(slots.len))) catch return ProviderError.ProviderJson;
                        if (raw_index < 0 or raw_index >= slots.len) return ProviderError.ProviderJson;
                        const index: usize = @intCast(raw_index);
                        const slot = &slots[index];
                        slot.used = true;
                        if (json.string(item, "id")) |id| try slot.id.appendSlice(id);
                        if (json.object(item, "function")) |function_value| {
                            const function_json = json.Json{ .object = function_value };
                            if (json.string(function_json, "name")) |name| try slot.name.appendSlice(name);
                            if (json.string(function_json, "arguments")) |arguments| try slot.arguments.appendSlice(arguments);
                        }
                    }
                }
                if (json.string(choice, "finish_reason")) |_| {
                    done = true;
                }
            }
        }
        if (!done) return ProviderError.ModelStream;

        var tool_calls = std.array_list.Managed(models.ToolCall).init(self.allocator);
        for (&slots) |*slot| {
            if (!slot.used or slot.name.items.len == 0) continue;
            var arguments = json.Json{ .object = .empty };
            if (slot.arguments.items.len > 0) {
                arguments = json.parse(self.allocator, slot.arguments.items) catch return ProviderError.ProviderJson;
                if (arguments != .object) return ProviderError.ProviderJson;
            }
            try tool_calls.append(.{
                .id = try slot.id.toOwnedSlice(),
                .name = try slot.name.toOwnedSlice(),
                .arguments = arguments,
            });
        }
        return .{
            .message = .{
                .role = models.ASSISTANT,
                .content = try content.toOwnedSlice(),
                .tool_calls = try tool_calls.toOwnedSlice(),
            },
            .usage = .{
                .input_tokens = input_tokens,
                .output_tokens = output_tokens,
            },
        };
    }

    fn post(self: *Adapter, body: []const u8, stream: bool) !TransportResult {
        const base = std.mem.trimEnd(u8, self.base_url, "/");
        const url = try std.fmt.allocPrint(self.allocator, "{s}/chat/completions", .{base});
        defer self.allocator.free(url);
        var client = std.http.Client{
            .allocator = self.allocator,
            .io = std.Io.Threaded.global_single_threaded.io(),
        };
        defer client.deinit();
        var auth_buffer: [512]u8 = undefined;
        var header_buffer: [2]std.http.Header = undefined;
        header_buffer[0] = .{ .name = "content-type", .value = "application/json" };
        var headers: []const std.http.Header = header_buffer[0..1];
        if (self.api_key.len > 0) {
            const value = try std.fmt.bufPrint(&auth_buffer, "Bearer {s}", .{self.api_key});
            header_buffer[1] = .{ .name = "authorization", .value = value };
            headers = header_buffer[0..2];
        }
        const limit = if (stream) http_budget.stream_limit else http_budget.response_limit;
        const result = http_budget.fetch(self.allocator, &client, .{
            .location = .{ .url = url },
            .method = .POST,
            .payload = body,
            .extra_headers = headers,
        }, limit) catch |err| switch (err) {
            error.ResponseTooLarge => return ProviderError.ProviderHttp,
            else => return err,
        };
        return .{ .status = result.status, .body = result.body };
    }
};

fn messagePayload(allocator: Allocator, message: models.Message) !json.Json {
    var object = std.json.ObjectMap.empty;
    try object.put(allocator, "role", .{ .string = message.role });
    var content: []const u8 = message.content orelse "";
    if (content.len == 0 and message.content_blocks.len > 0) {
        var joined = std.array_list.Managed(u8).init(allocator);
        for (message.content_blocks) |block| {
            if (std.mem.eql(u8, block.type, "text")) {
                if (block.text) |text| try joined.appendSlice(text);
            }
        }
        content = try joined.toOwnedSlice();
    }
    try object.put(allocator, "content", .{ .string = content });
    if (std.mem.eql(u8, message.role, models.ASSISTANT) and message.tool_calls.len > 0) {
        var calls = std.json.Array.init(allocator);
        for (message.tool_calls) |call| {
            var function_object = std.json.ObjectMap.empty;
            try function_object.put(allocator, "name", .{ .string = call.name });
            const arguments = try json.stringify(allocator, call.arguments);
            try function_object.put(allocator, "arguments", .{ .string = arguments });
            var call_object = std.json.ObjectMap.empty;
            try call_object.put(allocator, "id", .{ .string = call.id });
            try call_object.put(allocator, "type", .{ .string = "function" });
            try call_object.put(allocator, "function", .{ .object = function_object });
            try calls.append(.{ .object = call_object });
        }
        try object.put(allocator, "tool_calls", .{ .array = calls });
    }
    if (std.mem.eql(u8, message.role, models.TOOL)) {
        if (message.tool_id) |tool_id| {
            if (tool_id.len > 0) {
                try object.put(allocator, "tool_call_id", .{ .string = tool_id });
            }
        }
    }
    return .{ .object = object };
}

fn toolPayload(allocator: Allocator, tool: models.ToolSpec) !json.Json {
    var function_object = std.json.ObjectMap.empty;
    try function_object.put(allocator, "name", .{ .string = tool.name });
    try function_object.put(allocator, "description", .{ .string = tool.description });
    if (tool.parameters) |parameters| {
        try function_object.put(allocator, "parameters", parameters);
    } else {
        try function_object.put(allocator, "parameters", json.Json{ .object = .empty });
    }
    var object = std.json.ObjectMap.empty;
    try object.put(allocator, "type", .{ .string = "function" });
    try object.put(allocator, "function", .{ .object = function_object });
    return .{ .object = object };
}

pub fn providerCode(error_value: anyerror) []const u8 {
    return switch (error_value) {
        ProviderError.ProviderHttp, ProviderError.ProviderBaseUrlRequired => "PROVIDER_HTTP",
        ProviderError.ProviderJson => "PROVIDER_JSON",
        ProviderError.ModelStream => "MODEL_STREAM",
        else => @errorName(error_value),
    };
}
