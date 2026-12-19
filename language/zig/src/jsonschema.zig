const std = @import("std");
const json = @import("json.zig");

pub const ValidationError = struct {
    path: []const u8,
    message: []const u8,
};

const Allocator = std.mem.Allocator;

fn add(errors: *std.array_list.Managed(ValidationError), path: []const u8, message: []const u8) !void {
    try errors.append(.{ .path = path, .message = message });
}

const PatternError = error{InvalidPattern};

const PatternToken = struct {
    kind: enum { character, any, class, start, end },
    value: u8 = 0,
    allowed: [256]bool = std.mem.zeroes([256]bool),
    negate: bool = false,
    minimum: usize = 1,
    maximum: usize = 1,
};

fn setRange(token: *PatternToken, low: usize, high: usize) void {
    var index = low;
    while (index <= high and index < 256) : (index += 1) {
        token.allowed[index] = true;
    }
}

fn parseEscape(
    pattern: []const u8,
    index: *usize,
    token: *PatternToken,
) PatternError!void {
    if (index.* >= pattern.len) return PatternError.InvalidPattern;
    const escaped = pattern[index.*];
    index.* += 1;
    switch (escaped) {
        'd', 'D' => {
            token.kind = .class;
            if (escaped == 'D') token.negate = !token.negate;
            setRange(token, '0', '9');
        },
        'w', 'W' => {
            token.kind = .class;
            if (escaped == 'W') token.negate = !token.negate;
            setRange(token, 'a', 'z');
            setRange(token, 'A', 'Z');
            setRange(token, '0', '9');
            setRange(token, '_', '_');
        },
        's', 'S' => {
            token.kind = .class;
            if (escaped == 'S') token.negate = !token.negate;
            setRange(token, ' ', ' ');
            setRange(token, '\t', '\r');
        },
        'n' => {
            token.kind = .character;
            token.value = '\n';
        },
        'r' => {
            token.kind = .character;
            token.value = '\r';
        },
        't' => {
            token.kind = .character;
            token.value = '\t';
        },
        'f' => {
            token.kind = .character;
            token.value = '\x0c';
        },
        '1'...'9' => return PatternError.InvalidPattern,
        else => {
            token.kind = .character;
            token.value = escaped;
        },
    }
}

