const std = @import("std");
const json = @import("../json.zig");
const support = @import("support.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Json = support.Json;

pub const TraceStateMember = struct { key: []const u8, value: []const u8 };

fn isLowerHex(byte: u8) bool {
    return std.ascii.isDigit(byte) or (byte >= 'a' and byte <= 'f');
}

fn zeroHex(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |byte| if (byte != '0') return false;
    return true;
}

pub fn validateTraceParent(allocator: Allocator, value: Json) !Json {
    if (value != .string) return error.CorrelationInvalid;
    const text = value.string;
    if (text.len > 55) return error.CorrelationInvalid;
    if (text.len != 55 or text[2] != '-' or text[35] != '-' or text[52] != '-') return error.CorrelationInvalid;
    if (text[0] != '0' or text[1] != '0') return error.CorrelationInvalid;
    const traceId = text[3..35];
    const spanId = text[36..52];
    const flags = text[53..55];
    for (traceId) |byte| if (!isLowerHex(byte)) return error.CorrelationInvalid;
    for (spanId) |byte| if (!isLowerHex(byte)) return error.CorrelationInvalid;
    for (flags) |byte| if (!isLowerHex(byte)) return error.CorrelationInvalid;
    if (zeroHex(traceId) or zeroHex(spanId)) return error.CorrelationInvalid;
    var flagValue: u8 = 0;
    for (flags) |byte| {
        flagValue <<= 4;
        if (std.ascii.isDigit(byte)) {
            flagValue += byte - '0';
        } else {
            flagValue += byte - 'a' + 10;
        }
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "version", .{ .string = "00" });
    try out.put(allocator, "traceId", .{ .string = traceId });
    try out.put(allocator, "spanId", .{ .string = spanId });
    try out.put(allocator, "flags", .{ .string = flags });
    try out.put(allocator, "sampled", .{ .bool = (flagValue & 1) == 1 });
    return .{ .object = out };
}

pub fn formatTraceParent(allocator: Allocator, traceIdValue: ?Json, spanIdValue: ?Json, flagsValue: Json) ![]u8 {
    const traceId = if (traceIdValue) |value| if (value != .null and value == .string) value.string else return error.CorrelationInvalid else return error.CorrelationInvalid;
    if (traceId.len != 32 or zeroHex(traceId)) return error.CorrelationInvalid;
    for (traceId) |byte| if (!isLowerHex(byte)) return error.CorrelationInvalid;
    const spanId = if (spanIdValue) |value| if (value != .null and value == .string) value.string else return error.CorrelationInvalid else return error.CorrelationInvalid;
    if (spanId.len != 16 or zeroHex(spanId)) return error.CorrelationInvalid;
    for (spanId) |byte| if (!isLowerHex(byte)) return error.CorrelationInvalid;
    if (flagsValue != .string) return error.CorrelationInvalid;
    const flags = flagsValue.string;
    if (flags.len != 2) return error.CorrelationInvalid;
    for (flags) |byte| if (!isLowerHex(byte)) return error.CorrelationInvalid;
    const result = try std.fmt.allocPrint(allocator, "00-{s}-{s}-{s}", .{ traceId, spanId, flags });
    _ = try validateTraceParent(allocator, .{ .string = result });
    return result;
}

fn validTraceStateKey(key: []const u8) bool {
    if (key.len == 0) return false;
    if (std.mem.indexOfScalar(u8, key, '@')) |at| {
        if (at == 0 or at == key.len - 1) return false;
        const tenant = key[0..at];
        const system = key[at + 1..];
        if (system.len < 1 or system.len > 256) return false;
        for (tenant, 0..) |byte, index| {
            if (index == 0) {
                if (!(std.ascii.isLower(byte) or std.ascii.isDigit(byte))) return false;
            } else if (!(std.ascii.isLower(byte) or std.ascii.isDigit(byte) or byte == '_' or byte == '-')) return false;
        }
        if (!std.ascii.isLower(system[0])) return false;
        for (system[1..]) |byte| {
            if (!(std.ascii.isLower(byte) or std.ascii.isDigit(byte) or byte == '_' or byte == '*' or byte == '-')) return false;
        }
        return true;
    }
    if (key.len > 256) return false;
    if (!std.ascii.isLower(key[0])) return false;
    for (key[1..]) |byte| {
        if (!(std.ascii.isLower(byte) or std.ascii.isDigit(byte) or byte == '_' or byte == '*' or
            byte == '/' or byte == ':' or byte == '-')) return false;
    }
    return true;
}

fn validTraceStateValue(value: []const u8) bool {
    if (value.len == 0 or value[0] == ' ' or value[value.len - 1] == ' ') return false;
    for (value) |byte| {
        if (!((byte >= 0x20 and byte <= 0x2b) or (byte >= 0x2d and byte <= 0x3c) or
            (byte >= 0x3e and byte <= 0x7e))) return false;
    }
    return true;
}

pub fn parseTraceState(allocator: Allocator, value: Json) ![]TraceStateMember {
    if (value == .null) return &.{};
    if (value != .string) return error.CorrelationInvalid;
    const text = value.string;
    if (support.hasControl(text)) return error.CorrelationInvalid;
    if (text.len > support.MaxTracestateBytes) return error.CorrelationInvalid;
    if (support.trimWhitespace(text).len == 0) return error.CorrelationInvalid;
    var members = std.array_list.Managed(TraceStateMember).init(allocator);
    var iterator = std.mem.splitScalar(u8, text, ',');
    while (iterator.next()) |rawMember| {
        if (members.items.len >= support.MaxTracestateMembers) return error.CorrelationInvalid;
        const item = support.trimWhitespace(rawMember);
        const eq = std.mem.indexOfScalar(u8, item, '=') orelse return error.CorrelationInvalid;
        const key = item[0..eq];
        const val = item[eq + 1 ..];
        if (!validTraceStateKey(key)) return error.CorrelationInvalid;
        for (members.items) |existing| {
            if (std.mem.eql(u8, existing.key, key)) return error.CorrelationInvalid;
        }
        if (!validTraceStateValue(val)) return error.CorrelationInvalid;
        try members.append(.{ .key = key, .value = val });
    }
    return members.items;
}

fn parseTraceStateJson(allocator: Allocator, value: Json) !Json {
    const parsed = try parseTraceState(allocator, value);
    var array = std.json.Array.init(allocator);
    for (parsed) |item| {
        var entry = std.json.ObjectMap.empty;
        try entry.put(allocator, "key", .{ .string = item.key });
        try entry.put(allocator, "value", .{ .string = item.value });
        try array.append(.{ .object = entry });
    }
    return .{ .array = array };
}

fn formatTraceState(allocator: Allocator, members: []const TraceStateMember) ![]u8 {
    var out = std.array_list.Managed(u8).init(allocator);
    for (members, 0..) |item, index| {
        if (index > 0) try out.append(',');
        try out.appendSlice(item.key);
        try out.append('=');
        try out.appendSlice(item.value);
    }
    return out.toOwnedSlice();
}

pub fn encodeObservation(allocator: Allocator, traceId: ?Json, spanId: ?Json, flags: ?Json, traceState: ?Json, traceParent: ?Json) !Json {
    var traceIdValue = traceId;
    var spanIdValue = spanId;
    var flagsValue: Json = if (flags) |value| value else .{ .string = "01" };
    if (traceParent) |parentValue| {
        if (parentValue != .null) {
            const parsed = try validateTraceParent(allocator, parentValue);
            const hasTrace = if (traceId) |v| v != .null else false;
            const hasSpan = if (spanId) |v| v != .null else false;
            if (hasTrace or hasSpan) return error.CorrelationInvalid;
            traceIdValue = parsed.object.get("traceId").?;
            spanIdValue = parsed.object.get("spanId").?;
            flagsValue = parsed.object.get("flags").?;
        }
    }
    const traceParentText = try formatTraceParent(allocator, traceIdValue, spanIdValue, flagsValue);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "traceparent", .{ .string = traceParentText });
    if (traceState) |state| {
        if (state != .null) {
            const parsed = try parseTraceState(allocator, state);
            if (parsed.len > 0) try out.put(allocator, "tracestate", .{ .string = try formatTraceState(allocator, parsed) });
        }
    }
    return .{ .object = out };
}

