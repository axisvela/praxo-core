const std = @import("std");
const json = @import("../json.zig");
const support = @import("support.zig");

const Allocator = std.mem.Allocator;
const Json = support.Json;

fn validateSessionId(value: Json) ![]const u8 {
    if (value != .string) return error.CorrelationInvalid;
    const text = value.string;
    if (text.len == 0 or text.len > support.MaxSessionIdLength) return error.CorrelationInvalid;
    if (!std.mem.eql(u8, text, support.trimWhitespace(text)) or support.hasControl(text)) return error.CorrelationInvalid;
    return text;
}

pub fn validateRef(allocator: Allocator, value: Json, expectedTypes: ?[]const []const u8, untrusted: bool) !Json {
    if (value != .object) return error.CorrelationInvalid;
    var iterator = value.object.iterator();
    while (iterator.next()) |entry| {
        const key = entry.key_ptr.*;
        if (!(std.mem.eql(u8, key, "source") or std.mem.eql(u8, key, "type") or
            std.mem.eql(u8, key, "id") or std.mem.eql(u8, key, "version") or
            std.mem.eql(u8, key, "verified"))) return error.CorrelationInvalid;
    }
    const sourceValue = value.object.get("source") orelse return error.CorrelationInvalid;
    if (sourceValue != .string or !support.matchesSource(sourceValue.string)) return error.CorrelationInvalid;
    const typeValue = value.object.get("type") orelse return error.CorrelationInvalid;
    if (typeValue != .string) return error.CorrelationInvalid;
    const typ = typeValue.string;
    if (!support.containsStatic(support.RefTypes, typ) or !support.matchesRefType(typ)) return error.CorrelationInvalid;
    if (expectedTypes) |allowed| if (!support.containsStatic(allowed, typ)) return error.CorrelationInvalid;
    const idValue = value.object.get("id") orelse return error.CorrelationInvalid;
    if (idValue != .string) return error.CorrelationInvalid;
    const id = idValue.string;
    if (id.len == 0 or !std.mem.eql(u8, id, support.trimWhitespace(id)) or
        id.len > support.MaxRefIdLength or support.hasControl(id)) return error.CorrelationInvalid;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "source", .{ .string = sourceValue.string });
    try out.put(allocator, "type", .{ .string = typ });
    try out.put(allocator, "id", .{ .string = id });
    if (value.object.get("version")) |versionValue| {
        if (versionValue != .string) return error.CorrelationInvalid;
        const version = versionValue.string;
        if (version.len == 0 or version.len > support.MaxRefVersionLength or support.hasControl(version)) return error.CorrelationInvalid;
        try out.put(allocator, "version", .{ .string = version });
    }
    var verified = false;
    if (value.object.get("verified")) |verifiedValue| {
        if (verifiedValue != .bool) return error.CorrelationInvalid;
        verified = verifiedValue.bool;
    }
    try out.put(allocator, "verified", .{ .bool = if (untrusted) false else verified });
    return .{ .object = out };
}

pub fn validateLink(allocator: Allocator, value: Json, untrusted: bool) !Json {
    if (value != .object or value.object.count() != 2) return error.CorrelationInvalid;
    const typeValue = value.object.get("type") orelse return error.CorrelationInvalid;
    const targetValue = value.object.get("target") orelse return error.CorrelationInvalid;
    if (typeValue != .string) return error.CorrelationInvalid;
    const allowed = support.edgeAllowed(typeValue.string) orelse return error.CorrelationInvalid;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "type", .{ .string = typeValue.string });
    try out.put(allocator, "target", try validateRef(allocator, targetValue, allowed, untrusted));
    return .{ .object = out };
}

fn stringFieldAllowed(key: []const u8) bool {
    const allowed = [_][]const u8{
        "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId",
        "scopeRef", "correlationRef", "sessionRef", "processRef", "checkpointRef",
        "domainRefs", "causalLinks",
    };
    return support.contains(&allowed, key);
}