fn parsePattern(
    allocator: Allocator,
    pattern: []const u8,
) ![]PatternToken {
    const tokens = try allocator.alloc(PatternToken, pattern.len + 1);
    var count: usize = 0;
    var index: usize = 0;
    while (index < pattern.len) {
        var token = PatternToken{ .kind = .character };
        const byte = pattern[index];
        var atom = true;
        switch (byte) {
            '^' => {
                token.kind = .start;
                atom = false;
                index += 1;
            },
            '$' => {
                token.kind = .end;
                atom = false;
                index += 1;
            },
            '.' => {
                token.kind = .any;
                index += 1;
            },
            '\\' => {
                index += 1;
                try parseEscape(pattern, &index, &token);
            },
            '[' => {
                token.kind = .class;
                index += 1;
                if (index < pattern.len and pattern[index] == '^') {
                    token.negate = true;
                    index += 1;
                }
                var first = true;
                while (index < pattern.len and (pattern[index] != ']' or first)) {
                    first = false;
                    var low: usize = 0;
                    if (pattern[index] == '\\') {
                        index += 1;
                        var escaped = PatternToken{ .kind = .character };
                        try parseEscape(pattern, &index, &escaped);
                        if (escaped.kind == .class) {
                            var code: usize = 0;
                            while (code < 256) : (code += 1) {
                                if (escaped.allowed[code]) token.allowed[code] = true;
                            }
                            if (escaped.negate) token.negate = !token.negate;
                        } else {
                            low = escaped.value;
                        }
                    } else {
                        low = pattern[index];
                        index += 1;
                    }
                    if (low == 0 and index > 0 and pattern[index - 1] == '\\') continue;
                    if (index + 1 < pattern.len and pattern[index] == '-' and pattern[index + 1] != ']') {
                        index += 1;
                        var high: usize = pattern[index];
                        if (pattern[index] == '\\') {
                            index += 1;
                            var escaped = PatternToken{ .kind = .character };
                            try parseEscape(pattern, &index, &escaped);
                            if (escaped.kind != .character) return PatternError.InvalidPattern;
                            high = escaped.value;
                        } else {
                            index += 1;
                        }
                        if (high < low or high >= 256) return PatternError.InvalidPattern;
                        setRange(&token, low, high);
                    } else {
                        if (low >= 256) return PatternError.InvalidPattern;
                        setRange(&token, low, low);
                    }
                }
                if (index >= pattern.len or pattern[index] != ']') {
                    return PatternError.InvalidPattern;
                }
                index += 1;
            },
            '(', ')', '|', '{', '}', '*', '+', '?' => return PatternError.InvalidPattern,
            else => {
                token.kind = .character;
                token.value = byte;
                index += 1;
            },
        }
        if (atom and index < pattern.len) {
            switch (pattern[index]) {
                '*' => {
                    token.minimum = 0;
                    token.maximum = 1000000;
                    index += 1;
                    if (index < pattern.len and pattern[index] == '?') index += 1;
                },
                '+' => {
                    token.minimum = 1;
                    token.maximum = 1000000;
                    index += 1;
                    if (index < pattern.len and pattern[index] == '?') index += 1;
                },
                '?' => {
                    token.minimum = 0;
                    token.maximum = 1;
                    index += 1;
                    if (index < pattern.len and pattern[index] == '?') index += 1;
                },
                '{' => {
                    index += 1;
                    var minimum: usize = 0;
                    var digits: usize = 0;
                    while (index < pattern.len and pattern[index] >= '0' and pattern[index] <= '9') {
                        minimum = minimum * 10 + (pattern[index] - '0');
                        index += 1;
                        digits += 1;
                        if (digits > 6) return PatternError.InvalidPattern;
                    }
                    if (digits == 0) return PatternError.InvalidPattern;
                    var maximum = minimum;
                    if (index < pattern.len and pattern[index] == ',') {
                        index += 1;
                        if (index < pattern.len and pattern[index] == '}') {
                            maximum = 1000000;
                        } else {
                            maximum = 0;
                            digits = 0;
                            while (index < pattern.len and pattern[index] >= '0' and pattern[index] <= '9') {
                                maximum = maximum * 10 + (pattern[index] - '0');
                                index += 1;
                                digits += 1;
                                if (digits > 6) return PatternError.InvalidPattern;
                            }
                            if (digits == 0) return PatternError.InvalidPattern;
                        }
                    }
                    if (index >= pattern.len or pattern[index] != '}' or maximum < minimum) {
                        return PatternError.InvalidPattern;
                    }
                    index += 1;
                    if (index < pattern.len and pattern[index] == '?') index += 1;
                    token.minimum = minimum;
                    token.maximum = maximum;
                },
                else => {},
            }
            if (index < pattern.len and (pattern[index] == '*' or pattern[index] == '+' or pattern[index] == '?')) {
                return PatternError.InvalidPattern;
            }
        }
        tokens[count] = token;
        count += 1;
    }
    return tokens[0..count];
}

fn tokenMatches(token: PatternToken, byte: u8) bool {
    return switch (token.kind) {
        .any => byte != '\n',
        .character => byte == token.value,
        .class => token.negate != token.allowed[byte],
        else => false,
    };
}

fn matchTokens(
    tokens: []const PatternToken,
    token_index: usize,
    text: []const u8,
    position: usize,
) bool {
    if (token_index >= tokens.len) return true;
    const token = tokens[token_index];
    if (token.kind == .start) {
        return position == 0 and matchTokens(tokens, token_index + 1, text, position);
    }
    if (token.kind == .end) {
        return position == text.len and matchTokens(tokens, token_index + 1, text, position);
    }
    var available: usize = 0;
    while (position + available < text.len and available < token.maximum and tokenMatches(token, text[position + available])) {
        available += 1;
    }
    if (available < token.minimum) return false;
    var take = available + 1;
    while (take > 0) {
        take -= 1;
        if (take >= token.minimum and matchTokens(tokens, token_index + 1, text, position + take)) {
            return true;
        }
    }
    return false;
}

