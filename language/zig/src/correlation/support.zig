const std = @import("std");
const json = @import("../json.zig");

pub const Allocator = std.mem.Allocator;
pub const Json = json.Json;

pub const SpecVersion = "0.5.0";
pub const ProfileName = "execution-correlation";
pub const PropagationVersion = "0.5.0";
pub const PropagationKind = "praxo/correlation";
pub const MCPMetaKey = "praxo.correlation/0.5.0";
pub const ErrorCodeInvalid = "AGENT_CORRELATION_INVALID";
pub const ErrorCodeConflict = "AGENT_CORRELATION_CONFLICT";

pub const MaxSnapshotBytes = 4096;
pub const MaxEnvelopeBytes = 4096;
pub const MaxPropagationLinks = 16;
pub const MaxDomainRefs = 32;
pub const MaxCausalLinks = 16;
pub const MaxRefIdLength = 256;
pub const MaxRefSourceLength = 64;
pub const MaxRefTypeLength = 64;
pub const MaxRefVersionLength = 64;
pub const MaxTracestateBytes = 512;
pub const MaxTracestateMembers = 32;
pub const MaxBaggageMembers = 4;
pub const MaxBaggageBytes = 1024;
pub const MaxPropagationCausalLinks = 8;
pub const MaxWorkerEnvelopeDomainRefs = 8;
pub const MaxIdLength = 128;
pub const MaxSessionIdLength = 128;

pub const Error = error{ CorrelationInvalid, CorrelationConflict };

pub const RefTypes = [_][]const u8{
    "scope", "correlation", "session", "process", "checkpoint", "run",
    "event", "namespace", "registryAgent", "principal", "instance",
    "policyEvaluation", "policyDecision", "approval", "grant",
    "humanDecision", "effect", "receipt", "operation", "twin",
    "assertion", "snapshot", "sandbox", "external",
};

pub const EffectCertainties = [_][]const u8{ "not-started", "proven-no-effect", "committed", "unknown" };
pub const WorldStateKinds = [_][]const u8{ "observed", "reported", "derived", "inferred", "predicted", "simulated" };
pub const WorldBasisStatuses = [_][]const u8{ "ready", "stale", "unknown", "conflicted" };
pub const RealBasisAllowedKinds = [_][]const u8{ "observed", "reported", "derived" };

pub fn contains(values: []const []const u8, target: []const u8) bool {
    for (values) |value| if (std.mem.eql(u8, value, target)) return true;
    return false;
}

pub fn containsStatic(values: anytype, target: []const u8) bool {
    for (values) |value| if (std.mem.eql(u8, value, target)) return true;
    return false;
}

pub fn edgeAllowed(edge: []const u8) ?[]const []const u8 {
    if (std.mem.eql(u8, edge, "triggered-by")) return &.{ "event", "operation", "process" };
    if (std.mem.eql(u8, edge, "retry-of")) return &.{ "run", "operation" };
    if (std.mem.eql(u8, edge, "resume-of")) return &.{ "run", "checkpoint" };
    if (std.mem.eql(u8, edge, "compensates")) return &.{ "effect", "operation" };
    if (std.mem.eql(u8, edge, "authorized-by")) return &.{"policyDecision"};
    if (std.mem.eql(u8, edge, "approved-by")) return &.{"approval"};
    if (std.mem.eql(u8, edge, "human-decided-by")) return &.{"humanDecision"};
    if (std.mem.eql(u8, edge, "evaluated-by")) return &.{"policyEvaluation"};
    if (std.mem.eql(u8, edge, "observes")) return &.{ "effect", "receipt", "assertion" };
    if (std.mem.eql(u8, edge, "links-run")) return &.{"run"};
    return null;
}

pub fn hasControl(text: []const u8) bool {
    for (text) |byte| if (byte < 32 or byte == 127) return true;
    return false;
}

pub fn trimWhitespace(text: []const u8) []const u8 {
    return std.mem.trim(u8, text, " \t\r\n\x0b\x0c");
}

pub fn isObject(value: Json) bool {
    return value == .object;
}

pub fn isString(value: Json) bool {
    return value == .string;
}

pub fn isBool(value: Json) bool {
    return value == .bool;
}

pub fn isArray(value: Json) bool {
    return value == .array;
}

pub fn stringField(value: Json, key: []const u8) []const u8 {
    if (value != .object) return "";
    const item = value.object.get(key) orelse return "";
    if (item != .string) return "";
    return item.string;
}

pub fn hasField(value: Json, key: []const u8) bool {
    return value == .object and value.object.get(key) != null;
}

pub fn matchesSource(value: []const u8) bool {
    if (value.len < 1 or value.len > MaxRefSourceLength) return false;
    const first = value[0];
    if (!(std.ascii.isLower(first) or std.ascii.isDigit(first))) return false;
    for (value[1..]) |byte| {
        if (!(std.ascii.isLower(byte) or std.ascii.isDigit(byte) or byte == '.' or byte == '_' or byte == '-')) return false;
    }
    return true;
}

pub fn matchesRefType(value: []const u8) bool {
    if (value.len < 1 or value.len > MaxRefTypeLength) return false;
    if (!std.ascii.isLower(value[0])) return false;
    for (value[1..]) |byte| {
        if (!(std.ascii.isLower(byte) or std.ascii.isUpper(byte) or std.ascii.isDigit(byte))) return false;
    }
    return true;
}