pub fn decodeObservation(allocator: Allocator, headers: Json) !Json {
    if (headers != .object) return error.CorrelationInvalid;
    var lowered = std.json.ObjectMap.empty;
    var iterator = headers.object.iterator();
    while (iterator.next()) |entry| {
        const value = entry.value_ptr.*;
        if (value != .string) return error.CorrelationInvalid;
        if (support.hasControl(value.string)) return error.CorrelationInvalid;
        const key = try allocator.dupe(u8, entry.key_ptr.*);
        for (key) |*byte| byte.* = std.ascii.toLower(byte.*);
        try lowered.put(allocator, key, value);
    }
    const traceParentValue = lowered.get("traceparent") orelse return error.CorrelationInvalid;
    const parsed = try validateTraceParent(allocator, traceParentValue);
    var normalizedState: Json = .{ .null = {} };
    if (lowered.get("tracestate")) |stateValue| {
        const parsedState = try parseTraceState(allocator, stateValue);
        if (parsedState.len > 0) normalizedState = .{ .string = try formatTraceState(allocator, parsedState) };
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "traceId", parsed.object.get("traceId").?);
    try out.put(allocator, "spanId", parsed.object.get("spanId").?);
    try out.put(allocator, "flags", parsed.object.get("flags").?);
    try out.put(allocator, "sampled", parsed.object.get("sampled").?);
    try out.put(allocator, "tracestate", normalizedState);
    return .{ .object = out };
}

