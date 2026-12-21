const std = @import("std");
const json = @import("json.zig");
const models = @import("models.zig");
const schema = @import("jsonschema.zig");

const Allocator = std.mem.Allocator;

pub const PiiRedactor = struct {
    const RuleKind = enum { email, ssn, credit_card, phone };

    pub fn redact(allocator: Allocator, text: []const u8) ![]u8 {
        var output = try allocator.dupe(u8, text);
        inline for (.{ RuleKind.email, RuleKind.ssn, RuleKind.credit_card, RuleKind.phone }) |kind| {
            output = try replaceRule(allocator, output, kind);
        }
        return output;
    }

    fn replaceRule(allocator: Allocator, text: []const u8, kind: RuleKind) ![]u8 {
        const replacement = switch (kind) {
            .email => "[REDACTED:email]",
            .ssn => "[REDACTED:ssn]",
            .credit_card => "[REDACTED:credit_card]",
            .phone => "[REDACTED:phone]",
        };
        var out = std.array_list.Managed(u8).init(allocator);
        var index: usize = 0;
        while (index < text.len) {
            const matched = switch (kind) {
                .email => matchEmail(text, index),
                .ssn => matchSsn(text, index),
                .credit_card => matchCreditCard(text, index),
                .phone => matchPhone(text, index),
            };
            if (matched) |length| {
                try out.appendSlice(replacement);
                index += length;
            } else {
                try out.append(text[index]);
                index += 1;
            }
        }
        return out.toOwnedSlice();
    }

    fn matchEmail(text: []const u8, index: usize) ?usize {
        var pos = index;
        while (pos < text.len and isLocalPart(text[pos])) pos += 1;
        if (pos == index or pos >= text.len or text[pos] != '@') return null;
        pos += 1;
        const domain_start = pos;
        while (pos < text.len and isDomainPart(text[pos])) pos += 1;
        if (pos == domain_start) return null;
        const domain = text[domain_start..pos];
        const dot = std.mem.lastIndexOfScalar(u8, domain, '.') orelse return null;
        const tld = domain[dot + 1 ..];
        if (tld.len < 2 or !allLetters(tld)) return null;
        return pos - index;
    }

    fn matchSsn(text: []const u8, index: usize) ?usize {
        if (index + 11 > text.len) return null;
        if (index > 0 and isWord(text[index - 1])) return null;
        if (index + 11 < text.len and isWord(text[index + 11])) return null;
        const offsets = [_]usize{ 0, 1, 2, 4, 5, 7, 8, 9, 10 };
        for (offsets) |offset| {
            if (!std.ascii.isDigit(text[index + offset])) return null;
        }
        if (text[index + 3] != '-' or text[index + 6] != '-') return null;
        return 11;
    }

    fn matchCreditCard(text: []const u8, index: usize) ?usize {
        if (index > 0 and isWord(text[index - 1])) return null;
        var pos = index;
        var group: usize = 0;
        while (group < 4) : (group += 1) {
            if (pos + 4 > text.len) return null;
            for (0..4) |offset| {
                if (!std.ascii.isDigit(text[pos + offset])) return null;
            }
            pos += 4;
            if (group < 3 and pos < text.len and (text[pos] == ' ' or text[pos] == '-')) pos += 1;
        }
        if (pos < text.len and isWord(text[pos])) return null;
        return pos - index;
    }

    fn matchPhone(text: []const u8, index: usize) ?usize {
        if (index > 0 and isWord(text[index - 1])) return null;
        if (index < text.len and (text[index] == '+' or text[index] == '1')) {
            var pos = index;
            if (text[pos] == '+') pos += 1;
            if (pos < text.len and text[pos] == '1') {
                pos += 1;
                if (pos < text.len and (text[pos] == ' ' or text[pos] == '-' or text[pos] == '.')) pos += 1;
                if (matchPhoneCore(text, pos)) |length| {
                    const end = pos + length;
                    if (end == text.len or !isWord(text[end])) return end - index;
                }
            }
        }
        if (matchPhoneCore(text, index)) |length| {
            const end = index + length;
            if (end == text.len or !isWord(text[end])) return length;
        }
        return null;
    }

    fn matchPhoneCore(text: []const u8, index: usize) ?usize {
        var pos = index;
        if (pos < text.len and text[pos] == '(') pos += 1;
        for (0..3) |offset| {
            if (pos + offset >= text.len or !std.ascii.isDigit(text[pos + offset])) return null;
        }
        pos += 3;
        if (pos < text.len and text[pos] == ')') pos += 1;
        if (pos < text.len and (text[pos] == ' ' or text[pos] == '-' or text[pos] == '.')) pos += 1;
        for (0..3) |offset| {
            if (pos + offset >= text.len or !std.ascii.isDigit(text[pos + offset])) return null;
        }
        pos += 3;
        if (pos < text.len and (text[pos] == ' ' or text[pos] == '-' or text[pos] == '.')) pos += 1;
        for (0..4) |offset| {
            if (pos + offset >= text.len or !std.ascii.isDigit(text[pos + offset])) return null;
        }
        return pos + 4 - index;
    }

    fn isWord(byte: u8) bool {
        return std.ascii.isAlphanumeric(byte) or byte == '_';
    }

    fn isLocalPart(byte: u8) bool {
        return std.ascii.isAlphanumeric(byte) or byte == '.' or byte == '_' or byte == '%' or byte == '+' or byte == '-';
    }

    fn isDomainPart(byte: u8) bool {
        return std.ascii.isAlphanumeric(byte) or byte == '.' or byte == '-';
    }

    fn allLetters(text: []const u8) bool {
        for (text) |byte| if (!std.ascii.isAlphabetic(byte)) return false;
        return true;
    }
};

