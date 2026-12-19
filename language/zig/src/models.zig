const std = @import("std");
const json = @import("json.zig");

pub const SYSTEM = "system";
pub const USER = "user";
pub const ASSISTANT = "assistant";
pub const TOOL = "tool";
pub const STREAM_VALUES = "values";
pub const STREAM_UPDATES = "updates";
pub const STREAM_MESSAGES = "messages";
pub const STREAM_TASKS = "tasks";
pub const STREAM_DEBUG = "debug";
pub const STREAM_CHECKPOINT = "checkpoint";
pub const stream_kinds = [_][]const u8{ STREAM_VALUES, STREAM_UPDATES, STREAM_MESSAGES, STREAM_TASKS, STREAM_DEBUG, STREAM_CHECKPOINT };

pub const StreamPart = struct {
    run_id: []const u8 = "",
    session_id: []const u8 = "",
    kind: []const u8 = "",
    step: i64 = 0,
    data: json.Json = .{ .null = {} },
    at: []const u8 = "",
};

pub const ContentBlock = struct {
    type: []const u8 = "text",
    text: ?[]const u8 = null,
    image_url: ?[]const u8 = null,
    data: ?[]const u8 = null,
};

pub const ToolCall = struct {
    id: []const u8 = "",
    name: []const u8 = "",
    arguments: json.Json = .{ .object = .empty },
};

pub const Message = struct {
    role: []const u8,
    content: ?[]const u8 = null,
    content_blocks: []const ContentBlock = &.{},
    tool_calls: []const ToolCall = &.{},
    tool_id: ?[]const u8 = null,
};

pub const ToolSpec = struct {
    name: []const u8,
    description: []const u8 = "",
    parameters: ?json.Json = null,
    risk: ?[]const u8 = null,
};

pub const Usage = struct {
    input_tokens: i64 = 0,
    output_tokens: i64 = 0,
    cached_tokens: i64 = 0,
};

pub const Request = struct {
    messages: []const Message = &.{},
    tools: []const ToolSpec = &.{},
    tool_choice: ?[]const u8 = null,
    response_format: ?json.Json = null,
    temperature: f64 = 0,
};

pub const Response = struct {
    message: Message,
    usage: Usage = .{},
    finish_reason: ?[]const u8 = null,
};

pub const Session = struct {
    id: []const u8,
    messages: []const Message = &.{},
};

pub const RunResult = struct {
    run_id: []const u8 = "",
    output: []const u8 = "",
    steps: i64 = 0,
    usage: Usage = .{},
};

pub const MemoryRecord = struct {
    id: []const u8 = "",
    frame: []const u8 = "",
    content: []const u8 = "",
    created_at: ?[]const u8 = null,
};

pub const PathGrant = struct {
    root: []const u8,
    access: []const u8 = "read",
};

pub const Action = struct {
    kind: []const u8,
    session_id: []const u8,
    tool_name: ?[]const u8 = null,
    arguments: ?json.Json = null,
};

pub const Decision = struct {
    allowed: bool = false,
    reason: []const u8 = "",
};

pub const Event = struct {
    type: []const u8,
    session_id: []const u8,
    run_id: ?[]const u8 = null,
    data: ?json.Json = null,
};

pub fn usagePlus(left: Usage, right: Usage) Usage {
    return .{
        .input_tokens = left.input_tokens + right.input_tokens,
        .output_tokens = left.output_tokens + right.output_tokens,
        .cached_tokens = left.cached_tokens + right.cached_tokens,
    };
}

pub fn messageWire(allocator: std.mem.Allocator, message: Message) !json.Json {
    var object = std.json.ObjectMap.empty;
    try object.put(allocator, "role", .{ .string = message.role });
    if (message.content) |content| try object.put(allocator, "content", .{ .string = content });
    if (message.content_blocks.len > 0) {
        var blocks = std.json.Array.init(allocator);
        for (message.content_blocks) |block| {
            var item = std.json.ObjectMap.empty;
            try item.put(allocator, "type", .{ .string = block.type });
            if (block.text) |text| try item.put(allocator, "text", .{ .string = text });
            if (block.image_url) |image| try item.put(allocator, "image_url", .{ .string = image });
            if (block.data) |data| try item.put(allocator, "data", .{ .string = data });
            try blocks.append(.{ .object = item });
        }
        try object.put(allocator, "contentBlocks", .{ .array = blocks });
    }
    if (message.tool_calls.len > 0) {
        var calls = std.json.Array.init(allocator);
        for (message.tool_calls) |call| {
            var item = std.json.ObjectMap.empty;
            try item.put(allocator, "id", .{ .string = call.id });
            try item.put(allocator, "name", .{ .string = call.name });
            try item.put(allocator, "arguments", call.arguments);
            try calls.append(.{ .object = item });
        }
        try object.put(allocator, "toolCalls", .{ .array = calls });
    }
    if (message.tool_id) |tool_id| try object.put(allocator, "toolId", .{ .string = tool_id });
    return .{ .object = object };
}

