const std = @import("std");
const json = @import("../json.zig");
const support = @import("support.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Json = support.Json;

fn coreType(product: []const u8, kind: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, product, "nomivela")) {
        if (std.mem.eql(u8, kind, "registryAgent")) return "registryAgent";
        if (std.mem.eql(u8, kind, "namespace")) return "namespace";
        if (std.mem.eql(u8, kind, "instance")) return "instance";
        if (std.mem.eql(u8, kind, "evidence")) return "external";
    } else if (std.mem.eql(u8, product, "eidovela")) {
        if (std.mem.eql(u8, kind, "verifiedContext")) return "principal";
    } else if (std.mem.eql(u8, product, "symbivela")) {
        if (std.mem.eql(u8, kind, "approval")) return "approval";
        if (std.mem.eql(u8, kind, "humanDecision")) return "humanDecision";
    } else if (std.mem.eql(u8, product, "rheovela")) {
        if (std.mem.eql(u8, kind, "process")) return "process";
        if (std.mem.eql(u8, kind, "event")) return "event";
    } else if (std.mem.eql(u8, product, "aegivela")) {
        if (std.mem.eql(u8, kind, "policyEvaluation")) return "policyEvaluation";
        if (std.mem.eql(u8, kind, "policyDecision")) return "policyDecision";
        if (std.mem.eql(u8, kind, "approval")) return "approval";
        if (std.mem.eql(u8, kind, "grant")) return "grant";
        if (std.mem.eql(u8, kind, "evidence")) return "external";
    } else if (std.mem.eql(u8, product, "harmovela")) {
        if (std.mem.eql(u8, kind, "envelope")) return "correlation";
        if (std.mem.eql(u8, kind, "event")) return "event";
    } else if (std.mem.eql(u8, product, "kelivela")) {
        if (std.mem.eql(u8, kind, "sandbox")) return "sandbox";
        if (std.mem.eql(u8, kind, "operation")) return "operation";
    } else if (std.mem.eql(u8, product, "ontovela")) {
        if (std.mem.eql(u8, kind, "twin")) return "twin";
        if (std.mem.eql(u8, kind, "assertion")) return "assertion";
        if (std.mem.eql(u8, kind, "snapshot")) return "snapshot";
        if (std.mem.eql(u8, kind, "effect")) return "effect";
        if (std.mem.eql(u8, kind, "receipt")) return "receipt";
    }
    return null;
}

fn textField(record: Json, key: []const u8) ![]const u8 {
    if (record != .object) return error.CorrelationInvalid;
    const value = record.object.get(key) orelse return error.CorrelationInvalid;
    if (value != .string) return error.CorrelationInvalid;
    const text = value.string;
    if (text.len == 0 or !std.mem.eql(u8, text, support.trimWhitespace(text)) or support.hasControl(text)) return error.CorrelationInvalid;
    return text;
}

fn truthy(node: Json) bool {
    return switch (node) {
        .null => false,
        .bool => |flag| flag,
        .integer => |number| number != 0,
        .float => |number| number != 0,
        .number_string => |text| text.len > 0,
        .string => |text| text.len > 0,
        .array => |items| items.items.len > 0,
        .object => |map| map.count() > 0,
    };
}

pub fn mapRef(allocator: Allocator, productValue: Json, kindValue: Json, recordValue: Json, trusted: bool) !Json {
    if (productValue != .string) return error.CorrelationInvalid;
    const product = productValue.string;
    const kind = blk: {
        if (kindValue != .string) return error.CorrelationInvalid;
        break :blk kindValue.string;
    };
    const mappedType = coreType(product, kind) orelse return error.CorrelationInvalid;
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    var refMap = std.json.ObjectMap.empty;
    try refMap.put(allocator, "source", .{ .string = product });
    try refMap.put(allocator, "type", .{ .string = mappedType });
    try refMap.put(allocator, "id", .{ .string = try textField(record, "id") });
    if (record.object.get("version")) |_| {
        try refMap.put(allocator, "version", .{ .string = try textField(record, "version") });
    }
    var verified = false;
    if (record.object.get("verified")) |verifiedValue| {
        if (verifiedValue != .bool) return error.CorrelationInvalid;
        verified = verifiedValue.bool;
    }
    try refMap.put(allocator, "verified", .{ .bool = if (trusted) verified else false });
    return types.validateRef(allocator, .{ .object = refMap }, &.{mappedType}, !trusted);
}