pub fn redactJson(allocator: Allocator, value: json.Json) !json.Json {
    return switch (value) {
        .string => |text| .{ .string = try PiiRedactor.redact(allocator, text) },
        .array => |items| blk: {
            var out = std.json.Array.init(allocator);
            for (items.items) |item| try out.append(try redactJson(allocator, item));
            break :blk .{ .array = out };
        },
        .object => |items| blk: {
            var out = std.json.ObjectMap.empty;
            var iterator = items.iterator();
            while (iterator.next()) |entry| {
                const key = try allocator.dupe(u8, entry.key_ptr.*);
                try out.put(allocator, key, try redactJson(allocator, entry.value_ptr.*));
            }
            break :blk .{ .object = out };
        },
        else => json.clone(allocator, value),
    };
}

const pii_redaction_max_depth: usize = 32;
const pii_redaction_max_nodes: usize = 4096;
const pii_redaction_max_string_bytes: usize = 1 << 20;

const RedactionState = struct {
    nodes: usize,
};

pub fn redactJsonBounded(allocator: Allocator, value: json.Json) !json.Json {
    var state = RedactionState{ .nodes = 1 };
    return redactValueBounded(allocator, value, 0, &state);
}

fn redactValueBounded(allocator: Allocator, value: json.Json, depth: usize, state: *RedactionState) !json.Json {
    if (depth > pii_redaction_max_depth) return error.PolicyError;
    if (depth > 0) {
        state.nodes += 1;
        if (state.nodes > pii_redaction_max_nodes) return error.PolicyError;
    }
    return switch (value) {
        .string => |text| blk: {
            if (text.len > pii_redaction_max_string_bytes) return error.PolicyError;
            break :blk .{ .string = try PiiRedactor.redact(allocator, text) };
        },
        .array => |items| blk: {
            var out = std.json.Array.init(allocator);
            for (items.items) |item| {
                try out.append(try redactValueBounded(allocator, item, depth + 1, state));
            }
            break :blk .{ .array = out };
        },
        .object => |items| blk: {
            var out = std.json.ObjectMap.empty;
            var iterator = items.iterator();
            while (iterator.next()) |entry| {
                const key = try allocator.dupe(u8, entry.key_ptr.*);
                try out.put(
                    allocator,
                    key,
                    try redactValueBounded(allocator, entry.value_ptr.*, depth + 1, state),
                );
            }
            break :blk .{ .object = out };
        },
        else => json.clone(allocator, value),
    };
}