pub fn eventWire(allocator: std.mem.Allocator, event: Event) !json.Json {
    var object = std.json.ObjectMap.empty;
    try object.put(allocator, "type", .{ .string = event.type });
    try object.put(allocator, "sessionId", .{ .string = event.session_id });
    if (event.run_id) |run_id| try object.put(allocator, "runId", .{ .string = run_id });
    if (event.data) |data| try object.put(allocator, "data", data);
    return .{ .object = object };
}

pub fn runResultWire(allocator: std.mem.Allocator, result: RunResult) !json.Json {
    var object = std.json.ObjectMap.empty;
    try object.put(allocator, "runId", .{ .string = result.run_id });
    try object.put(allocator, "output", .{ .string = result.output });
    try object.put(allocator, "steps", .{ .integer = result.steps });
    var usage = std.json.ObjectMap.empty;
    try usage.put(allocator, "inputTokens", .{ .integer = result.usage.input_tokens });
    try usage.put(allocator, "outputTokens", .{ .integer = result.usage.output_tokens });
    if (result.usage.cached_tokens != 0) {
        try usage.put(allocator, "cachedTokens", .{ .integer = result.usage.cached_tokens });
    }
    try object.put(allocator, "usage", .{ .object = usage });
    return .{ .object = object };
}

pub fn streamPart(
    allocator: std.mem.Allocator,
    run_id: []const u8,
    session_id: []const u8,
    kind: []const u8,
    step: i64,
    data: json.Json,
) !StreamPart {
    return .{
        .run_id = run_id,
        .session_id = session_id,
        .kind = kind,
        .step = step,
        .data = data,
        .at = try timestampNow(allocator),
    };
}

const TimeParts = struct { seconds: i64, nanos: u32 };

fn timestampNow(allocator: std.mem.Allocator) ![]u8 {
    const timestamp = std.Io.Clock.real.now(std.Io.Threaded.global_single_threaded.io());
    const per_second: i96 = std.time.ns_per_s;
    const parts = TimeParts{
        .seconds = @intCast(@divFloor(timestamp.nanoseconds, per_second)),
        .nanos = @intCast(@mod(timestamp.nanoseconds, per_second)),
    };
    const days = @divFloor(parts.seconds, 86_400);
    const day_seconds = @mod(parts.seconds, 86_400);
    const civil = civilFromDays(days);
    const year = try padZeros(allocator, civil.year, 4);
    const month = try padZeros(allocator, civil.month, 2);
    const day = try padZeros(allocator, civil.day, 2);
    const hour = try padZeros(allocator, @divFloor(day_seconds, 3_600), 2);
    const minute = try padZeros(allocator, @divFloor(@mod(day_seconds, 3_600), 60), 2);
    const second = try padZeros(allocator, @mod(day_seconds, 60), 2);
    const nanos = try padZeros(allocator, parts.nanos, 9);
    return std.fmt.allocPrint(
        allocator,
        "{s}-{s}-{s}T{s}:{s}:{s}.{s}Z",
        .{ year, month, day, hour, minute, second, nanos },
    );
}

fn padZeros(allocator: std.mem.Allocator, value: anytype, width: usize) ![]u8 {
    const raw = try std.fmt.allocPrint(allocator, "{d}", .{value});
    if (raw.len >= width) return raw;
    const output = try allocator.alloc(u8, width);
    @memset(output[0 .. width - raw.len], '0');
    @memcpy(output[width - raw.len ..], raw);
    return output;
}

const Civil = struct {
    year: i64,
    month: u32,
    day: u32,
};

fn civilFromDays(days: i64) Civil {
    const shifted = days + 719_468;
    const era = @divFloor(if (shifted >= 0) shifted else shifted - 146_096, 146_097);
    const day_of_era = shifted - era * 146_097;
    const year_of_era = @divFloor(
        day_of_era - @divFloor(day_of_era, 1_460) + @divFloor(day_of_era, 36_524) - @divFloor(day_of_era, 146_096),
        365,
    );
    const year = year_of_era + era * 400;
    const day_of_year = day_of_era - (365 * year_of_era + @divFloor(year_of_era, 4) - @divFloor(year_of_era, 100));
    const month_prime = @divFloor(5 * day_of_year + 2, 153);
    const day = day_of_year - @divFloor(153 * month_prime + 2, 5) + 1;
    const month = if (month_prime < 10) month_prime + 3 else month_prime - 9;
    return .{
        .year = if (month <= 2) year + 1 else year,
        .month = @intCast(month),
        .day = @intCast(day),
    };
}