pub fn matchesId(value: []const u8) bool {
    if (value.len < 1 or value.len > MaxIdLength) return false;
    for (value) |byte| {
        if (!(std.ascii.isLower(byte) or std.ascii.isUpper(byte) or std.ascii.isDigit(byte) or
            byte == '.' or byte == '_' or byte == ':' or byte == '-')) return false;
    }
    return true;
}

pub fn validIdValue(value: Json) ![]const u8 {
    if (!isString(value)) return error.CorrelationInvalid;
    const text = value.string;
    if (text.len == 0 or !std.mem.eql(u8, text, trimWhitespace(text))) return error.CorrelationInvalid;
    if (text.len > MaxIdLength or hasControl(text)) return error.CorrelationInvalid;
    if (!matchesId(text)) return error.CorrelationInvalid;
    return text;
}

pub fn validIdText(text: []const u8) ![]const u8 {
    if (text.len == 0 or !std.mem.eql(u8, text, trimWhitespace(text))) return error.CorrelationInvalid;
    if (text.len > MaxIdLength or hasControl(text)) return error.CorrelationInvalid;
    if (!matchesId(text)) return error.CorrelationInvalid;
    return text;
}

pub fn projectRef(allocator: Allocator, ref: Json) !Json {
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "source", .{ .string = stringField(ref, "source") });
    try out.put(allocator, "type", .{ .string = stringField(ref, "type") });
    try out.put(allocator, "id", .{ .string = stringField(ref, "id") });
    if (hasField(ref, "version")) try out.put(allocator, "version", .{ .string = stringField(ref, "version") });
    return .{ .object = out };
}

pub fn refKeyEqual(left: Json, right: Json) bool {
    if (!std.mem.eql(u8, stringField(left, "source"), stringField(right, "source"))) return false;
    if (!std.mem.eql(u8, stringField(left, "type"), stringField(right, "type"))) return false;
    if (!std.mem.eql(u8, stringField(left, "id"), stringField(right, "id"))) return false;
    const lv = left.object.get("version");
    const rv = right.object.get("version");
    if (lv == null and rv == null) return true;
    if (lv == null or rv == null) return false;
    if (lv.? != .string or rv.? != .string) return false;
    return std.mem.eql(u8, lv.?.string, rv.?.string);
}

pub fn linkKeyEqual(left: Json, right: Json) bool {
    if (!std.mem.eql(u8, stringField(left, "type"), stringField(right, "type"))) return false;
    const lt = left.object.get("target") orelse return false;
    const rt = right.object.get("target") orelse return false;
    return refKeyEqual(lt, rt);
}

fn appendEscaped(out: *std.array_list.Managed(u8), text: []const u8) !void {
    try out.append('"');
    for (text) |byte| {
        switch (byte) {
            '"' => try out.appendSlice("\\\""),
            '\\' => try out.appendSlice("\\\\"),
            8 => try out.appendSlice("\\b"),
            12 => try out.appendSlice("\\f"),
            '\n' => try out.appendSlice("\\n"),
            '\r' => try out.appendSlice("\\r"),
            '\t' => try out.appendSlice("\\t"),
            else => {
                if (byte < 0x20) {
                    var buf: [6]u8 = undefined;
                    const written = try std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{byte});
                    try out.appendSlice(written);
                } else {
                    try out.append(byte);
                }
            },
        }
    }
    try out.append('"');
}

fn lessKey(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

fn canonicalAppend(allocator: Allocator, out: *std.array_list.Managed(u8), value: Json) !void {
    switch (value) {
        .null => try out.appendSlice("null"),
        .bool => |flag| try out.appendSlice(if (flag) "true" else "false"),
        .integer => |number| {
            const text = try std.fmt.allocPrint(allocator, "{d}", .{number});
            try out.appendSlice(text);
        },
        .float => |number| {
            const text = try std.fmt.allocPrint(allocator, "{d}", .{number});
            try out.appendSlice(text);
        },
        .number_string => |text| try out.appendSlice(text),
        .string => |text| try appendEscaped(out, text),
        .array => |items| {
            try out.append('[');
            for (items.items, 0..) |item, index| {
                if (index > 0) try out.append(',');
                try canonicalAppend(allocator, out, item);
            }
            try out.append(']');
        },
        .object => |map| {
            try out.append('{');
            var keys = std.array_list.Managed([]const u8).init(allocator);
            var iterator = map.iterator();
            while (iterator.next()) |entry| try keys.append(entry.key_ptr.*);
            std.mem.sort([]const u8, keys.items, {}, lessKey);
            for (keys.items, 0..) |key, index| {
                if (index > 0) try out.append(',');
                try appendEscaped(out, key);
                try out.append(':');
                try canonicalAppend(allocator, out, map.get(key).?);
            }
            try out.append('}');
        },
    }
}

pub fn canonicalJson(allocator: Allocator, value: Json) ![]u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    try canonicalAppend(allocator, &out, value);
    return out.toOwnedSlice();
}

pub fn byteLen(allocator: Allocator, value: Json) !usize {
    const text = try canonicalJson(allocator, value);
    return text.len;
}