pub const StructuredResult = struct {
    output: ?[]u8 = null,
    error_code: ?[]const u8 = null,
};

pub const StructuredOutput = struct {
    schema: json.Json,
    max_repairs: i64 = 0,
    repairer_ctx: ?*anyopaque = null,
    repairer: ?*const fn (ctx: ?*anyopaque, text: []const u8) ?[]const u8 = null,

    pub fn apply(self: StructuredOutput, allocator: Allocator, text: []const u8) !StructuredResult {
        var output = text;
        var attempt: i64 = 0;
        while (attempt <= self.max_repairs) : (attempt += 1) {
            if (extractJson(allocator, output)) |data| {
                if (schema.validate(allocator, self.schema, data) catch null) |errors| {
                    if (errors.len == 0) return .{ .output = try allocator.dupe(u8, output) };
                }
            }
            if (attempt == self.max_repairs and self.repairer == null) break;
            if (self.repairer) |repair| {
                const repaired = repair(self.repairer_ctx, output) orelse break;
                if (std.mem.trim(u8, repaired, " \t\r\n").len == 0) break;
                output = repaired;
            } else break;
        }
        return .{ .error_code = "AGENT_STRUCTURED_OUTPUT" };
    }
};

fn extractJson(allocator: Allocator, text: []const u8) ?json.Json {
    var value = std.mem.trim(u8, text, " \t\r\n");
    if (std.mem.startsWith(u8, value, "```")) {
        if (std.mem.indexOfScalar(u8, value, '\n')) |newline| value = value[newline + 1 ..];
        value = std.mem.trim(u8, std.mem.trimStart(u8, value, "`"), " \t\r\n`");
    }
    const object = std.mem.indexOfScalar(u8, value, '{');
    const array = std.mem.indexOfScalar(u8, value, '[');
    var start: ?usize = null;
    if (object != null and array != null) start = @min(object.?, array.?) else start = object orelse array;
    if (start == null) return null;
    return json.parse(allocator, value[start.?..]) catch null;
}

pub const CallLimit = struct {
    model_limit: i64,
    tool_limit: i64,
    models: i64 = 0,
    tools: i64 = 0,

    pub const Error = error{ AgentModelCallLimit, AgentToolCallLimit };

    pub fn beforeModel(self: *CallLimit) !void {
        self.models += 1;
        if (self.model_limit > 0 and self.models > self.model_limit) return Error.AgentModelCallLimit;
    }

    pub fn beforeTool(self: *CallLimit) !void {
        self.tools += 1;
        if (self.tool_limit > 0 and self.tools > self.tool_limit) return Error.AgentToolCallLimit;
    }
};

pub const ToolSelection = struct {
    selected: []const []const u8,

    pub fn init(selected: []const []const u8) ToolSelection {
        return .{ .selected = selected };
    }

    pub fn filter(self: ToolSelection, allocator: Allocator, tools: []const models.ToolSpec) ![]models.ToolSpec {
        var out = std.array_list.Managed(models.ToolSpec).init(allocator);
        for (tools) |tool| {
            if (self.contains(tool.name)) try out.append(tool);
        }
        return out.toOwnedSlice();
    }

    pub fn reject(self: ToolSelection, name: []const u8) !void {
        if (!self.contains(name)) return error.AgentToolNotSelected;
    }

    fn contains(self: ToolSelection, name: []const u8) bool {
        for (self.selected) |selected| {
            if (std.mem.eql(u8, selected, name)) return true;
        }
        return false;
    }
};

pub const Handler = struct {
    ctx: *anyopaque,
    callFn: *const fn (ctx: *anyopaque, request: models.Request) anyerror!models.Response,

    pub fn call(self: Handler, request: models.Request) !models.Response {
        return self.callFn(self.ctx, request);
    }
};

pub const Fallback = struct {
    next: Handler,
    fallback: Handler,

    pub fn handler(self: *Fallback) Handler {
        return .{ .ctx = self, .callFn = callFn };
    }

    fn callFn(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        const self: *Fallback = @ptrCast(@alignCast(ctx));
        return self.next.call(request) catch return self.fallback.call(request);
    }
};