pub fn encodeEnvelope(allocator: Allocator, snapshot: Json) !Json {
    const validated = try types.validateSnapshot(allocator, snapshot, false);
    const runIdValue = validated.object.get("runId") orelse return error.CorrelationInvalid;
    const rootRunIdValue = validated.object.get("rootRunId") orelse return error.CorrelationInvalid;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "kind", .{ .string = support.PropagationKind });
    try out.put(allocator, "version", .{ .string = support.PropagationVersion });
    try out.put(allocator, "runId", runIdValue);
    try out.put(allocator, "rootRunId", rootRunIdValue);
    if (validated.object.get("sessionId")) |item| try out.put(allocator, "sessionId", item);
    const refKeys = [_][]const u8{ "correlationRef", "sessionRef", "processRef", "checkpointRef" };
    for (refKeys) |key| {
        if (validated.object.get(key)) |item| try out.put(allocator, key, try support.projectRef(allocator, item));
    }
    if (validated.object.get("domainRefs")) |items| {
        if (items.array.items.len > support.MaxWorkerEnvelopeDomainRefs) return error.CorrelationInvalid;
        var refs = std.json.Array.init(allocator);
        for (items.array.items) |item| try refs.append(try support.projectRef(allocator, item));
        try out.put(allocator, "domainRefs", .{ .array = refs });
    }
    if (validated.object.get("causalLinks")) |items| {
        if (items.array.items.len > support.MaxPropagationCausalLinks) return error.CorrelationInvalid;
        var links = std.json.Array.init(allocator);
        for (items.array.items) |linkItem| {
            var entry = std.json.ObjectMap.empty;
            try entry.put(allocator, "type", .{ .string = support.stringField(linkItem, "type") });
            try entry.put(allocator, "target", try support.projectRef(allocator, linkItem.object.get("target").?));
            try links.append(.{ .object = entry });
        }
        try out.put(allocator, "causalLinks", .{ .array = links });
    }
    if (try support.byteLen(allocator, .{ .object = out }) > support.MaxEnvelopeBytes) return error.CorrelationInvalid;
    return .{ .object = out };
}

fn envelopeKeyAllowed(key: []const u8) bool {
    const allowed = [_][]const u8{
        "kind", "version", "runId", "rootRunId", "sessionId", "correlationRef",
        "sessionRef", "processRef", "checkpointRef", "domainRefs", "causalLinks",
    };
    return support.contains(&allowed, key);
}