const RefField = struct { key: []const u8, allowed: []const []const u8 };
const ref_fields = [_]RefField{
    .{ .key = "scopeRef", .allowed = &.{"scope"} },
    .{ .key = "correlationRef", .allowed = &.{"correlation"} },
    .{ .key = "sessionRef", .allowed = &.{"session"} },
    .{ .key = "processRef", .allowed = &.{"process"} },
    .{ .key = "checkpointRef", .allowed = &.{"checkpoint"} },
};
const string_fields = [_][]const u8{ "runId", "rootRunId", "parentRunId", "actionId", "attemptId", "sessionId" };

pub fn validateSnapshot(allocator: Allocator, value: Json, untrusted: bool) !Json {
    if (value != .object) return error.CorrelationInvalid;
    var iterator = value.object.iterator();
    while (iterator.next()) |entry| {
        if (!stringFieldAllowed(entry.key_ptr.*)) return error.CorrelationInvalid;
    }
    var out = std.json.ObjectMap.empty;
    for (string_fields) |key| {
        const item = value.object.get(key) orelse continue;
        if (std.mem.eql(u8, key, "sessionId")) {
            try out.put(allocator, key, .{ .string = try validateSessionId(item) });
        } else {
            try out.put(allocator, key, .{ .string = try support.validIdValue(item) });
        }
    }
    if (out.get("runId")) |runId| {
        if (out.get("parentRunId")) |parentId| {
            if (std.mem.eql(u8, runId.string, parentId.string)) return error.CorrelationInvalid;
        }
    }
    for (ref_fields) |field| {
        const item = value.object.get(field.key) orelse continue;
        if (item == .null) return error.CorrelationInvalid;
        try out.put(allocator, field.key, try validateRef(allocator, item, field.allowed, untrusted));
    }
    if (value.object.get("domainRefs")) |raw| {
        if (raw != .array or raw.array.items.len > support.MaxDomainRefs) return error.CorrelationInvalid;
        var refs = std.array_list.Managed(Json).init(allocator);
        for (raw.array.items) |item| {
            const validated = try validateRef(allocator, item, null, untrusted);
            var seen = false;
            for (refs.items) |existing| {
                if (support.refKeyEqual(existing, validated)) { seen = true; break; }
            }
            if (!seen) try refs.append(validated);
        }
        if (refs.items.len > 0) {
            var array = std.json.Array.init(allocator);
            for (refs.items) |item| try array.append(item);
            try out.put(allocator, "domainRefs", .{ .array = array });
        }
    }
    if (value.object.get("causalLinks")) |raw| {
        if (raw != .array or raw.array.items.len > support.MaxCausalLinks) return error.CorrelationInvalid;
        var links = std.array_list.Managed(Json).init(allocator);
        for (raw.array.items) |item| {
            const validated = try validateLink(allocator, item, untrusted);
            var seen = false;
            for (links.items) |existing| {
                if (support.linkKeyEqual(existing, validated)) { seen = true; break; }
            }
            if (!seen) try links.append(validated);
        }
        if (links.items.len > 0) {
            var array = std.json.Array.init(allocator);
            for (links.items) |item| try array.append(item);
            try out.put(allocator, "causalLinks", .{ .array = array });
        }
    }
    if (try support.byteLen(allocator, .{ .object = out }) > support.MaxSnapshotBytes) return error.CorrelationInvalid;
    return .{ .object = out };
}

pub fn validateSnapshotUntrusted(allocator: Allocator, value: Json) !Json {
    return validateSnapshot(allocator, value, true);
}

fn putClone(allocator: Allocator, out: *std.json.ObjectMap, key: []const u8, value: Json) !void {
    try out.put(allocator, key, try json.clone(allocator, value));
}

