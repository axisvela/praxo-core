const std = @import("std");
const json = @import("../json.zig");
const spec = @import("spec.zig");

const Allocator = std.mem.Allocator;

pub const ParseErrorInfo = struct {
    code: []const u8,
    message: []const u8,
};

pub const ParseOutcome = union(enum) {
    ok: json.Json,
    err: ParseErrorInfo,
};

const ParseFailure = error{ParseFailed};
const ParserError = ParseFailure || Allocator.Error;

const Parser = struct {
    allocator: Allocator,
    bytes: []const u8,
    pos: usize = 0,
    fail_code: []const u8 = "CONFIG_JSON_INVALID",
    fail_message: []const u8 = "configuration is not valid JSON",

    fn fail(self: *Parser, code: []const u8, message: []const u8) ParseFailure {
        self.fail_code = code;
        self.fail_message = message;
        return error.ParseFailed;
    }

    fn isSpace(ch: u8) bool {
        return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r';
    }

    fn isDigit(ch: u8) bool {
        return ch >= '0' and ch <= '9';
    }

    fn skipSpace(self: *Parser) void {
        while (self.pos < self.bytes.len and isSpace(self.bytes[self.pos])) self.pos += 1;
    }

    fn parseRoot(self: *Parser) ParserError!json.Json {
        self.skipSpace();
        const value = try self.parseValue(0);
        self.skipSpace();
        if (self.pos != self.bytes.len) {
            return self.fail("CONFIG_JSON_TRAILING", "trailing data after JSON value");
        }
        return value;
    }

    fn parseValue(self: *Parser, depth: usize) ParserError!json.Json {
        if (depth > 128) return self.fail("CONFIG_JSON_INVALID", "maximum nesting depth exceeded");
        self.skipSpace();
        if (self.pos >= self.bytes.len) return self.fail("CONFIG_JSON_INVALID", "unexpected end of input");
        const ch = self.bytes[self.pos];
        if (ch == '{') return self.parseObject(depth + 1);
        if (ch == '[') return self.parseArray(depth + 1);
        if (ch == '"') return .{ .string = try self.parseString() };
        if (ch == 't') {
            try self.parseLiteral("true");
            return .{ .bool = true };
        }
        if (ch == 'f') {
            try self.parseLiteral("false");
            return .{ .bool = false };
        }
        if (ch == 'n') {
            try self.parseLiteral("null");
            return .{ .null = {} };
        }
        if (ch == '-' or isDigit(ch)) return self.parseNumber();
        return self.fail("CONFIG_JSON_INVALID", "unexpected character in JSON input");
    }

    fn parseLiteral(self: *Parser, literal: []const u8) ParserError!void {
        for (literal) |ch| {
            if (self.pos >= self.bytes.len or self.bytes[self.pos] != ch) {
                return self.fail("CONFIG_JSON_INVALID", "invalid literal");
            }
            self.pos += 1;
        }
    }

    fn parseObject(self: *Parser, depth: usize) ParserError!json.Json {
        self.pos += 1;
        var object = std.json.ObjectMap.empty;
        var seen = std.StringHashMap(void).init(self.allocator);
        defer seen.deinit();
        self.skipSpace();
        if (self.pos < self.bytes.len and self.bytes[self.pos] == '}') {
            self.pos += 1;
            return .{ .object = object };
        }
        while (true) {
            self.skipSpace();
            if (self.pos >= self.bytes.len or self.bytes[self.pos] != '"') {
                return self.fail("CONFIG_JSON_INVALID", "object key must be a string");
            }
            const key = try self.parseString();
            if (seen.contains(key)) {
                return self.fail("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON object key");
            }
            try seen.put(key, {});
            self.skipSpace();
            if (self.pos >= self.bytes.len or self.bytes[self.pos] != ':') {
                return self.fail("CONFIG_JSON_INVALID", "expected colon after object key");
            }
            self.pos += 1;
            const value = try self.parseValue(depth);
            try object.put(self.allocator, key, value);
            self.skipSpace();
            if (self.pos >= self.bytes.len) return self.fail("CONFIG_JSON_INVALID", "unterminated object");
            const sep = self.bytes[self.pos];
            self.pos += 1;
            if (sep == '}') return .{ .object = object };
            if (sep != ',') return self.fail("CONFIG_JSON_INVALID", "expected comma or object end");
        }
    }

    fn parseArray(self: *Parser, depth: usize) ParserError!json.Json {
        self.pos += 1;
        var array = std.json.Array.init(self.allocator);
        self.skipSpace();
        if (self.pos < self.bytes.len and self.bytes[self.pos] == ']') {
            self.pos += 1;
            return .{ .array = array };
        }
        while (true) {
            const item = try self.parseValue(depth);
            try array.append(item);
            self.skipSpace();
            if (self.pos >= self.bytes.len) return self.fail("CONFIG_JSON_INVALID", "unterminated array");
            const sep = self.bytes[self.pos];
            self.pos += 1;
            if (sep == ']') return .{ .array = array };
            if (sep != ',') return self.fail("CONFIG_JSON_INVALID", "expected comma or array end");
        }
    }

    fn hex4(self: *Parser) ParserError!u32 {
        if (self.pos + 4 > self.bytes.len) return self.fail("CONFIG_JSON_INVALID", "invalid unicode escape");
        var value: u32 = 0;
        var index: usize = 0;
        while (index < 4) : (index += 1) {
            const ch = self.bytes[self.pos];
            self.pos += 1;
            var digit: u32 = 0;
            if (ch >= '0' and ch <= '9') {
                digit = ch - '0';
            } else if (ch >= 'A' and ch <= 'F') {
                digit = ch - 'A' + 10;
            } else if (ch >= 'a' and ch <= 'f') {
                digit = ch - 'a' + 10;
            } else {
                return self.fail("CONFIG_JSON_INVALID", "invalid unicode escape");
            }
            value = value * 16 + digit;
        }
        return value;
    }

    fn appendUtf8(self: *Parser, out: *std.array_list.Managed(u8), code_in: u32) ParserError!void {
        _ = self;
        const code = code_in;
        if (code <= 0x7F) {
            out.append(@intCast(code)) catch return error.ParseFailed;
        } else if (code <= 0x7FF) {
            out.append(@intCast(0xC0 | (code >> 6))) catch return error.ParseFailed;
            out.append(@intCast(0x80 | (code & 0x3F))) catch return error.ParseFailed;
        } else if (code <= 0xFFFF) {
            out.append(@intCast(0xE0 | (code >> 12))) catch return error.ParseFailed;
            out.append(@intCast(0x80 | ((code >> 6) & 0x3F))) catch return error.ParseFailed;
            out.append(@intCast(0x80 | (code & 0x3F))) catch return error.ParseFailed;
        } else {
            out.append(@intCast(0xF0 | (code >> 18))) catch return error.ParseFailed;
            out.append(@intCast(0x80 | ((code >> 12) & 0x3F))) catch return error.ParseFailed;
            out.append(@intCast(0x80 | ((code >> 6) & 0x3F))) catch return error.ParseFailed;
            out.append(@intCast(0x80 | (code & 0x3F))) catch return error.ParseFailed;
        }
    }

    fn parseString(self: *Parser) ParserError![]const u8 {
        self.pos += 1;
        var out = std.array_list.Managed(u8).init(self.allocator);
        while (self.pos < self.bytes.len) {
            const ch = self.bytes[self.pos];
            self.pos += 1;
            if (ch == '"') return out.toOwnedSlice() catch return error.ParseFailed;
            if (ch == '\\') {
                if (self.pos >= self.bytes.len) return self.fail("CONFIG_JSON_INVALID", "unterminated escape");
                const esc = self.bytes[self.pos];
                self.pos += 1;
                switch (esc) {
                    '"' => out.append('"') catch return error.ParseFailed,
                    '\\' => out.append('\\') catch return error.ParseFailed,
                    '/' => out.append('/') catch return error.ParseFailed,
                    'b' => out.append(0x08) catch return error.ParseFailed,
                    'f' => out.append(0x0c) catch return error.ParseFailed,
                    'n' => out.append('\n') catch return error.ParseFailed,
                    'r' => out.append('\r') catch return error.ParseFailed,
                    't' => out.append('\t') catch return error.ParseFailed,
                    'u' => {
                        var code = try self.hex4();
                        if (code >= 0xD800 and code <= 0xDBFF) {
                            if (self.pos + 2 > self.bytes.len or self.bytes[self.pos] != '\\' or
                                self.bytes[self.pos + 1] != 'u')
                            {
                                return self.fail("CONFIG_JSON_INVALID", "unpaired surrogate");
                            }
                            self.pos += 2;
                            const low = try self.hex4();
                            if (low < 0xDC00 or low > 0xDFFF) {
                                return self.fail("CONFIG_JSON_INVALID", "unpaired surrogate");
                            }
                            code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                        } else if (code >= 0xDC00 and code <= 0xDFFF) {
                            return self.fail("CONFIG_JSON_INVALID", "unpaired surrogate");
                        }
                        try self.appendUtf8(&out, code);
                    },
                    else => return self.fail("CONFIG_JSON_INVALID", "invalid escape sequence"),
                }
                continue;
            }
            if (ch < 0x20) return self.fail("CONFIG_JSON_INVALID", "unescaped control character");
            out.append(ch) catch return error.ParseFailed;
        }
        return self.fail("CONFIG_JSON_INVALID", "unterminated string");
    }

    fn parseNumber(self: *Parser) ParserError!json.Json {
        const start = self.pos;
        if (self.bytes[self.pos] == '-') self.pos += 1;
        if (self.pos >= self.bytes.len) return self.fail("CONFIG_JSON_INVALID", "invalid number");
        if (self.bytes[self.pos] == '0') {
            self.pos += 1;
        } else if (self.bytes[self.pos] >= '1' and self.bytes[self.pos] <= '9') {
            self.pos += 1;
            while (self.pos < self.bytes.len and isDigit(self.bytes[self.pos])) self.pos += 1;
        } else {
            return self.fail("CONFIG_JSON_INVALID", "invalid number");
        }
        var is_float = false;
        if (self.pos < self.bytes.len and self.bytes[self.pos] == '.') {
            is_float = true;
            self.pos += 1;
            if (self.pos >= self.bytes.len or !isDigit(self.bytes[self.pos])) {
                return self.fail("CONFIG_JSON_INVALID", "invalid fraction");
            }
            while (self.pos < self.bytes.len and isDigit(self.bytes[self.pos])) self.pos += 1;
        }
        if (self.pos < self.bytes.len and (self.bytes[self.pos] == 'e' or self.bytes[self.pos] == 'E')) {
            is_float = true;
            self.pos += 1;
            if (self.pos < self.bytes.len and (self.bytes[self.pos] == '+' or self.bytes[self.pos] == '-')) {
                self.pos += 1;
            }
            if (self.pos >= self.bytes.len or !isDigit(self.bytes[self.pos])) {
                return self.fail("CONFIG_JSON_INVALID", "invalid exponent");
            }
            while (self.pos < self.bytes.len and isDigit(self.bytes[self.pos])) self.pos += 1;
        }
        const token = self.bytes[start..self.pos];
        if (!is_float) {
            const integer = std.fmt.parseInt(i64, token, 10) catch {
                return self.fail("CONFIG_JSON_INVALID", "integer exceeds exact JSON range");
            };
            if (integer < -9007199254740991 or integer > 9007199254740991) {
                return self.fail("CONFIG_JSON_INVALID", "integer exceeds exact JSON range");
            }
            return .{ .integer = integer };
        }
        const number = std.fmt.parseFloat(f64, token) catch {
            return self.fail("CONFIG_JSON_INVALID", "non-finite number is not allowed");
        };
        if (!std.math.isFinite(number)) {
            return self.fail("CONFIG_JSON_INVALID", "non-finite number is not allowed");
        }
        return .{ .float = number };
    }
};