fn matchPattern(allocator: Allocator, pattern: []const u8, text: []const u8) !bool {
    const tokens = parsePattern(allocator, pattern) catch |failure| switch (failure) {
        PatternError.InvalidPattern => return false,
        else => return failure,
    };
    if (tokens.len == 0) return true;
    var start: usize = 0;
    const end = if (tokens[0].kind == .start) 0 else text.len;
    while (start <= end) : (start += 1) {
        if (matchTokens(tokens, 0, text, start)) return true;
        if (tokens[0].kind == .start) break;
    }
    return false;
}

fn checkEnum(schema: json.Json, data: json.Json, path: []const u8, errors: *std.array_list.Managed(ValidationError)) !void {
    const values = json.get(schema, "enum") orelse return;
    if (values != .array or values.array.items.len == 0) return;
    for (values.array.items) |value| {
        if (json.equals(value, data)) return;
    }
    try add(errors, path, "value not in enum");
}

fn visit(allocator: Allocator, schema: json.Json, data: json.Json, path: []const u8, errors: *std.array_list.Managed(ValidationError)) !void {
    if (schema != .object) return;
    const kind = json.string(schema, "type") orelse "";
    if (data == .null) {
        if (kind.len > 0) {
            const message = try std.fmt.allocPrint(allocator, "expected {s}, got null", .{kind});
            try add(errors, path, message);
        } else {
            try checkEnum(schema, data, path, errors);
        }
        return;
    }
    if (std.mem.eql(u8, kind, "object")) {
        if (data != .object) {
            try add(errors, path, "expected object");
            return;
        }
        const required = json.get(schema, "required");
        if (required) |required_value| {
            if (required_value == .array) {
                for (required_value.array.items) |item| {
                    const name = switch (item) {
                        .string => |text| text,
                        else => continue,
                    };
                    if (json.get(data, name) == null) {
                        const child_path = try std.fmt.allocPrint(allocator, "{s}.{s}", .{ path, name });
                        try add(errors, child_path, "required field missing");
                    }
                }
            }
        }
        const properties = json.get(schema, "properties");
        if (properties) |properties_value| {
            if (properties_value == .object) {
                var iterator = properties_value.object.iterator();
                while (iterator.next()) |entry| {
                    if (json.get(data, entry.key_ptr.*)) |value| {
                        const child_path = try std.fmt.allocPrint(allocator, "{s}.{s}", .{ path, entry.key_ptr.* });
                        try visit(allocator, entry.value_ptr.*, value, child_path, errors);
                    }
                }
            }
        }
        try checkEnum(schema, data, path, errors);
        return;
    }
    if (std.mem.eql(u8, kind, "array")) {
        if (data != .array) {
            try add(errors, path, "expected array");
            return;
        }
        if (json.get(schema, "items")) |items| {
            for (data.array.items, 0..) |value, index| {
                const child_path = try std.fmt.allocPrint(allocator, "{s}[{d}]", .{ path, index });
                try visit(allocator, items, value, child_path, errors);
            }
        }
        try checkEnum(schema, data, path, errors);
        return;
    }
    if (std.mem.eql(u8, kind, "string")) {
        const text = switch (data) {
            .string => |value| value,
            else => {
                try add(errors, path, "expected string");
                return;
            },
        };
        const length = json.utf8Length(text);
        const min = json.integer(schema, "minLength", 0);
        const max = json.integer(schema, "maxLength", 0);
        if (min > 0 and length < @as(usize, @intCast(min))) {
            const message = try std.fmt.allocPrint(allocator, "min length {d}, got {d}", .{ min, length });
            try add(errors, path, message);
        }
        if (max > 0 and length > @as(usize, @intCast(max))) {
            const message = try std.fmt.allocPrint(allocator, "max length {d}, got {d}", .{ max, length });
            try add(errors, path, message);
        }
        if (json.string(schema, "pattern")) |pattern| {
            if (!try matchPattern(allocator, pattern, text)) {
                const message = try std.fmt.allocPrint(allocator, "pattern '{s}' not matched", .{pattern});
                try add(errors, path, message);
            }
        }
        try checkEnum(schema, data, path, errors);
        return;
    }
    if (std.mem.eql(u8, kind, "number") or std.mem.eql(u8, kind, "integer")) {
        const number: f64 = switch (data) {
            .integer => |value| @floatFromInt(value),
            .float => |value| value,
            else => {
                try add(errors, path, "expected number");
                return;
            },
        };
        if (std.mem.eql(u8, kind, "integer") and @floor(number) != number) {
            const message = try std.fmt.allocPrint(allocator, "expected integer, got {d}", .{number});
            try add(errors, path, message);
            return;
        }
        try checkEnum(schema, data, path, errors);
        if (json.get(schema, "minimum")) |minimum| {
            const value: f64 = switch (minimum) {
                .integer => |inner| @floatFromInt(inner),
                .float => |inner| inner,
                else => 0,
            };
            if (value != 0 and number < value) try add(errors, path, "value below minimum");
        }
        if (json.get(schema, "maximum")) |maximum| {
            const value: f64 = switch (maximum) {
                .integer => |inner| @floatFromInt(inner),
                .float => |inner| inner,
                else => 0,
            };
            if (value != 0 and number > value) try add(errors, path, "value above maximum");
        }
        return;
    }
    if (std.mem.eql(u8, kind, "boolean")) {
        if (data != .bool) {
            try add(errors, path, "expected boolean");
            return;
        }
        try checkEnum(schema, data, path, errors);
        return;
    }
    if (kind.len == 0) try checkEnum(schema, data, path, errors);
}