pub fn startRun(allocator: Allocator, parent: ?Json, runIdValue: Json, sessionId: ?Json, host: ?Json) !Json {
    const runId = try support.validIdValue(runIdValue);
    const hostValue = host orelse Json{ .object = .empty };
    if (hostValue != .object) return error.CorrelationInvalid;
    const hostAllowed = [_][]const u8{ "scopeRef", "correlationRef", "sessionRef", "processRef" };
    var hostIterator = hostValue.object.iterator();
    while (hostIterator.next()) |entry| {
        if (!support.contains(&hostAllowed, entry.key_ptr.*)) return error.CorrelationInvalid;
    }
    var hostRefs = std.json.ObjectMap.empty;
    for (ref_fields) |field| {
        const item = hostValue.object.get(field.key) orelse continue;
        try hostRefs.put(allocator, field.key, try validateRef(allocator, item, field.allowed, false));
    }
    const hasParent = if (parent) |p| p != .null else false;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "runId", .{ .string = runId });
    if (!hasParent) {
        try out.put(allocator, "rootRunId", .{ .string = runId });
        if (sessionId) |session| {
            if (session != .null) try out.put(allocator, "sessionId", try json.clone(allocator, session));
        }
    } else {
        const validatedParent = try validateSnapshot(allocator, parent.?, false);
        const parentRunValue = validatedParent.object.get("runId") orelse return error.CorrelationInvalid;
        const parentRunId = parentRunValue.string;
        if (std.mem.eql(u8, parentRunId, runId)) return error.CorrelationInvalid;
        const rootRunId = blk: {
            if (validatedParent.object.get("rootRunId")) |rootValue| {
                if (rootValue.string.len > 0) break :blk rootValue.string;
            }
            break :blk parentRunId;
        };
        try out.put(allocator, "rootRunId", .{ .string = rootRunId });
        try out.put(allocator, "parentRunId", .{ .string = parentRunId });
        const inherited = [_][]const u8{ "scopeRef", "correlationRef", "processRef", "sessionRef" };
        for (inherited) |key| {
            if (validatedParent.object.get(key)) |item| try putClone(allocator, &out, key, item);
        }
        const sessionMissing = if (sessionId) |s| s == .null else true;
        if (sessionMissing) {
            if (validatedParent.object.get("sessionId")) |item| try putClone(allocator, &out, "sessionId", item);
        } else {
            try putClone(allocator, &out, "sessionId", sessionId.?);
        }
    }
    for (hostAllowed) |key| {
        if (hostRefs.get(key)) |item| try out.put(allocator, key, try json.clone(allocator, item));
    }
    return validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn startAction(allocator: Allocator, snapshot: Json, actionIdValue: Json) !Json {
    var out = (try validateSnapshot(allocator, snapshot, false)).object;
    try out.put(allocator, "actionId", .{ .string = try support.validIdValue(actionIdValue) });
    _ = out.orderedRemove("attemptId");
    return validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn startAttempt(allocator: Allocator, snapshot: Json, attemptIdValue: Json) !Json {
    var out = (try validateSnapshot(allocator, snapshot, false)).object;
    if (out.get("actionId") == null) return error.CorrelationInvalid;
    const attemptId = try support.validIdValue(attemptIdValue);
    if (out.get("attemptId")) |existing| {
        if (std.mem.eql(u8, existing.string, attemptId)) return error.CorrelationInvalid;
    }
    try out.put(allocator, "attemptId", .{ .string = attemptId });
    return validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn authorizeRetry(allocator: Allocator, data: Json) !Json {
    if (data != .object) return error.CorrelationInvalid;
    const certaintyValue = data.object.get("effectCertainty") orelse return error.CorrelationInvalid;
    if (certaintyValue != .string) return error.CorrelationInvalid;
    if (!support.containsStatic(support.EffectCertainties, certaintyValue.string)) return error.CorrelationInvalid;
    const boolFields = [_][]const u8{ "idempotent", "hasIdempotencyKey", "reconciled", "effectConfirmedAbsent" };
    for (boolFields) |key| {
        if (data.object.get(key)) |item| if (item != .bool) return error.CorrelationInvalid;
    }
    const idempotent = if (data.object.get("idempotent")) |v| v.bool else false;
    const hasKey = if (data.object.get("hasIdempotencyKey")) |v| v.bool else false;
    const reconciled = if (data.object.get("reconciled")) |v| v.bool else false;
    const absent = if (data.object.get("effectConfirmedAbsent")) |v| v.bool else false;
    var allow = false;
    var reason: []const u8 = "unknown-effect-no-idempotency";
    if (std.mem.eql(u8, certaintyValue.string, "committed")) {
        reason = "committed-effect";
    } else if (std.mem.eql(u8, certaintyValue.string, "not-started") or
        std.mem.eql(u8, certaintyValue.string, "proven-no-effect")) {
        allow = true;
        reason = "no-effect-evidence";
    } else if (reconciled and absent) {
        allow = true;
        reason = "reconciled-absent";
    } else if (idempotent and hasKey) {
        allow = true;
        reason = "idempotency-key";
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "allowRetry", .{ .bool = allow });
    try out.put(allocator, "reason", .{ .string = reason });
    return .{ .object = out };
}

pub fn resumeRun(allocator: Allocator, previous: Json, newRunIdValue: Json, checkpointRef: ?Json, relation: ?Json, hostScopeRef: ?Json) !Json {
    const p = try validateSnapshot(allocator, previous, false);
    const oldRunValue = p.object.get("runId") orelse return error.CorrelationInvalid;
    const newRunId = try support.validIdValue(newRunIdValue);
    if (std.mem.eql(u8, newRunId, oldRunValue.string)) return error.CorrelationInvalid;
    var relationText: []const u8 = "resume-of";
    if (relation) |rel| {
        if (rel != .string) return error.CorrelationInvalid;
        relationText = rel.string;
    }
    if (!std.mem.eql(u8, relationText, "resume-of") and !std.mem.eql(u8, relationText, "retry-of")) return error.CorrelationInvalid;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "runId", .{ .string = newRunId });
    try out.put(allocator, "rootRunId", .{ .string = newRunId });
    var links = std.json.Array.init(allocator);
    var runLink = std.json.ObjectMap.empty;
    try runLink.put(allocator, "type", .{ .string = relationText });
    var runTarget = std.json.ObjectMap.empty;
    try runTarget.put(allocator, "source", .{ .string = "praxo-core" });
    try runTarget.put(allocator, "type", .{ .string = "run" });
    try runTarget.put(allocator, "id", .{ .string = oldRunValue.string });
    try runTarget.put(allocator, "verified", .{ .bool = true });
    try runLink.put(allocator, "target", .{ .object = runTarget });
    try links.append(.{ .object = runLink });
    const hasCheckpoint = if (checkpointRef) |c| c != .null else false;
    if (hasCheckpoint) {
        const cref = try validateRef(allocator, checkpointRef.?, &.{"checkpoint"}, false);
        try out.put(allocator, "checkpointRef", try json.clone(allocator, cref));
        var link = std.json.ObjectMap.empty;
        try link.put(allocator, "type", .{ .string = relationText });
        try link.put(allocator, "target", cref);
        try links.append(.{ .object = link });
    }
    const copied = [_][]const u8{ "sessionId", "correlationRef", "processRef" };
    for (copied) |key| {
        if (p.object.get(key)) |item| try putClone(allocator, &out, key, item);
    }
    const hasScope = if (hostScopeRef) |s| s != .null else false;
    if (hasScope) try out.put(allocator, "scopeRef", try validateRef(allocator, hostScopeRef.?, &.{"scope"}, false));
    try out.put(allocator, "causalLinks", .{ .array = links });
    return validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn addCausalLink(allocator: Allocator, snapshot: Json, link: Json, untrusted: bool) !Json {
    var out = (try validateSnapshot(allocator, snapshot, false)).object;
    const item = try validateLink(allocator, link, untrusted);
    var links = std.array_list.Managed(Json).init(allocator);
    if (out.get("causalLinks")) |existing| {
        for (existing.array.items) |linkItem| {
            if (support.linkKeyEqual(linkItem, item)) return validateSnapshot(allocator, .{ .object = out }, false);
            try links.append(try json.clone(allocator, linkItem));
        }
    }
    if (links.items.len >= support.MaxCausalLinks) return error.CorrelationInvalid;
    try links.append(item);
    var array = std.json.Array.init(allocator);
    for (links.items) |linkItem| try array.append(linkItem);
    try out.put(allocator, "causalLinks", .{ .array = array });
    return validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn addDomainRef(allocator: Allocator, snapshot: Json, ref: Json, untrusted: bool) !Json {
    var out = (try validateSnapshot(allocator, snapshot, false)).object;
    const item = try validateRef(allocator, ref, null, untrusted);
    var refs = std.array_list.Managed(Json).init(allocator);
    if (out.get("domainRefs")) |existing| {
        var replaced = false;
        for (existing.array.items) |refItem| {
            var copyItem = try json.clone(allocator, refItem);
            if (support.refKeyEqual(refItem, item)) {
                const existingVerified = refItem.object.get("verified").?.bool;
                const itemVerified = item.object.get("verified").?.bool;
                try copyItem.object.put(allocator, "verified", .{ .bool = existingVerified and itemVerified });
                replaced = true;
            }
            try refs.append(copyItem);
        }
        if (replaced) {
            var array = std.json.Array.init(allocator);
            for (refs.items) |refItem| try array.append(refItem);
            try out.put(allocator, "domainRefs", .{ .array = array });
            return validateSnapshot(allocator, .{ .object = out }, false);
        }
    }
    if (refs.items.len >= support.MaxDomainRefs) return error.CorrelationInvalid;
    try refs.append(item);
    var array = std.json.Array.init(allocator);
    for (refs.items) |refItem| try array.append(refItem);
    try out.put(allocator, "domainRefs", .{ .array = array });
    return validateSnapshot(allocator, .{ .object = out }, false);
}

pub fn resolveContext(allocator: Allocator, explicit: ?Json, ambient: ?Json, untrustedExplicit: bool) !Json {
    const hasAmbient = if (ambient) |v| v != .null else false;
    const hasExplicit = if (explicit) |v| v != .null else false;
    if (!hasAmbient and !hasExplicit) return error.CorrelationInvalid;
    var a: ?Json = null;
    var e: ?Json = null;
    if (hasAmbient) a = try validateSnapshot(allocator, ambient.?, false);
    if (hasExplicit) e = try validateSnapshot(allocator, explicit.?, untrustedExplicit);
    if (e == null) return json.clone(allocator, a.?);
    if (a == null) return json.clone(allocator, e.?);
    const conflictStrings = [_][]const u8{ "runId", "rootRunId", "sessionId", "parentRunId" };
    for (conflictStrings) |key| {
        if (a.?.object.get(key)) |left| {
            if (e.?.object.get(key)) |right| {
                if (!std.mem.eql(u8, left.string, right.string)) return error.CorrelationConflict;
            }
        }
    }
    for (ref_fields) |field| {
        if (a.?.object.get(field.key)) |left| {
            if (e.?.object.get(field.key)) |right| {
                if (!support.refKeyEqual(left, right)) return error.CorrelationConflict;
            }
        }
    }
    var merged = (try json.clone(allocator, a.?)).object;
    for (conflictStrings) |key| {
        if (merged.get(key) == null) {
            if (e.?.object.get(key)) |item| try putClone(allocator, &merged, key, item);
        }
    }
    const actionFields = [_][]const u8{ "actionId", "attemptId" };
    for (actionFields) |key| {
        if (e.?.object.get(key)) |item| try putClone(allocator, &merged, key, item);
    }
    for (ref_fields) |field| {
        if (a.?.object.get(field.key)) |left| {
            if (e.?.object.get(field.key)) |right| {
                var pair = (try json.clone(allocator, right)).object;
                const leftVerified = left.object.get("verified").?.bool;
                const rightVerified = right.object.get("verified").?.bool;
                try pair.put(allocator, "verified", .{ .bool = leftVerified and rightVerified });
                try merged.put(allocator, field.key, .{ .object = pair });
            }
        } else if (e.?.object.get(field.key)) |right| {
            try putClone(allocator, &merged, field.key, right);
        }
    }
    var domain = std.array_list.Managed(Json).init(allocator);
    if (a.?.object.get("domainRefs")) |refs| {
        for (refs.array.items) |item| try domain.append(try json.clone(allocator, item));
    }
    if (e.?.object.get("domainRefs")) |refs| {
        for (refs.array.items) |item| {
            var found = false;
            for (domain.items) |*existing| {
                if (support.refKeyEqual(existing.*, item)) {
                    const existingVerified = existing.object.get("verified").?.bool;
                    const itemVerified = item.object.get("verified").?.bool;
                    try existing.object.put(allocator, "verified", .{ .bool = existingVerified or itemVerified });
                    found = true;
                    break;
                }
            }
            if (!found) try domain.append(try json.clone(allocator, item));
        }
    }
    if (domain.items.len > 0) {
        var array = std.json.Array.init(allocator);
        for (domain.items) |item| try array.append(item);
        try merged.put(allocator, "domainRefs", .{ .array = array });
    }
    var links = std.array_list.Managed(Json).init(allocator);
    const sources = [_]?Json{ a, e };
    for (sources) |source| {
        if (source) |snap| {
            if (snap.object.get("causalLinks")) |items| {
                for (items.array.items) |linkItem| {
                    var found = false;
                    for (links.items) |*existing| {
                        if (support.linkKeyEqual(existing.*, linkItem)) {
                            existing.* = try json.clone(allocator, linkItem);
                            found = true;
                            break;
                        }
                    }
                    if (!found) try links.append(try json.clone(allocator, linkItem));
                }
            }
        }
    }
    if (links.items.len > 0) {
        var array = std.json.Array.init(allocator);
        for (links.items) |linkItem| try array.append(linkItem);
        try merged.put(allocator, "causalLinks", .{ .array = array });
    }
    return validateSnapshot(allocator, .{ .object = merged }, false);
}

pub fn project(allocator: Allocator, snapshot: Json, includeScopeRef: bool, includeDomainRefs: bool) !Json {
    const snap = try validateSnapshot(allocator, snapshot, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "specVersion", .{ .string = support.SpecVersion });
    for (string_fields) |key| {
        if (snap.object.get(key)) |item| try putClone(allocator, &out, key, item);
    }
    const copiedRefs = [_][]const u8{ "correlationRef", "sessionRef", "processRef", "checkpointRef" };
    for (copiedRefs) |key| {
        if (snap.object.get(key)) |item| try out.put(allocator, key, try support.projectRef(allocator, item));
    }
    if (includeScopeRef) if (snap.object.get("scopeRef")) |item| try out.put(allocator, "scopeRef", try support.projectRef(allocator, item));
    if (includeDomainRefs) if (snap.object.get("domainRefs")) |items| {
        var refs = std.json.Array.init(allocator);
        for (items.array.items) |item| try refs.append(try support.projectRef(allocator, item));
        try out.put(allocator, "domainRefs", .{ .array = refs });
    };
    if (snap.object.get("causalLinks")) |items| {
        var links = std.json.Array.init(allocator);
        for (items.array.items) |linkItem| {
            var item = std.json.ObjectMap.empty;
            try item.put(allocator, "type", .{ .string = support.stringField(linkItem, "type") });
            try item.put(allocator, "target", try support.projectRef(allocator, linkItem.object.get("target").?));
            try links.append(.{ .object = item });
        }
        try out.put(allocator, "causalLinks", .{ .array = links });
    }
    return .{ .object = out };
}