pub fn parseStrictAny(allocator: Allocator, bytes: []const u8) ParseOutcome {
    if (bytes.len > spec.MAX_INPUT_BYTES) {
        return .{ .err = .{ .code = "CONFIG_JSON_TOO_LARGE", .message = "configuration exceeds the input limit" } };
    }
    if (!std.unicode.utf8ValidateSlice(bytes)) {
        return .{ .err = .{ .code = "CONFIG_JSON_INVALID_UTF8", .message = "input is not valid UTF-8" } };
    }
    var parser = Parser{ .allocator = allocator, .bytes = bytes };
    const value = parser.parseRoot() catch {
        return .{ .err = .{ .code = parser.fail_code, .message = parser.fail_message } };
    };
    return .{ .ok = value };
}

pub fn parseStrictDocument(allocator: Allocator, bytes: []const u8) ParseOutcome {
    const parsed = parseStrictAny(allocator, bytes);
    const value = switch (parsed) {
        .err => |info| return .{ .err = info },
        .ok => |document| document,
    };
    if (value != .object) {
        return .{ .err = .{ .code = "CONFIG_JSON_NOT_OBJECT", .message = "configuration must be a JSON object" } };
    }
    return .{ .ok = value };
}

pub fn copyJson(allocator: Allocator, value: json.Json) !json.Json {
    return json.clone(allocator, value);
}