pub fn mapNomivelaEvidence(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const source = try textField(record, "source");
    const correlationId = try textField(record, "correlationId");
    const idNode: Json = blk: {
        if (record.object.get("id")) |idValue| {
            if (truthy(idValue)) break :blk try json.clone(allocator, idValue);
        }
        break :blk .{ .string = try std.fmt.allocPrint(allocator, "{s}:{s}", .{ source, correlationId }) };
    };
    var mapped = std.json.ObjectMap.empty;
    try mapped.put(allocator, "id", idNode);
    if (record.object.get("version")) |versionValue| {
        try mapped.put(allocator, "version", try json.clone(allocator, versionValue));
    }
    return mapRef(allocator, .{ .string = "nomivela" }, .{ .string = "evidence" }, .{ .object = mapped }, false);
}

pub fn mapEidovelaContext(allocator: Allocator, recordValue: Json, profileValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    if (profileValue != .string) return error.CorrelationInvalid;
    const profile = profileValue.string;
    if (!std.mem.eql(u8, profile, "v2") and !std.mem.eql(u8, profile, "v3")) return error.CorrelationInvalid;
    const record = recordValue;
    const issuer = try textField(record, "issuer");
    const subjectValue = record.object.get("subjectRef") orelse return error.CorrelationInvalid;
    var subjectId: []const u8 = undefined;
    if (subjectValue == .object) {
        subjectId = try textField(subjectValue, "id");
    } else if (subjectValue == .string) {
        subjectId = try textField(record, "subjectRef");
    } else return error.CorrelationInvalid;
    var namespaceNode: Json = .{ .null = {} };
    if (std.mem.eql(u8, profile, "v3")) {
        if (record.object.get("tenant_id") != null) return error.CorrelationInvalid;
        const space = try textField(record, "namespace");
        namespaceNode = .{ .string = space };
    }
    const namespaceText = if (namespaceNode == .string) namespaceNode.string else "-";
    const composite = try std.fmt.allocPrint(allocator, "{s}:{s}:{s}", .{ issuer, namespaceText, subjectId });
    var refRecord = std.json.ObjectMap.empty;
    try refRecord.put(allocator, "id", .{ .string = composite });
    try refRecord.put(allocator, "version", .{ .string = profile });
    if (record.object.get("verified")) |verifiedValue| {
        try refRecord.put(allocator, "verified", try json.clone(allocator, verifiedValue));
    } else {
        try refRecord.put(allocator, "verified", .{ .bool = false });
    }
    const principalRef = try mapRef(allocator, .{ .string = "eidovela" }, .{ .string = "verifiedContext" }, .{ .object = refRecord }, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "profile", .{ .string = profile });
    try out.put(allocator, "issuer", .{ .string = issuer });
    try out.put(allocator, "principalRef", principalRef);
    try out.put(allocator, "namespace", namespaceNode);
    if (std.mem.eql(u8, profile, "v2")) {
        if (record.object.get("tenant_id")) |tenantValue| {
            if (tenantValue != .string) return error.CorrelationInvalid;
            if (support.trimWhitespace(tenantValue.string).len == 0) return error.CorrelationInvalid;
            try out.put(allocator, "rawTenantClaim", try json.clone(allocator, tenantValue));
        }
    }
    return .{ .object = out };
}

pub fn mapSymbivelaRecord(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const kindValue = record.object.get("kind") orelse return error.CorrelationInvalid;
    if (kindValue != .string) return error.CorrelationInvalid;
    var idNode: Json = .{ .null = {} };
    var mappedType: []const u8 = undefined;
    if (std.mem.eql(u8, kindValue.string, "approval")) {
        if (record.object.get("approval_id")) |value| {
            if (truthy(value)) idNode = try json.clone(allocator, value);
        }
        if (idNode == .null) {
            if (record.object.get("id")) |value| idNode = try json.clone(allocator, value);
        }
        mappedType = "approval";
    } else if (std.mem.eql(u8, kindValue.string, "humanDecision")) {
        if (record.object.get("decision_id")) |value| {
            if (truthy(value)) idNode = try json.clone(allocator, value);
        }
        if (idNode == .null) {
            if (record.object.get("id")) |value| idNode = try json.clone(allocator, value);
        }
        mappedType = "humanDecision";
    } else return error.CorrelationInvalid;
    var mapped = std.json.ObjectMap.empty;
    try mapped.put(allocator, "id", idNode);
    if (record.object.get("version")) |versionValue| {
        try mapped.put(allocator, "version", try json.clone(allocator, versionValue));
    }
    return mapRef(allocator, .{ .string = "symbivela" }, .{ .string = mappedType }, .{ .object = mapped }, false);
}

