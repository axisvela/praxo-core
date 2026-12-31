const std = @import("std");
const corr = @import("mod.zig");
const rv = @import("runner_vectors.zig");

const Allocator = std.mem.Allocator;
const Json = corr.Json;

fn s(text: []const u8) Json {
    return .{ .string = text };
}

fn evidenceRef(allocator: Allocator, source: []const u8, typ: []const u8, id: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "source", s(source));
    try m.put(allocator, "type", s(typ));
    try m.put(allocator, "id", s(id));
    return .{ .object = m };
}

fn linkObj(allocator: Allocator, kind: []const u8, source: []const u8, typ: []const u8, id: []const u8) !Json {
    var target = std.json.ObjectMap.empty;
    try target.put(allocator, "source", s(source));
    try target.put(allocator, "type", s(typ));
    try target.put(allocator, "id", s(id));
    var link = std.json.ObjectMap.empty;
    try link.put(allocator, "type", s(kind));
    try link.put(allocator, "target", .{ .object = target });
    return .{ .object = link };
}

fn retryInput(allocator: Allocator, certainty: []const u8, reconciled: bool, absent: bool) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "effectCertainty", s(certainty));
    if (reconciled) try m.put(allocator, "reconciled", .{ .bool = true });
    if (absent) try m.put(allocator, "effectConfirmedAbsent", .{ .bool = true });
    return .{ .object = m };
}

fn traceParentHeaders(allocator: Allocator, flags: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    const value = try std.fmt.allocPrint(allocator, "00-0123456789abcdef0123456789abcdef-0123456789abcdef-{s}", .{flags});
    try m.put(allocator, "traceparent", s(value));
    return .{ .object = m };
}

fn decisionRef(allocator: Allocator, version: ?[]const u8) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "source", s("aegivela"));
    try m.put(allocator, "type", s("policyDecision"));
    try m.put(allocator, "id", s("dec-1"));
    if (version) |v| try m.put(allocator, "version", s(v));
    return .{ .object = m };
}

fn bitemporalVersions(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    snap = try corr.addDomainRef(allocator, try corr.addDomainRef(allocator, snap, try decisionRef(allocator, "1"), false), try decisionRef(allocator, "2"), false);
    var versions = std.json.Array.init(allocator);
    for (snap.object.get("domainRefs").?.array.items) |refItem| {
        try versions.append(refItem.object.get("version").?);
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "distinctVersions", .{ .integer = @intCast(snap.object.get("domainRefs").?.array.items.len) });
    try out.put(allocator, "versions", .{ .array = versions });
    return .{ .object = out };
}

fn approvalStateChange(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "approved-by", "symbivela", "approval", "appr-1"), false);
    var staleMap = std.json.ObjectMap.empty;
    try staleMap.put(allocator, "id", s("assert-1"));
    try staleMap.put(allocator, "source", s("sensor"));
    try staleMap.put(allocator, "stateKind", s("observed"));
    try staleMap.put(allocator, "basisStatus", s("stale"));
    try staleMap.put(allocator, "sourceVerified", .{ .bool = true });
    try staleMap.put(allocator, "sourceClass", s("independent-observer"));
    try staleMap.put(allocator, "evidenceRef", try evidenceRef(allocator, "kelivela", "receipt", "r-1"));
    const stale = try corr.mapOntovelaAssertion(allocator, .{ .object = staleMap });
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "evaluated-by", "aegivela", "policyEvaluation", "eval-2"), false);
    var linkTypes = std.json.Array.init(allocator);
    for (snap.object.get("causalLinks").?.array.items) |link| try linkTypes.append(link.object.get("type").?);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "basisStatus", stale.object.get("basisStatus").?);
    try out.put(allocator, "linkTypes", .{ .array = linkTypes });
    return .{ .object = out };
}

fn stateKindEffect(allocator: Allocator, data: Json) !Json {
    _ = data;
    var recMap = std.json.ObjectMap.empty;
    try recMap.put(allocator, "effectId", s("effect-1"));
    try recMap.put(allocator, "stateKind", s("simulated"));
    try recMap.put(allocator, "evidenceRef", try evidenceRef(allocator, "kelivela", "receipt", "r-1"));
    const mapped = try corr.mapOntovelaEffect(allocator, .{ .object = recMap });
    const retry = try corr.authorizeRetry(allocator, try retryInput(allocator, "unknown", false, false));
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "stateKind", mapped.object.get("stateKind").?);
    try out.put(allocator, "effectType", mapped.object.get("effectRef").?.object.get("type").?);
    try out.put(allocator, "unknownRetryAllow", retry.object.get("allowRetry").?);
    return .{ .object = out };
}

fn worldIngest(allocator: Allocator, data: Json) !Json {
    _ = data;
    var recMap = std.json.ObjectMap.empty;
    try recMap.put(allocator, "effectId", s("effect-1"));
    try recMap.put(allocator, "stateKind", s("reported"));
    try recMap.put(allocator, "evidenceRef", try evidenceRef(allocator, "kelivela", "receipt", "r-1"));
    const mapped = try corr.mapOntovelaEffect(allocator, .{ .object = recMap });
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    snap = try corr.addDomainRef(allocator, snap, mapped.object.get("effectRef").?, false);
    snap = try corr.addDomainRef(allocator, snap, mapped.object.get("effectRef").?, false);
    const effects = snap.object.get("domainRefs").?.array.items.len;
    snap = try corr.addDomainRef(allocator, snap, try evidenceRef(allocator, "ontovela", "assertion", "effect:effect-1"), false);
    snap = try corr.addDomainRef(allocator, snap, try evidenceRef(allocator, "ontovela", "assertion", "effect:effect-1:alt"), false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "sameEffectCount", .{ .integer = @intCast(effects) });
    try out.put(allocator, "assertionCount", .{ .integer = @intCast(snap.object.get("domainRefs").?.array.items.len - effects) });
    return .{ .object = out };
}

fn traceVsWorld(allocator: Allocator, data: Json) !Json {
    _ = data;
    const decoded = try corr.decodeObservation(allocator, try traceParentHeaders(allocator, "01"));
    var recMap = std.json.ObjectMap.empty;
    try recMap.put(allocator, "id", s("env-1"));
    try recMap.put(allocator, "source", s("symbivela"));
    try recMap.put(allocator, "causation_id", s("env-0"));
    try recMap.put(allocator, "correlation_id", s("corr-1"));
    const envelope = try corr.mapHarmovelaEnvelope(allocator, .{ .object = recMap });
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "traceLinks", .{ .integer = if (decoded.object.get("causalLinks")) |l| @intCast(l.array.items.len) else 0 });
    try out.put(allocator, "causationLinks", .{ .integer = @intCast(envelope.object.get("causalLinks").?.array.items.len) });
    try out.put(allocator, "causationType", envelope.object.get("causalLinks").?.array.items[0].object.get("type").?);
    return .{ .object = out };
}


pub fn runScenario(allocator: Allocator, scenario: []const u8, data: Json) !Json {
    if (std.mem.eql(u8, scenario, "bitemporal_versions")) return bitemporalVersions(allocator, data);
    if (std.mem.eql(u8, scenario, "approval_state_change")) return approvalStateChange(allocator, data);
    if (std.mem.eql(u8, scenario, "state_kind_effect")) return stateKindEffect(allocator, data);
    if (std.mem.eql(u8, scenario, "world_ingest")) return worldIngest(allocator, data);
    if (std.mem.eql(u8, scenario, "trace_vs_world")) return traceVsWorld(allocator, data);
    return error.UnknownCorScenario;
}