pub fn decodeEnvelope(allocator: Allocator, value: Json) !Json {
    if (value != .object) return error.CorrelationInvalid;
    var iterator = value.object.iterator();
    while (iterator.next()) |entry| {
        if (!envelopeKeyAllowed(entry.key_ptr.*)) return error.CorrelationInvalid;
    }
    if (!std.mem.eql(u8, support.stringField(value, "kind"), support.PropagationKind) or
        !std.mem.eql(u8, support.stringField(value, "version"), support.PropagationVersion)) return error.CorrelationInvalid;
    if (try support.byteLen(allocator, value) > support.MaxEnvelopeBytes) return error.CorrelationInvalid;
    var snapshot = std.json.ObjectMap.empty;
    const stringKeys = [_][]const u8{ "runId", "rootRunId", "sessionId" };
    for (stringKeys) |key| {
        if (value.object.get(key)) |item| try snapshot.put(allocator, key, try json.clone(allocator, item));
    }
    if (snapshot.get("runId") == null or snapshot.get("rootRunId") == null) return error.CorrelationInvalid;
    const refKeys = [_][]const u8{ "correlationRef", "sessionRef", "processRef", "checkpointRef" };
    for (refKeys) |key| {
        if (value.object.get(key)) |item| try snapshot.put(allocator, key, try json.clone(allocator, item));
    }
    if (value.object.get("domainRefs")) |items| {
        if (items != .array or items.array.items.len > support.MaxWorkerEnvelopeDomainRefs) return error.CorrelationInvalid;
        try snapshot.put(allocator, "domainRefs", try json.clone(allocator, items));
    }
    if (value.object.get("causalLinks")) |items| {
        if (items != .array or items.array.items.len > support.MaxPropagationCausalLinks) return error.CorrelationInvalid;
        try snapshot.put(allocator, "causalLinks", try json.clone(allocator, items));
    }
    var validated = (try types.validateSnapshot(allocator, .{ .object = snapshot }, true)).object;
    for (refKeys) |key| {
        if (validated.getPtr(key)) |refPtr| {
            try refPtr.object.put(allocator, "verified", .{ .bool = false });
        }
    }
    if (validated.getPtr("domainRefs")) |refsPtr| {
        for (refsPtr.array.items) |*item| try item.object.put(allocator, "verified", .{ .bool = false });
    }
    if (validated.getPtr("causalLinks")) |linksPtr| {
        for (linksPtr.array.items) |*linkItem| {
            const targetPtr = linkItem.object.getPtr("target").?;
            try targetPtr.object.put(allocator, "verified", .{ .bool = false });
        }
    }
    return .{ .object = validated };
}

pub fn encodeWorker(allocator: Allocator, snapshot: Json) ![]u8 {
    const envelope = try encodeEnvelope(allocator, snapshot);
    const encoded = try support.canonicalJson(allocator, envelope);
    if (encoded.len > support.MaxEnvelopeBytes) return error.CorrelationInvalid;
    return encoded;
}

pub fn decodeWorker(allocator: Allocator, payload: Json) !Json {
    if (payload != .string) return error.CorrelationInvalid;
    if (payload.string.len > support.MaxEnvelopeBytes) return error.CorrelationInvalid;
    const parsed = json.parse(allocator, payload.string) catch return error.CorrelationInvalid;
    return decodeEnvelope(allocator, parsed);
}

pub fn encodeMcpMeta(allocator: Allocator, snapshot: Json) !Json {
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, support.MCPMetaKey, try encodeEnvelope(allocator, snapshot));
    return .{ .object = out };
}

pub fn decodeMcpMeta(allocator: Allocator, meta: Json) !Json {
    if (meta != .object) return error.CorrelationInvalid;
    const entry = meta.object.get(support.MCPMetaKey) orelse return error.CorrelationInvalid;
    return decodeEnvelope(allocator, entry);
}