pub fn mergeObject(allocator: Allocator, target: *json.Json, patch: json.Json) !void {
    if (target.* != .object or patch != .object) return;
    var iterator = patch.object.iterator();
    while (iterator.next()) |entry| {
        if (entry.value_ptr.* == .object) {
            if (target.object.get(entry.key_ptr.*)) |existing| {
                if (existing == .object) {
                    var child = existing;
                    try mergeObject(allocator, &child, entry.value_ptr.*);
                    try target.object.put(allocator, entry.key_ptr.*, child);
                    continue;
                }
            }
        }
        try target.object.put(allocator, entry.key_ptr.*, try json.clone(allocator, entry.value_ptr.*));
    }
}

pub fn sha256HexBytes(allocator: Allocator, bytes: []const u8) ![]const u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return allocator.dupe(u8, &hex);
}

pub fn replaceBytes(allocator: Allocator, data: []const u8, needle: []const u8, replacement: []const u8) ![]u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    var index: usize = 0;
    while (index < data.len) {
        if (needle.len > 0 and index + needle.len <= data.len and
            std.mem.eql(u8, data[index .. index + needle.len], needle))
        {
            try out.appendSlice(replacement);
            index += needle.len;
        } else {
            try out.append(data[index]);
            index += 1;
        }
    }
    return out.toOwnedSlice();
}