pub fn mapRheovelaRecord(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const kindValue = record.object.get("kind") orelse return error.CorrelationInvalid;
    if (kindValue != .string) return error.CorrelationInvalid;
    var mapped = std.json.ObjectMap.empty;
    var refNode: Json = undefined;
    if (std.mem.eql(u8, kindValue.string, "process")) {
        var idNode: Json = .{ .null = {} };
        if (record.object.get("stream_id")) |value| {
            if (truthy(value)) idNode = try json.clone(allocator, value);
        }
        if (idNode == .null) {
            if (record.object.get("id")) |value| idNode = try json.clone(allocator, value);
        }
        try mapped.put(allocator, "id", idNode);
        refNode = try mapRef(allocator, .{ .string = "rheovela" }, .{ .string = "process" }, .{ .object = mapped }, false);
    } else if (std.mem.eql(u8, kindValue.string, "event")) {
        try mapped.put(allocator, "id", .{ .string = try textField(record, "id") });
        refNode = try mapRef(allocator, .{ .string = "rheovela" }, .{ .string = "event" }, .{ .object = mapped }, false);
    } else return error.CorrelationInvalid;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "ref", refNode);
    try out.put(allocator, "orderingAuthority", .{ .string = "rheovela" });
    return .{ .object = out };
}

pub fn mapAegivelaRecord(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const kind = try textField(record, "kind");
    const kinds = [_][]const u8{ "policyEvaluation", "policyDecision", "approval", "grant", "evidence" };
    if (!support.contains(&kinds, kind)) return error.CorrelationInvalid;
    var mapped = std.json.ObjectMap.empty;
    if (record.object.get("id")) |value| {
        try mapped.put(allocator, "id", try json.clone(allocator, value));
    } else {
        try mapped.put(allocator, "id", .{ .null = {} });
    }
    if (record.object.get("version")) |value| try mapped.put(allocator, "version", try json.clone(allocator, value));
    const refNode = try mapRef(allocator, .{ .string = "aegivela" }, .{ .string = kind }, .{ .object = mapped }, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "ref", refNode);
    return .{ .object = out };
}

pub fn mapHarmovelaEnvelope(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const envelopeId = try textField(record, "id");
    _ = try textField(record, "source");
    var eventRecord = std.json.ObjectMap.empty;
    try eventRecord.put(allocator, "id", .{ .string = envelopeId });
    const eventRef = try mapRef(allocator, .{ .string = "harmovela" }, .{ .string = "event" }, .{ .object = eventRecord }, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "eventRef", eventRef);
    var links = std.json.Array.init(allocator);
    if (record.object.get("correlation_id")) |_| {
        var correlation = std.json.ObjectMap.empty;
        try correlation.put(allocator, "source", .{ .string = "harmovela" });
        try correlation.put(allocator, "type", .{ .string = "correlation" });
        try correlation.put(allocator, "id", .{ .string = try textField(record, "correlation_id") });
        try correlation.put(allocator, "verified", .{ .bool = false });
        try out.put(allocator, "correlationRef", .{ .object = correlation });
    }
    if (record.object.get("causation_id")) |_| {
        var target = std.json.ObjectMap.empty;
        try target.put(allocator, "source", .{ .string = "harmovela" });
        try target.put(allocator, "type", .{ .string = "event" });
        try target.put(allocator, "id", .{ .string = try textField(record, "causation_id") });
        try target.put(allocator, "verified", .{ .bool = false });
        var link = std.json.ObjectMap.empty;
        try link.put(allocator, "type", .{ .string = "triggered-by" });
        try link.put(allocator, "target", .{ .object = target });
        try links.append(.{ .object = link });
    }
    try out.put(allocator, "causalLinks", .{ .array = links });
    return .{ .object = out };
}

fn validateObserved(allocator: Allocator, record: Json) !void {
    const verifiedValue = record.object.get("sourceVerified") orelse return error.CorrelationInvalid;
    if (verifiedValue != .bool or !verifiedValue.bool) return error.CorrelationInvalid;
    const classValue = record.object.get("sourceClass") orelse return error.CorrelationInvalid;
    if (classValue != .string or !std.mem.eql(u8, classValue.string, "independent-observer")) return error.CorrelationInvalid;
    const evidence = record.object.get("evidenceRef") orelse return error.CorrelationInvalid;
    if (evidence != .object or evidence.object.count() == 0) return error.CorrelationInvalid;
    _ = try types.validateRef(allocator, evidence, null, false);
}