pub fn validate(allocator: Allocator, schema: json.Json, data: json.Json) ![]ValidationError {
    var errors = std.array_list.Managed(ValidationError).init(allocator);
    try visit(allocator, schema, data, "$", &errors);
    return errors.toOwnedSlice();
}

test "zig jsonschema" {
    const allocator = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const schema = try json.parse(arena.allocator(), "{\"type\":\"object\",\"properties\":{\"name\":{\"type\":\"string\"}},\"required\":[\"name\"]}");
    const errors = try validate(arena.allocator(), schema, try json.parse(arena.allocator(), "{}"));
    try std.testing.expectEqual(@as(usize, 1), errors.len);
    const untyped = try json.parse(arena.allocator(), "{\"enum\":[\"a\",null,{\"x\":1},[1]]}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), untyped, try json.parse(arena.allocator(), "\"a\""))).len);
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), untyped, try json.parse(arena.allocator(), "null"))).len);
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), untyped, try json.parse(arena.allocator(), "{\"x\":1.0}"))).len);
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), untyped, try json.parse(arena.allocator(), "[1.0]"))).len);
    try std.testing.expectEqual(@as(usize, 1), (try validate(arena.allocator(), untyped, try json.parse(arena.allocator(), "\"b\""))).len);
    const empty_enum = try json.parse(arena.allocator(), "{\"enum\":[]}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), empty_enum, try json.parse(arena.allocator(), "\"b\""))).len);
    const number_enum = try json.parse(arena.allocator(), "{\"type\":\"number\",\"enum\":[1]}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), number_enum, try json.parse(arena.allocator(), "1.0"))).len);
    try std.testing.expectEqual(@as(usize, 1), (try validate(arena.allocator(), number_enum, try json.parse(arena.allocator(), "true"))).len);
    const object_enum = try json.parse(arena.allocator(), "{\"type\":\"object\",\"enum\":[{\"x\":1}]}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), object_enum, try json.parse(arena.allocator(), "{\"x\":1.0}"))).len);
    const digit = try json.parse(arena.allocator(), "{\"type\":\"string\",\"pattern\":\"^\\\\d+$\"}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), digit, try json.parse(arena.allocator(), "\"123\""))).len);
    try std.testing.expectEqual(@as(usize, 1), (try validate(arena.allocator(), digit, try json.parse(arena.allocator(), "\"abc\""))).len);
    const class_schema = try json.parse(arena.allocator(), "{\"type\":\"string\",\"pattern\":\"^[a-z]+[0-9]?$\"}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), class_schema, try json.parse(arena.allocator(), "\"abc2\""))).len);
    const search_schema = try json.parse(arena.allocator(), "{\"type\":\"string\",\"pattern\":\"a\"}");
    try std.testing.expectEqual(@as(usize, 0), (try validate(arena.allocator(), search_schema, try json.parse(arena.allocator(), "\"ba\""))).len);
    const invalid = try json.parse(arena.allocator(), "{\"type\":\"string\",\"pattern\":\"(\"}");
    try std.testing.expectEqual(@as(usize, 1), (try validate(arena.allocator(), invalid, try json.parse(arena.allocator(), "\"a\""))).len);
}
