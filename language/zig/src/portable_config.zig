const std = @import("std");
const json = @import("json.zig");

const Allocator = std.mem.Allocator;

pub const PortableStatus = enum {
    ok,
    invalidJson,
    invalidSchema,
    invalidSemantics,
};

pub const PortableReport = struct {
    code: []const u8 = "",
    path: []const u8 = "",
};

pub const PortableConfig = struct {
    root: json.Json = .{ .null = {} },
    localId: []const u8 = "",
    appName: []const u8 = "",
    appDescription: []const u8 = "",
    modelId: []const u8 = "",
    logLevel: []const u8 = "",
    profileMode: []const u8 = "",
    profileEffort: []const u8 = "",
};

pub const ExtensionKnown = *const fn (identifier: []const u8) bool;

pub const ValidateResult = struct {
    status: PortableStatus,
    report: PortableReport,
};

pub const LoadResult = struct {
    status: PortableStatus,
    config: PortableConfig = .{},
    report: PortableReport = .{},
};

fn isSpace(ch: u8) bool {
    return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r';
}

fn isAlnum(ch: u8) bool {
    return (ch >= '0' and ch <= '9') or (ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z');
}

fn isDigit(ch: u8) bool {
    return ch >= '0' and ch <= '9';
}

fn isHexDigit(ch: u8) bool {
    return isDigit(ch) or (ch >= 'a' and ch <= 'f') or (ch >= 'A' and ch <= 'F');
}

const Scanner = struct {
    allocator: Allocator,
    text: []const u8,
    pos: usize = 0,
    keys: std.array_list.Managed([]const u8),

    fn init(allocator: Allocator, text: []const u8) Scanner {
        return .{
            .allocator = allocator,
            .text = text,
            .keys = std.array_list.Managed([]const u8).init(allocator),
        };
    }

    fn deinit(self: *Scanner) void {
        for (self.keys.items) |key| self.allocator.free(key);
        self.keys.deinit();
    }

    fn skipWhitespace(self: *Scanner) void {
        while (self.pos < self.text.len) {
            const ch = self.text[self.pos];
            if (!isSpace(ch)) break;
            self.pos += 1;
        }
    }

    fn match(self: *Scanner, literal: []const u8) bool {
        if (self.pos + literal.len > self.text.len) return false;
        return std.mem.eql(u8, self.text[self.pos .. self.pos + literal.len], literal);
    }

    fn skipString(self: *Scanner) bool {
        if (self.pos >= self.text.len or self.text[self.pos] != '"') return false;
        self.pos += 1;
        while (self.pos < self.text.len) {
            const ch = self.text[self.pos];
            self.pos += 1;
            if (ch == '"') return true;
            if (ch != '\\') continue;
            if (self.pos >= self.text.len) return false;
            const escape = self.text[self.pos];
            self.pos += 1;
            if (escape == 'u') {
                if (self.pos + 4 > self.text.len) return false;
                for (self.text[self.pos .. self.pos + 4]) |digit| {
                    if (!isHexDigit(digit)) return false;
                }
                self.pos += 4;
            } else if (!(escape == '"' or escape == '\\' or escape == '/' or escape == 'b' or
                escape == 'f' or escape == 'n' or escape == 'r' or escape == 't'))
            {
                return false;
            }
        }
        return false;
    }

    fn readKey(self: *Scanner) ?[]const u8 {
        if (self.pos >= self.text.len or self.text[self.pos] != '"') return null;
        self.pos += 1;
        var buffer = std.array_list.Managed(u8).init(self.allocator);
        while (self.pos < self.text.len) {
            const ch = self.text[self.pos];
            self.pos += 1;
            if (ch == '"') {
                return buffer.toOwnedSlice() catch {
                    buffer.deinit();
                    return null;
                };
            }
            if (ch != '\\') {
                buffer.append(ch) catch {
                    buffer.deinit();
                    return null;
                };
                continue;
            }
            if (self.pos >= self.text.len) {
                buffer.deinit();
                return null;
            }
            const escape = self.text[self.pos];
            self.pos += 1;
            if (escape == 'u') {
                if (self.pos + 4 > self.text.len) {
                    buffer.deinit();
                    return null;
                }
                const hex = self.text[self.pos .. self.pos + 4];
                for (hex) |digit| {
                    if (!isHexDigit(digit)) {
                        buffer.deinit();
                        return null;
                    }
                }
                self.pos += 4;
                buffer.appendSlice(hex) catch {
                    buffer.deinit();
                    return null;
                };
                continue;
            }
            const decoded: u8 = switch (escape) {
                '"' => '"',
                '\\' => '\\',
                '/' => '/',
                'b' => 0x08,
                'f' => 0x0c,
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                else => {
                    buffer.deinit();
                    return null;
                },
            };
            buffer.append(decoded) catch {
                buffer.deinit();
                return null;
            };
        }
        buffer.deinit();
        return null;
    }

    fn freeKeysFrom(self: *Scanner, start: usize) void {
        var index = start;
        while (index < self.keys.items.len) : (index += 1) {
            self.allocator.free(self.keys.items[index]);
        }
        self.keys.shrinkRetainingCapacity(start);
    }

    fn scanObject(self: *Scanner) bool {
        self.pos += 1;
        const start = self.keys.items.len;
        self.skipWhitespace();
        if (self.pos < self.text.len and self.text[self.pos] == '}') {
            self.pos += 1;
            return true;
        }
        while (true) {
            self.skipWhitespace();
            const key = self.readKey() orelse return false;
            for (self.keys.items[start..]) |existing| {
                if (std.mem.eql(u8, existing, key)) {
                    self.allocator.free(key);
                    return false;
                }
            }
            self.keys.append(key) catch {
                self.allocator.free(key);
                return false;
            };
            self.skipWhitespace();
            if (self.pos >= self.text.len or self.text[self.pos] != ':') return false;
            self.pos += 1;
            if (!self.scanValue()) return false;
            self.skipWhitespace();
            if (self.pos >= self.text.len) return false;
            if (self.text[self.pos] == ',') {
                self.pos += 1;
                continue;
            }
            if (self.text[self.pos] == '}') {
                self.pos += 1;
                self.freeKeysFrom(start);
                return true;
            }
            return false;
        }
    }

    fn scanArray(self: *Scanner) bool {
        self.pos += 1;
        self.skipWhitespace();
        if (self.pos < self.text.len and self.text[self.pos] == ']') {
            self.pos += 1;
            return true;
        }
        while (true) {
            if (!self.scanValue()) return false;
            self.skipWhitespace();
            if (self.pos >= self.text.len) return false;
            if (self.text[self.pos] == ',') {
                self.pos += 1;
                continue;
            }
            if (self.text[self.pos] == ']') {
                self.pos += 1;
                return true;
            }
            return false;
        }
    }

    fn scanNumber(self: *Scanner) bool {
        const start = self.pos;
        if (self.text[self.pos] == '-') self.pos += 1;
        while (self.pos < self.text.len and isDigit(self.text[self.pos])) self.pos += 1;
        if (self.pos < self.text.len and self.text[self.pos] == '.') {
            self.pos += 1;
            while (self.pos < self.text.len and isDigit(self.text[self.pos])) self.pos += 1;
        }
        if (self.pos < self.text.len and (self.text[self.pos] == 'e' or self.text[self.pos] == 'E')) {
            self.pos += 1;
            if (self.pos < self.text.len and (self.text[self.pos] == '+' or self.text[self.pos] == '-')) self.pos += 1;
            while (self.pos < self.text.len and isDigit(self.text[self.pos])) self.pos += 1;
        }
        return self.pos > start;
    }

    fn scanValue(self: *Scanner) bool {
        self.skipWhitespace();
        if (self.pos >= self.text.len) return false;
        const ch = self.text[self.pos];
        switch (ch) {
            '"' => return self.skipString(),
            '{' => return self.scanObject(),
            '[' => return self.scanArray(),
            't' => {
                if (!self.match("true")) return false;
                self.pos += 4;
                return true;
            },
            'f' => {
                if (!self.match("false")) return false;
                self.pos += 5;
                return true;
            },
            'n' => {
                if (!self.match("null")) return false;
                self.pos += 4;
                return true;
            },
            else => return self.scanNumber(),
        }
    }
};

fn validUtf8(text: []const u8) bool {
    var index: usize = 0;
    while (index < text.len) {
        const first = text[index];
        if (first < 0x80) {
            index += 1;
            continue;
        }
        var extra: usize = 0;
        var code: u32 = 0;
        if (first & 0xE0 == 0xC0) {
            extra = 1;
            code = @as(u32, first & 0x1F);
        } else if (first & 0xF0 == 0xE0) {
            extra = 2;
            code = @as(u32, first & 0x0F);
        } else if (first & 0xF8 == 0xF0) {
            extra = 3;
            code = @as(u32, first & 0x07);
        } else {
            return false;
        }
        index += 1;
        var step: usize = 0;
        while (step < extra) : (step += 1) {
            if (index >= text.len or (text[index] & 0xC0) != 0x80) return false;
            code = (code << 6) | @as(u32, text[index] & 0x3F);
            index += 1;
        }
        if (extra == 1 and code < 0x80) return false;
        if (extra == 2 and (code < 0x800 or (code >= 0xD800 and code <= 0xDFFF))) return false;
        if (extra == 3 and (code < 0x10000 or code > 0x10FFFF)) return false;
    }
    return true;
}

fn asObject(value: json.Json) ?std.json.ObjectMap {
    return switch (value) {
        .object => |map| map,
        else => null,
    };
}

fn asArray(value: json.Json) ?[]const json.Json {
    return switch (value) {
        .array => |items| items.items,
        else => null,
    };
}

fn getField(value: json.Json, key: []const u8) ?json.Json {
    return switch (value) {
        .object => |map| map.get(key),
        else => null,
    };
}

fn hasField(value: json.Json, key: []const u8) bool {
    return getField(value, key) != null;
}

fn textAt(value: json.Json, key: []const u8) []const u8 {
    const item = getField(value, key) orelse return "";
    return switch (item) {
        .string => |text| text,
        else => "",
    };
}

fn isString(value: json.Json) bool {
    return switch (value) {
        .string => true,
        else => false,
    };
}

fn isBool(value: json.Json) bool {
    return switch (value) {
        .bool => true,
        else => false,
    };
}

fn isObjectValue(value: json.Json) bool {
    return switch (value) {
        .object => true,
        else => false,
    };
}

fn isArrayValue(value: json.Json) bool {
    return switch (value) {
        .array => true,
        else => false,
    };
}

fn isNullValue(value: json.Json) bool {
    return switch (value) {
        .null => true,
        else => false,
    };
}

fn onlyKeys(value: json.Json, allowed: []const []const u8) bool {
    const map = asObject(value) orelse return false;
    var iterator = map.iterator();
    while (iterator.next()) |entry| {
        var found = false;
        for (allowed) |key| {
            if (std.mem.eql(u8, key, entry.key_ptr.*)) {
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn tokenText(text: []const u8) bool {
    if (text.len == 0) return false;
    return !isSpace(text[0]) and !isSpace(text[text.len - 1]);
}

fn identSegment(segment: []const u8) bool {
    if (segment.len == 0) return false;
    for (segment) |ch| {
        if (!isAlnum(ch) and ch != '_') return false;
    }
    return true;
}

fn idText(text: []const u8) bool {
    if (text.len < 3) return false;
    var version: ?usize = null;
    var index: usize = 0;
    while (index + 2 < text.len) : (index += 1) {
        if (text[index] == '.' and text[index + 1] == 'v' and isDigit(text[index + 2])) version = index;
    }
    const version_index = version orelse return false;
    if (version_index == 0) return false;
    const dot = std.mem.indexOfScalar(u8, text, '.') orelse return false;
    if (dot >= version_index) return false;
    var digit_index = version_index + 2;
    while (digit_index < text.len) : (digit_index += 1) {
        if (!isDigit(text[digit_index])) return false;
    }
    var start: usize = 0;
    var cursor: usize = 0;
    while (cursor <= version_index) : (cursor += 1) {
        if (cursor == version_index or text[cursor] == '.') {
            if (!identSegment(text[start..cursor])) return false;
            start = cursor + 1;
        }
    }
    return true;
}

fn modelText(text: []const u8) bool {
    if (text.len == 0 or !isAlnum(text[0])) return false;
    for (text[1..]) |ch| {
        if (!isAlnum(ch) and ch != '.' and ch != '_' and ch != ':' and ch != '/' and ch != '-') return false;
    }
    return true;
}

fn toolText(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |ch| {
        if (!isAlnum(ch) and ch != '_' and ch != '.' and ch != ':' and ch != '-') return false;
    }
    return true;
}

fn enumValue(value: json.Json, allowed: []const []const u8) bool {
    return switch (value) {
        .string => |text| blk: {
            for (allowed) |candidate| {
                if (std.mem.eql(u8, candidate, text)) break :blk true;
            }
            break :blk false;
        },
        else => false,
    };
}

fn schemaFail(report: *PortableReport, path: []const u8) bool {
    report.code = "INVALID_SCHEMA";
    report.path = path;
    return false;
}

fn semanticsFail(report: *PortableReport, path: []const u8) bool {
    report.code = "INVALID_SEMANTICS";
    report.path = path;
    return false;
}

fn schemaApp(root: json.Json, report: *PortableReport) bool {
    const app = getField(root, "app") orelse return schemaFail(report, "app");
    if (!onlyKeys(app, &.{ "name", "description" })) return schemaFail(report, "app");
    if (!tokenText(textAt(app, "name"))) return schemaFail(report, "app.name");
    if (getField(app, "description")) |description| {
        if (!isString(description)) return schemaFail(report, "app.description");
    }
    return true;
}

fn schemaModel(root: json.Json, report: *PortableReport) bool {
    const model = getField(root, "model") orelse return schemaFail(report, "model");
    if (!onlyKeys(model, &.{ "id", "params" })) return schemaFail(report, "model");
    if (!modelText(textAt(model, "id"))) return schemaFail(report, "model.id");
    if (getField(model, "params")) |params| {
        const map = asObject(params) orelse return schemaFail(report, "model.params");
        var iterator = map.iterator();
        while (iterator.next()) |entry| {
            const value = entry.value_ptr.*;
            if (isObjectValue(value) or isArrayValue(value) or isNullValue(value)) {
                return schemaFail(report, "model.params");
            }
        }
    }
    return true;
}

fn schemaTools(root: json.Json, report: *PortableReport) bool {
    const tools_value = getField(root, "tools") orelse return true;
    const tools = asArray(tools_value) orelse return schemaFail(report, "tools");
    for (tools) |tool| {
        if (!onlyKeys(tool, &.{ "name", "description", "inputSchema", "approval" })) {
            return schemaFail(report, "tools");
        }
        if (!toolText(textAt(tool, "name"))) return schemaFail(report, "tools[].name");
        if (getField(tool, "description")) |description| {
            if (!isString(description)) return schemaFail(report, "tools[].description");
        }
        if (getField(tool, "inputSchema")) |schema| {
            if (!isObjectValue(schema) and !isArrayValue(schema) and !isBool(schema)) {
                return schemaFail(report, "tools[].inputSchema");
            }
        }
        if (getField(tool, "approval")) |approval| {
            if (!isObjectValue(approval)) return schemaFail(report, "tools[].approval");
        }
    }
    return true;
}

fn schemaMcp(root: json.Json, report: *PortableReport) bool {
    const servers_value = getField(root, "mcp_servers") orelse return true;
    const servers = asObject(servers_value) orelse return schemaFail(report, "mcp_servers");
    var iterator = servers.iterator();
    while (iterator.next()) |entry| {
        const server = entry.value_ptr.*;
        if (!onlyKeys(server, &.{ "ref", "transport" })) return schemaFail(report, "mcp_servers");
        if (!tokenText(textAt(server, "ref"))) return schemaFail(report, "mcp_servers[].ref");
        if (getField(server, "transport")) |transport| {
            if (!enumValue(transport, &.{ "stdio", "http", "sse" })) {
                return schemaFail(report, "mcp_servers[].transport");
            }
        }
    }
    return true;
}

fn schemaPolicy(root: json.Json, report: *PortableReport) bool {
    const policy_value = getField(root, "policy") orelse return true;
    if (!onlyKeys(policy_value, &.{"file"})) return schemaFail(report, "policy");
    if (getField(policy_value, "file")) |file| {
        if (!isString(file)) return schemaFail(report, "policy.file");
    }
    return true;
}

fn schemaObservability(root: json.Json, report: *PortableReport) bool {
    const observability = getField(root, "observability") orelse return true;
    if (!onlyKeys(observability, &.{"log_level"})) return schemaFail(report, "observability");
    if (getField(observability, "log_level")) |level| {
        if (!enumValue(level, &.{ "debug", "info", "warn", "error" })) {
            return schemaFail(report, "observability.log_level");
        }
    }
    return true;
}

fn schemaProfile(root: json.Json, report: *PortableReport) bool {
    const profile_value = getField(root, "profile") orelse return true;
    if (!onlyKeys(profile_value, &.{ "mode", "effort" })) return schemaFail(report, "profile");
    if (getField(profile_value, "mode")) |mode| {
        if (!enumValue(mode, &.{ "neutral", "react", "reflexion" })) {
            return schemaFail(report, "profile.mode");
        }
    }
    if (getField(profile_value, "effort")) |effort| {
        if (!enumValue(effort, &.{ "low", "medium", "high" })) {
            return schemaFail(report, "profile.effort");
        }
    }
    return true;
}

fn schemaExtensions(root: json.Json, report: *PortableReport) bool {
    const extensions_value = getField(root, "extensions") orelse return true;
    const extensions = asArray(extensions_value) orelse return schemaFail(report, "extensions");
    for (extensions) |extension| {
        if (!onlyKeys(extension, &.{ "id", "required", "config" })) {
            return schemaFail(report, "extensions");
        }
        if (!idText(textAt(extension, "id"))) return schemaFail(report, "extensions[].id");
        if (getField(extension, "required")) |required| {
            if (!isBool(required)) return schemaFail(report, "extensions[].required");
        }
    }
    return true;
}

fn schemaRoot(root: json.Json, report: *PortableReport) bool {
    if (!onlyKeys(root, &.{ "localId", "core_config_version", "app", "model", "tools", "policy", "mcp_servers", "observability", "extensions", "profile" })) {
        return schemaFail(report, "config");
    }
    if (!tokenText(textAt(root, "localId"))) return schemaFail(report, "localId");
    if (!std.mem.eql(u8, textAt(root, "core_config_version"), "1.0")) {
        return schemaFail(report, "core_config_version");
    }
    if (!schemaApp(root, report)) return false;
    if (!schemaModel(root, report)) return false;
    if (!schemaTools(root, report)) return false;
    if (!schemaMcp(root, report)) return false;
    if (!schemaPolicy(root, report)) return false;
    if (!schemaObservability(root, report)) return false;
    if (!schemaProfile(root, report)) return false;
    return schemaExtensions(root, report);
}

fn semanticsTools(root: json.Json, report: *PortableReport) bool {
    const tools_value = getField(root, "tools") orelse return true;
    const tools = asArray(tools_value) orelse return true;
    for (tools, 0..) |tool, index| {
        for (tools[0..index]) |prior| {
            if (std.mem.eql(u8, textAt(prior, "name"), textAt(tool, "name"))) {
                return schemaFail(report, "tools[].name");
            }
        }
    }
    return true;
}

fn semanticsIdentity(root: json.Json, report: *PortableReport) bool {
    if (getField(root, "app")) |app| {
        if (std.mem.eql(u8, textAt(app, "name"), textAt(root, "localId"))) {
            return semanticsFail(report, "app.name");
        }
    }
    return true;
}

fn semanticsExtensions(root: json.Json, known: ?ExtensionKnown, report: *PortableReport) bool {
    const extensions_value = getField(root, "extensions") orelse return true;
    const extensions = asArray(extensions_value) orelse return true;
    for (extensions, 0..) |extension, index| {
        const identifier = textAt(extension, "id");
        for (extensions[0..index]) |prior| {
            if (std.mem.eql(u8, textAt(prior, "id"), identifier)) {
                return semanticsFail(report, "extensions[].id");
            }
        }
        const required = blk: {
            if (getField(extension, "required")) |value| {
                break :blk switch (value) {
                    .bool => |flag| flag,
                    else => true,
                };
            }
            break :blk true;
        };
        if (required) {
            const accepted = if (known) |handler| handler(identifier) else false;
            if (!accepted) return semanticsFail(report, "extensions[].id");
        }
    }
    return true;
}

fn jsonFailure() ValidateResult {
    return .{
        .status = .invalidJson,
        .report = .{ .code = "INVALID_JSON", .path = "config" },
    };
}

pub fn validate(allocator: Allocator, text: []const u8, known: ?ExtensionKnown) ValidateResult {
    if (!validUtf8(text)) return jsonFailure();
    var scanner = Scanner.init(allocator, text);
    defer scanner.deinit();
    if (!scanner.scanValue()) return jsonFailure();
    scanner.skipWhitespace();
    if (scanner.pos != text.len) return jsonFailure();
    const root = json.parse(allocator, text) catch return jsonFailure();
    var report = PortableReport{};
    if (!schemaRoot(root, &report)) return .{ .status = .invalidSchema, .report = report };
    if (!semanticsTools(root, &report)) return .{ .status = .invalidSchema, .report = report };
    if (!semanticsIdentity(root, &report)) return .{ .status = .invalidSemantics, .report = report };
    if (!semanticsExtensions(root, known, &report)) return .{ .status = .invalidSemantics, .report = report };
    return .{ .status = .ok, .report = report };
}

pub fn load(allocator: Allocator, text: []const u8, known: ?ExtensionKnown) LoadResult {
    const checked = validate(allocator, text, known);
    if (checked.status != .ok) return .{ .status = checked.status, .report = checked.report };
    const root = json.parse(allocator, text) catch return .{ .status = .invalidJson, .report = checked.report };
    const null_value = json.Json{ .null = {} };
    const app = getField(root, "app") orelse null_value;
    const model = getField(root, "model") orelse null_value;
    const observability = getField(root, "observability") orelse null_value;
    const profile = getField(root, "profile") orelse null_value;
    return .{
        .status = .ok,
        .report = checked.report,
        .config = .{
            .root = root,
            .localId = textAt(root, "localId"),
            .appName = textAt(app, "name"),
            .appDescription = textAt(app, "description"),
            .modelId = textAt(model, "id"),
            .logLevel = textAt(observability, "log_level"),
            .profileMode = textAt(profile, "mode"),
            .profileEffort = textAt(profile, "effort"),
        },
    };
}

pub fn allowsTool(config: PortableConfig, name: []const u8) bool {
    const tools_value = getField(config.root, "tools") orelse return false;
    const tools = asArray(tools_value) orelse return false;
    for (tools) |tool| {
        if (std.mem.eql(u8, textAt(tool, "name"), name)) return true;
    }
    return false;
}