pub fn mapOntovelaAssertion(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const assertionId = try textField(record, "id");
    _ = try textField(record, "source");
    const stateKind = try textField(record, "stateKind");
    if (!support.contains(&support.WorldStateKinds, stateKind)) return error.CorrelationInvalid;
    var basisStatus: []const u8 = "ready";
    if (record.object.get("basisStatus")) |basisValue| {
        if (basisValue != .string) return error.CorrelationInvalid;
        basisStatus = basisValue.string;
    }
    if (!support.contains(&support.WorldBasisStatuses, basisStatus)) return error.CorrelationInvalid;
    if (std.mem.eql(u8, basisStatus, "ready") and !support.contains(&support.RealBasisAllowedKinds, stateKind)) return error.CorrelationInvalid;
    if (std.mem.eql(u8, stateKind, "observed")) try validateObserved(allocator, record);
    var refRecord = std.json.ObjectMap.empty;
    try refRecord.put(allocator, "id", .{ .string = assertionId });
    const assertionRef = try mapRef(allocator, .{ .string = "ontovela" }, .{ .string = "assertion" }, .{ .object = refRecord }, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "assertionRef", assertionRef);
    try out.put(allocator, "stateKind", .{ .string = stateKind });
    try out.put(allocator, "basisStatus", .{ .string = basisStatus });
    if (record.object.get("evidenceRef")) |evidence| {
        try out.put(allocator, "evidenceRef", try types.validateRef(allocator, evidence, null, true));
    }
    return .{ .object = out };
}

pub fn mapOntovelaEffect(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const effectId = try textField(record, "effectId");
    const stateKind = try textField(record, "stateKind");
    if (!support.contains(&support.WorldStateKinds, stateKind)) return error.CorrelationInvalid;
    if (std.mem.eql(u8, stateKind, "observed")) try validateObserved(allocator, record);
    const evidenceValue = record.object.get("evidenceRef") orelse return error.CorrelationInvalid;
    if (evidenceValue != .object) return error.CorrelationInvalid;
    const evidenceRef = try types.validateRef(allocator, evidenceValue, null, true);
    var effectRecord = std.json.ObjectMap.empty;
    try effectRecord.put(allocator, "id", .{ .string = effectId });
    const effectRef = try mapRef(allocator, .{ .string = "ontovela" }, .{ .string = "effect" }, .{ .object = effectRecord }, false);
    var assertionId: []const u8 = try std.fmt.allocPrint(allocator, "effect:{s}", .{effectId});
    if (record.object.get("assertionId")) |assertionValue| {
        if (truthy(assertionValue)) {
            if (assertionValue != .string) return error.CorrelationInvalid;
            assertionId = assertionValue.string;
        }
    }
    var assertionRecord = std.json.ObjectMap.empty;
    try assertionRecord.put(allocator, "id", .{ .string = assertionId });
    const assertionRef = try mapRef(allocator, .{ .string = "ontovela" }, .{ .string = "assertion" }, .{ .object = assertionRecord }, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "effectRef", effectRef);
    try out.put(allocator, "assertionRef", assertionRef);
    try out.put(allocator, "stateKind", .{ .string = stateKind });
    try out.put(allocator, "evidenceRef", evidenceRef);
    return .{ .object = out };
}

pub fn mapKelivelaRecord(allocator: Allocator, recordValue: Json) !Json {
    if (recordValue != .object) return error.CorrelationInvalid;
    const record = recordValue;
    const kindValue = record.object.get("kind") orelse return error.CorrelationInvalid;
    if (kindValue != .string) return error.CorrelationInvalid;
    var kind: []const u8 = undefined;
    if (std.mem.eql(u8, kindValue.string, "sandbox") or std.mem.eql(u8, kindValue.string, "operation")) {
        kind = kindValue.string;
    } else return error.CorrelationInvalid;
    var mapped = std.json.ObjectMap.empty;
    try mapped.put(allocator, "id", .{ .string = try textField(record, "id") });
    const refNode = try mapRef(allocator, .{ .string = "kelivela" }, .{ .string = kind }, .{ .object = mapped }, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "ref", refNode);
    return .{ .object = out };
}