pub fn adoptContext(allocator: Allocator, incoming: Json, localRunIdValue: Json, sessionId: ?Json, hostScopeRef: ?Json) !Json {
    const validatedIncoming = try types.validateSnapshot(allocator, incoming, true);
    const incomingRunValue = validatedIncoming.object.get("runId") orelse return error.CorrelationInvalid;
    const localRunId = try support.validIdValue(localRunIdValue);
    if (std.mem.eql(u8, localRunId, incomingRunValue.string)) return error.CorrelationInvalid;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "runId", .{ .string = localRunId });
    try out.put(allocator, "rootRunId", .{ .string = localRunId });
    const hasSession = if (sessionId) |value| value != .null else false;
    if (hasSession) {
        try out.put(allocator, "sessionId", try json.clone(allocator, sessionId.?));
    } else if (validatedIncoming.object.get("sessionId")) |item| {
        try out.put(allocator, "sessionId", try json.clone(allocator, item));
    }
    const refKeys = [_][]const u8{ "correlationRef", "sessionRef", "processRef", "checkpointRef" };
    for (refKeys) |key| {
        if (validatedIncoming.object.get(key)) |item| {
            var projected = (try support.projectRef(allocator, item)).object;
            try projected.put(allocator, "verified", .{ .bool = false });
            try out.put(allocator, key, .{ .object = projected });
        }
    }
    const hasScope = if (hostScopeRef) |value| value != .null else false;
    if (hasScope) try out.put(allocator, "scopeRef", try types.validateRef(allocator, hostScopeRef.?, &.{"scope"}, false));
    if (validatedIncoming.object.get("domainRefs")) |items| {
        var refs = std.json.Array.init(allocator);
        for (items.array.items) |item| {
            if (refs.items.len >= support.MaxWorkerEnvelopeDomainRefs) break;
            var projected = (try support.projectRef(allocator, item)).object;
            try projected.put(allocator, "verified", .{ .bool = false });
            try refs.append(.{ .object = projected });
        }
        try out.put(allocator, "domainRefs", .{ .array = refs });
    }
    var links = std.json.Array.init(allocator);
    if (validatedIncoming.object.get("causalLinks")) |items| {
        for (items.array.items) |linkItem| {
            var entry = std.json.ObjectMap.empty;
            try entry.put(allocator, "type", .{ .string = support.stringField(linkItem, "type") });
            var target = (try support.projectRef(allocator, linkItem.object.get("target").?)).object;
            try target.put(allocator, "verified", .{ .bool = false });
            try entry.put(allocator, "target", .{ .object = target });
            try links.append(.{ .object = entry });
        }
    }
    var newLink = std.json.ObjectMap.empty;
    try newLink.put(allocator, "type", .{ .string = "links-run" });
    var newTarget = std.json.ObjectMap.empty;
    try newTarget.put(allocator, "source", .{ .string = "praxo-core" });
    try newTarget.put(allocator, "type", .{ .string = "run" });
    try newTarget.put(allocator, "id", .{ .string = incomingRunValue.string });
    try newTarget.put(allocator, "verified", .{ .bool = false });
    try newLink.put(allocator, "target", .{ .object = newTarget });
    const newLinkValue: Json = .{ .object = newLink };
    var duplicate = false;
    for (links.items) |existing| {
        if (support.linkKeyEqual(existing, newLinkValue)) { duplicate = true; break; }
    }
    if (!duplicate) try links.append(newLinkValue);
    if (links.items.len > 0) {
        if (links.items.len > support.MaxCausalLinks) return error.CorrelationInvalid;
        try out.put(allocator, "causalLinks", .{ .array = links });
    }
    return types.validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn adoptWorkerContext(allocator: Allocator, payload: Json, localRunIdValue: Json, sessionId: ?Json, hostScopeRef: ?Json) !Json {
    const incoming = try decodeWorker(allocator, payload);
    return adoptContext(allocator, incoming, localRunIdValue, sessionId, hostScopeRef);
}

pub fn adoptMcpContext(allocator: Allocator, meta: Json, localRunIdValue: Json, sessionId: ?Json, hostScopeRef: ?Json) !Json {
    const incoming = try decodeMcpMeta(allocator, meta);
    return adoptContext(allocator, incoming, localRunIdValue, sessionId, hostScopeRef);
}

pub fn validateTraceStateJson(allocator: Allocator, value: Json) !Json {
    return parseTraceStateJson(allocator, value);
}
