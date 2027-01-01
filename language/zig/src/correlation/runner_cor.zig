const std = @import("std");
const json = @import("../json.zig");
const corr = @import("mod.zig");
const rv = @import("runner_vectors.zig");
const extra = @import("runner_cor_extra.zig");

const Allocator = std.mem.Allocator;
const Json = corr.Json;

fn s(text: []const u8) Json {
    return .{ .string = text };
}

fn jstr(allocator: Allocator, text: []const u8) !Json {
    return .{ .string = try allocator.dupe(u8, text) };
}

fn codeOfResult(result: anyerror!Json) ![]const u8 {
    if (result) |_| {
        return "ok";
    } else |err| {
        return rv.errorCode(err) orelse return err;
    }
}

fn opt(node: Json, key: []const u8) ?Json {
    return rv.opt(node, key);
}

fn concurrentRuns(allocator: Allocator, data: Json) !Json {
    var runs = std.json.Array.init(allocator);
    var actions = std.json.Array.init(allocator);
    var attempts = std.json.Array.init(allocator);
    var sessions = std.json.Array.init(allocator);
    var seenRuns = std.StringHashMap(void).init(allocator);
    var seenAttempts = std.StringHashMap(void).init(allocator);
    var distinct = true;
    const rows = opt(data, "runs").?.array.items;
    for (rows) |row| {
        var snap = try corr.startRun(allocator, null, opt(row, "id").?, opt(row, "session"), null);
        snap = try corr.startAction(allocator, snap, opt(row, "action").?);
        snap = try corr.startAttempt(allocator, snap, opt(row, "attempt").?);
        const rid = corr.support.stringField(snap, "runId");
        const aid = corr.support.stringField(snap, "actionId");
        const tid = corr.support.stringField(snap, "attemptId");
        const sid = corr.support.stringField(snap, "sessionId");
        if (seenRuns.contains(rid)) distinct = false;
        if (seenAttempts.contains(tid)) distinct = false;
        try seenRuns.put(rid, {});
        try seenAttempts.put(tid, {});
        try runs.append(s(rid));
        try actions.append(s(aid));
        try attempts.append(s(tid));
        try sessions.append(s(sid));
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "runIds", .{ .array = runs });
    try out.put(allocator, "actionIds", .{ .array = actions });
    try out.put(allocator, "attemptIds", .{ .array = attempts });
    try out.put(allocator, "sessions", .{ .array = sessions });
    try out.put(allocator, "distinct", .{ .bool = distinct });
    return .{ .object = out };
}

fn sameAction(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    snap = try corr.startAction(allocator, snap, s("action-1"));
    var first = try corr.startAttempt(allocator, snap, s("att-1"));
    first = try corr.addCausalLink(allocator, first, .{ .object = blk: {
        var o = std.json.ObjectMap.empty;
        try o.put(allocator, "type", s("evaluated-by"));
        try o.put(allocator, "target", try evalTarget(allocator, "eval-1"));
        break :blk o;
    } }, false);
    var second = try corr.startAttempt(allocator, first, s("att-2"));
    second = try corr.addCausalLink(allocator, second, .{ .object = blk: {
        var o = std.json.ObjectMap.empty;
        try o.put(allocator, "type", s("evaluated-by"));
        try o.put(allocator, "target", try evalTarget(allocator, "eval-2"));
        break :blk o;
    } }, false);
    var ids = std.json.Array.init(allocator);
    for (second.object.get("causalLinks").?.array.items) |link| {
        try ids.append(link.object.get("target").?.object.get("id").?);
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "actionId", second.object.get("actionId").?);
    try out.put(allocator, "attemptIds", .{ .array = blk: {
        var a = std.json.Array.init(allocator);
        try a.append(first.object.get("attemptId").?);
        try a.append(second.object.get("attemptId").?);
        break :blk a;
    } });
    try out.put(allocator, "evaluationIds", .{ .array = ids });
    return .{ .object = out };
}

fn evalTarget(allocator: Allocator, id: []const u8) !Json {
    var target = std.json.ObjectMap.empty;
    try target.put(allocator, "source", s("aegivela"));
    try target.put(allocator, "type", s("policyEvaluation"));
    try target.put(allocator, "id", s(id));
    return .{ .object = target };
}

fn delegationFanIn(allocator: Allocator, data: Json) !Json {
    const root = try corr.startRun(allocator, null, opt(data, "root").?, null, null);
    var children = std.array_list.Managed(Json).init(allocator);
    for (opt(data, "children").?.array.items) |child| {
        try children.append(try corr.startRun(allocator, root, child, null, null));
    }
    var joined = root;
    for (children.items) |child| {
        var link = std.json.ObjectMap.empty;
        try link.put(allocator, "type", s("links-run"));
        var target = std.json.ObjectMap.empty;
        try target.put(allocator, "source", s("praxo-core"));
        try target.put(allocator, "type", s("run"));
        try target.put(allocator, "id", child.object.get("runId").?);
        try link.put(allocator, "target", .{ .object = target });
        joined = try corr.addCausalLink(allocator, joined, .{ .object = link }, false);
    }
    var parentIds = std.json.Array.init(allocator);
    var rootIds = std.json.Array.init(allocator);
    for (children.items) |child| {
        try parentIds.append(child.object.get("parentRunId").?);
        try rootIds.append(child.object.get("rootRunId").?);
    }
    var joinTargets = std.json.Array.init(allocator);
    for (joined.object.get("causalLinks").?.array.items) |link| {
        try joinTargets.append(link.object.get("target").?.object.get("id").?);
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "parentRunIds", .{ .array = parentIds });
    try out.put(allocator, "rootRunIds", .{ .array = rootIds });
    try out.put(allocator, "joinTargets", .{ .array = joinTargets });
    return .{ .object = out };
}

fn workerRetryResume(allocator: Allocator, data: Json) !Json {
    _ = data;
    var parentMap = std.json.ObjectMap.empty;
    try parentMap.put(allocator, "runId", s("run-parent"));
    try parentMap.put(allocator, "rootRunId", s("run-parent"));
    try parentMap.put(allocator, "sessionId", s("sess-1"));
    var scope = std.json.ObjectMap.empty;
    try scope.put(allocator, "source", s("host"));
    try scope.put(allocator, "type", s("scope"));
    try scope.put(allocator, "id", s("scope-1"));
    try scope.put(allocator, "verified", .{ .bool = true });
    try parentMap.put(allocator, "scopeRef", .{ .object = scope });
    try parentMap.put(allocator, "attemptId", s("attempt-old"));
    const parent = try corr.validateSnapshot(allocator, .{ .object = parentMap }, false);
    const encoded = try corr.encodeWorker(allocator, parent);
    const adopted = try corr.adoptWorkerContext(allocator, .{ .string = encoded }, s("run-worker"), null, null);
    const attempt = try corr.startAttempt(allocator, try corr.startAction(allocator, adopted, s("action-worker")), s("att-worker"));
    var checkpoint = std.json.ObjectMap.empty;
    try checkpoint.put(allocator, "source", s("store"));
    try checkpoint.put(allocator, "type", s("checkpoint"));
    try checkpoint.put(allocator, "id", s("ckpt-w"));
    const resumed = try corr.resumeRun(allocator, attempt, s("run-worker-resumed"), .{ .object = checkpoint }, null, null);
    var linkTypes = std.json.Array.init(allocator);
    for (adopted.object.get("causalLinks").?.array.items) |link| {
        try linkTypes.append(link.object.get("type").?);
    }
    var resumedTypes = std.json.Array.init(allocator);
    for (resumed.object.get("causalLinks").?.array.items) |link| {
        try resumedTypes.append(link.object.get("type").?);
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "localRun", adopted.object.get("runId").?);
    try out.put(allocator, "localRoot", adopted.object.get("rootRunId").?);
    try out.put(allocator, "attemptIdPreserved", .{ .bool = adopted.object.get("attemptId") != null });
    try out.put(allocator, "linkTypes", .{ .array = linkTypes });
    try out.put(allocator, "resumedRun", resumed.object.get("runId").?);
    try out.put(allocator, "resumedTypes", .{ .array = resumedTypes });
    try out.put(allocator, "oldAttemptVisible", .{ .bool = resumed.object.get("attemptId") != null });
    return .{ .object = out };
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

fn humanVsPolicy(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "authorized-by", "aegivela", "policyDecision", "dec-1"), false);
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "approved-by", "symbivela", "approval", "appr-1"), false);
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "human-decided-by", "symbivela", "humanDecision", "hd-1"), false);
    var linkTypes = std.json.Array.init(allocator);
    var targetTypes = std.json.Array.init(allocator);
    for (snap.object.get("causalLinks").?.array.items) |link| {
        try linkTypes.append(link.object.get("type").?);
        try targetTypes.append(link.object.get("target").?.object.get("type").?);
    }
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "linkTypes", .{ .array = linkTypes });
    try out.put(allocator, "targetTypes", .{ .array = targetTypes });
    return .{ .object = out };
}

fn retryInput(allocator: Allocator, certainty: []const u8, reconciled: bool, absent: bool) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "effectCertainty", s(certainty));
    if (reconciled) try m.put(allocator, "reconciled", .{ .bool = true });
    if (absent) try m.put(allocator, "effectConfirmedAbsent", .{ .bool = true });
    return .{ .object = m };
}

fn effectUnknown(allocator: Allocator, data: Json) !Json {
    _ = data;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "unknown", try corr.authorizeRetry(allocator, try retryInput(allocator, "unknown", false, false)));
    try out.put(allocator, "reconciled", try corr.authorizeRetry(allocator, try retryInput(allocator, "unknown", true, true)));
    try out.put(allocator, "committed", try corr.authorizeRetry(allocator, try retryInput(allocator, "committed", false, false)));
    return .{ .object = out };
}

fn otelOff(allocator: Allocator, data: Json) !Json {
    _ = data;
    var headers = std.json.ObjectMap.empty;
    try headers.put(allocator, "baggage", s("tenant=secret"));
    const missing = try codeOfResult(corr.decodeObservation(allocator, .{ .object = headers }));
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "observes", "kelivela", "receipt", "r-1"), false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "missingTrace", s(missing));
    try out.put(allocator, "linkCount", .{ .integer = @intCast(snap.object.get("causalLinks").?.array.items.len) });
    try out.put(allocator, "observationRequired", .{ .bool = false });
    return .{ .object = out };
}

fn forgedIdentity(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snapMap = std.json.ObjectMap.empty;
    try snapMap.put(allocator, "runId", s("run-1"));
    try snapMap.put(allocator, "tenantId", s("forged"));
    const unknown = try codeOfResult(corr.validateSnapshot(allocator, .{ .object = snapMap }, false));
    var zero = std.array_list.Managed(u8).init(allocator);
    for (0..32) |_| try zero.append('0');
    for (0..16) |_| try zero.append('1');
    const traceParent = try std.fmt.allocPrint(allocator, "00-{s}-{s}-01", .{ zero.items[0..32], zero.items[32..48] });
    var obsHeaders = std.json.ObjectMap.empty;
    try obsHeaders.put(allocator, "traceparent", s(traceParent));
    const missing = try codeOfResult(corr.decodeObservation(allocator, .{ .object = obsHeaders }));
    var refMap = std.json.ObjectMap.empty;
    try refMap.put(allocator, "source", s("host"));
    try refMap.put(allocator, "type", s("scope"));
    try refMap.put(allocator, "id", s("scope-1"));
    try refMap.put(allocator, "verified", .{ .bool = true });
    const refNode = try corr.validateRef(allocator, .{ .object = refMap }, null, true);
    var decodeMap = std.json.ObjectMap.empty;
    try decodeMap.put(allocator, "traceparent", s("00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"));
    try decodeMap.put(allocator, "baggage", s("tenant=forged"));
    const decoded = try corr.decodeObservation(allocator, .{ .object = decodeMap });
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "unknownField", s(unknown));
    try out.put(allocator, "forgedTrace", s(missing));
    try out.put(allocator, "verified", refNode.object.get("verified").?);
    try out.put(allocator, "baggageDropped", .{ .bool = decoded.object.get("baggage") == null });
    return .{ .object = out };
}

fn duplicateEvents(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    const link = try linkObj(allocator, "observes", "kelivela", "receipt", "r-1");
    var refMap = std.json.ObjectMap.empty;
    try refMap.put(allocator, "source", s("ontovela"));
    try refMap.put(allocator, "type", s("assertion"));
    try refMap.put(allocator, "id", s("a-1"));
    const refNode: Json = .{ .object = refMap };
    snap = try corr.addCausalLink(allocator, snap, link, false);
    snap = try corr.addCausalLink(allocator, snap, link, false);
    snap = try corr.addDomainRef(allocator, snap, refNode, false);
    snap = try corr.addDomainRef(allocator, snap, refNode, false);
    const duplicateLinks = snap.object.get("causalLinks").?.array.items.len;
    const duplicateRefs = snap.object.get("domainRefs").?.array.items.len;
    snap = try corr.addCausalLink(allocator, snap, try linkObj(allocator, "observes", "ontovela", "assertion", "a-late"), false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "duplicateLinks", .{ .integer = @intCast(duplicateLinks) });
    try out.put(allocator, "duplicateRefs", .{ .integer = @intCast(duplicateRefs) });
    try out.put(allocator, "afterLateLink", .{ .integer = @intCast(snap.object.get("causalLinks").?.array.items.len) });
    return .{ .object = out };
}

fn evidenceRef(allocator: Allocator, source: []const u8, typ: []const u8, id: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "source", s(source));
    try m.put(allocator, "type", s(typ));
    try m.put(allocator, "id", s(id));
    return .{ .object = m };
}

fn kelivelaCancel(allocator: Allocator, data: Json) !Json {
    _ = data;
    var recMap = std.json.ObjectMap.empty;
    try recMap.put(allocator, "effectId", s("effect-1"));
    try recMap.put(allocator, "stateKind", s("inferred"));
    try recMap.put(allocator, "effectCertainty", s("unknown"));
    try recMap.put(allocator, "evidenceRef", try evidenceRef(allocator, "kelivela", "receipt", "rcpt-1"));
    try recMap.put(allocator, "cancelRequested", .{ .bool = true });
    try recMap.put(allocator, "cleanupConfirmed", .{ .bool = false });
    const mapped = try corr.mapOntovelaEffect(allocator, .{ .object = recMap });
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "stateKind", mapped.object.get("stateKind").?);
    try out.put(allocator, "effectType", mapped.object.get("effectRef").?.object.get("type").?);
    try out.put(allocator, "reportedStopped", .{ .bool = false });
    return .{ .object = out };
}

fn crossLanguageModel(allocator: Allocator, data: Json) !Json {
    _ = data;
    var firstMap = std.json.ObjectMap.empty;
    try firstMap.put(allocator, "runId", s("run-1"));
    try firstMap.put(allocator, "rootRunId", s("run-1"));
    try firstMap.put(allocator, "sessionId", s("s-1"));
    var secondMap = std.json.ObjectMap.empty;
    try secondMap.put(allocator, "sessionId", s("s-1"));
    try secondMap.put(allocator, "rootRunId", s("run-1"));
    try secondMap.put(allocator, "runId", s("run-1"));
    const first: Json = .{ .object = firstMap };
    const second: Json = .{ .object = secondMap };
    const canonicalSame = std.mem.eql(u8, try corr.canonicalJson(allocator, try corr.validateSnapshot(allocator, first, false)),
        try corr.canonicalJson(allocator, try corr.validateSnapshot(allocator, second, false)));
    const projectionSame = json.equals(try corr.project(allocator, first, false, false), try corr.project(allocator, second, false, false));
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "canonicalStable", .{ .bool = canonicalSame });
    try out.put(allocator, "projectionStable", .{ .bool = projectionSame });
    try out.put(allocator, "nativeParityClaimed", .{ .bool = false });
    return .{ .object = out };
}

fn traceParentHeaders(allocator: Allocator, flags: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    const value = try std.fmt.allocPrint(allocator, "00-0123456789abcdef0123456789abcdef-0123456789abcdef-{s}", .{flags});
    try m.put(allocator, "traceparent", s(value));
    return .{ .object = m };
}

fn samplingUnknown(allocator: Allocator, data: Json) !Json {
    _ = data;
    const unsampled = try corr.decodeObservation(allocator, try traceParentHeaders(allocator, "00"));
    const sampled = try corr.decodeObservation(allocator, try traceParentHeaders(allocator, "01"));
    const retry = try corr.authorizeRetry(allocator, try retryInput(allocator, "unknown", false, false));
    var sampledArr = std.json.Array.init(allocator);
    try sampledArr.append(unsampled.object.get("sampled").?);
    try sampledArr.append(sampled.object.get("sampled").?);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "unsampledTraceValid", .{ .bool = std.mem.eql(u8, unsampled.object.get("traceId").?.string, "0123456789abcdef0123456789abcdef") });
    try out.put(allocator, "sampled", .{ .array = sampledArr });
    try out.put(allocator, "unknownRetryAllow", retry.object.get("allowRetry").?);
    return .{ .object = out };
}

fn otlpPayload(allocator: Allocator, data: Json) !Json {
    _ = data;
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "status", s("not-run-in-core-model"));
    try out.put(allocator, "requires", s("adapter lifecycle OTLP collector harness"));
    return .{ .object = out };
}

fn missingContext(allocator: Allocator, data: Json) !Json {
    _ = data;
    const observation = try codeOfResult(corr.decodeObservation(allocator, .{ .object = .empty }));
    const worker = try codeOfResult(corr.decodeWorker(allocator, s("{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}")));
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "observation", s(observation));
    try out.put(allocator, "worker", s(worker));
    return .{ .object = out };
}

fn eidovelaInput(allocator: Allocator, issuer: []const u8, namespace: []const u8, subject: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "issuer", s(issuer));
    try m.put(allocator, "namespace", s(namespace));
    var sub = std.json.ObjectMap.empty;
    try sub.put(allocator, "id", s(subject));
    try m.put(allocator, "subjectRef", .{ .object = sub });
    return .{ .object = m };
}

fn identitySeparation(allocator: Allocator, data: Json) !Json {
    _ = data;
    const first = try corr.mapEidovelaContext(allocator, try eidovelaInput(allocator, "https://idp-a.example", "ns-a", "agent-1"), s("v3"));
    const second = try corr.mapEidovelaContext(allocator, try eidovelaInput(allocator, "https://idp-b.example", "ns-b", "agent-1"), s("v3"));
    var issuers = std.json.Array.init(allocator);
    try issuers.append(first.object.get("issuer").?);
    try issuers.append(second.object.get("issuer").?);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "distinct", .{ .bool = !std.mem.eql(u8, first.object.get("principalRef").?.object.get("id").?.string, second.object.get("principalRef").?.object.get("id").?.string) });
    try out.put(allocator, "issuers", .{ .array = issuers });
    return .{ .object = out };
}

fn agentRefRecord(allocator: Allocator, version: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "id", s("agent-1"));
    try m.put(allocator, "version", s(version));
    return .{ .object = m };
}

fn epochChange(allocator: Allocator, data: Json) !Json {
    _ = data;
    const first = try corr.mapRef(allocator, s("nomivela"), s("registryAgent"), try agentRefRecord(allocator, "epoch-1"), false);
    const second = try corr.mapRef(allocator, s("nomivela"), s("registryAgent"), try agentRefRecord(allocator, "epoch-2"), false);
    const snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    const action = try corr.startAction(allocator, snap, s("action-1"));
    const att1 = try corr.startAttempt(allocator, action, s("att-1"));
    const att2 = try corr.startAttempt(allocator, att1, s("att-2"));
    var attempts = std.json.Array.init(allocator);
    try attempts.append(att1.object.get("attemptId").?);
    try attempts.append(att2.object.get("attemptId").?);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "distinctEpochRefs", .{ .integer = if (!corr.refKeyEqual(first, second)) 1 else 0 });
    try out.put(allocator, "attempts", .{ .array = attempts });
    return .{ .object = out };
}

fn nomivelaEvidence(allocator: Allocator, data: Json) !Json {
    _ = data;
    var snap = try corr.startRun(allocator, null, s("run-1"), null, null);
    var oneMap = std.json.ObjectMap.empty;
    try oneMap.put(allocator, "source", s("registry-a"));
    try oneMap.put(allocator, "correlationId", s("c-1"));
    var twoMap = std.json.ObjectMap.empty;
    try twoMap.put(allocator, "source", s("registry-b"));
    try twoMap.put(allocator, "correlationId", s("c-1"));
    const one = try corr.mapNomivelaEvidence(allocator, .{ .object = oneMap });
    const two = try corr.mapNomivelaEvidence(allocator, .{ .object = twoMap });
    snap = try corr.addDomainRef(allocator, try corr.addDomainRef(allocator, snap, one, false), two, false);
    const distinct = snap.object.get("domainRefs").?.array.items.len;
    snap = try corr.addDomainRef(allocator, snap, one, false);
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "distinctFacts", .{ .integer = @intCast(distinct) });
    try out.put(allocator, "redeliveryCount", .{ .integer = @intCast(snap.object.get("domainRefs").?.array.items.len - 1) });
    return .{ .object = out };
}

fn eidovelaProfiles(allocator: Allocator, data: Json) !Json {
    _ = data;
    const v3 = try corr.mapEidovelaContext(allocator, try eidovelaInput(allocator, "idp", "ns-1", "user-1"), s("v3"));
    var v2Map = std.json.ObjectMap.empty;
    try v2Map.put(allocator, "issuer", s("idp"));
    try v2Map.put(allocator, "subjectRef", s("user-1"));
    try v2Map.put(allocator, "tenant_id", s("legacy"));
    const v2 = try corr.mapEidovelaContext(allocator, .{ .object = v2Map }, s("v2"));
    var rejectMap = try eidovelaInput(allocator, "idp", "ns-1", "user-1");
    try rejectMap.object.put(allocator, "tenant_id", s("legacy"));
    const rejected = try codeOfResult(corr.mapEidovelaContext(allocator, rejectMap, s("v3")));
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "v3Namespace", v3.object.get("namespace").?);
    try out.put(allocator, "v2Namespace", v2.object.get("namespace").?);
    try out.put(allocator, "v2RawTenant", v2.object.get("rawTenantClaim").?);
    try out.put(allocator, "v3LegacyRejected", s(rejected));
    return .{ .object = out };
}

fn mapIdRecord(allocator: Allocator, id: []const u8) !Json {
    var m = std.json.ObjectMap.empty;
    try m.put(allocator, "id", s(id));
    return .{ .object = m };
}

fn ontovelaTwinAgent(allocator: Allocator, data: Json) !Json {
    _ = data;
    const twin = try corr.mapRef(allocator, s("ontovela"), s("twin"), try mapIdRecord(allocator, "agent-1"), false);
    const agent = try corr.mapRef(allocator, s("nomivela"), s("registryAgent"), try mapIdRecord(allocator, "agent-1"), false);
    var observedMap = std.json.ObjectMap.empty;
    try observedMap.put(allocator, "id", s("assert-1"));
    try observedMap.put(allocator, "source", s("unverified"));
    try observedMap.put(allocator, "stateKind", s("observed"));
    try observedMap.put(allocator, "sourceVerified", .{ .bool = false });
    try observedMap.put(allocator, "sourceClass", s("independent-observer"));
    try observedMap.put(allocator, "evidenceRef", try evidenceRef(allocator, "kelivela", "receipt", "r-1"));
    const observed = try codeOfResult(corr.mapOntovelaAssertion(allocator, .{ .object = observedMap }));
    var out = std.json.ObjectMap.empty;
    try out.put(allocator, "refsDistinct", .{ .bool = !corr.refKeyEqual(twin, agent) });
    try out.put(allocator, "unauthorizedObserved", s(observed));
    return .{ .object = out };
}

pub fn runScenario(allocator: Allocator, scenario: []const u8, data: Json) !Json {
    if (std.mem.eql(u8, scenario, "bitemporal_versions") or
        std.mem.eql(u8, scenario, "approval_state_change") or
        std.mem.eql(u8, scenario, "state_kind_effect") or
        std.mem.eql(u8, scenario, "world_ingest") or
        std.mem.eql(u8, scenario, "trace_vs_world"))
        return extra.runScenario(allocator, scenario, data);
    const empty = Json{ .object = .empty };
    _ = empty;
    if (std.mem.eql(u8, scenario, "concurrent_runs")) return concurrentRuns(allocator, data);
    if (std.mem.eql(u8, scenario, "same_action")) return sameAction(allocator, data);
    if (std.mem.eql(u8, scenario, "delegation_fan_in")) return delegationFanIn(allocator, data);
    if (std.mem.eql(u8, scenario, "worker_retry_resume")) return workerRetryResume(allocator, data);
    if (std.mem.eql(u8, scenario, "human_vs_policy")) return humanVsPolicy(allocator, data);
    if (std.mem.eql(u8, scenario, "effect_unknown")) return effectUnknown(allocator, data);
    if (std.mem.eql(u8, scenario, "otel_off")) return otelOff(allocator, data);
    if (std.mem.eql(u8, scenario, "forged_identity")) return forgedIdentity(allocator, data);
    if (std.mem.eql(u8, scenario, "duplicate_events")) return duplicateEvents(allocator, data);
    if (std.mem.eql(u8, scenario, "kelivela_cancel")) return kelivelaCancel(allocator, data);
    if (std.mem.eql(u8, scenario, "cross_language_model")) return crossLanguageModel(allocator, data);
    if (std.mem.eql(u8, scenario, "sampling_unknown")) return samplingUnknown(allocator, data);
    if (std.mem.eql(u8, scenario, "otlp_payload")) return otlpPayload(allocator, data);
    if (std.mem.eql(u8, scenario, "missing_context")) return missingContext(allocator, data);
    if (std.mem.eql(u8, scenario, "identity_separation")) return identitySeparation(allocator, data);
    if (std.mem.eql(u8, scenario, "epoch_change")) return epochChange(allocator, data);
    if (std.mem.eql(u8, scenario, "nomivela_evidence")) return nomivelaEvidence(allocator, data);
    if (std.mem.eql(u8, scenario, "eidovela_profiles")) return eidovelaProfiles(allocator, data);
    if (std.mem.eql(u8, scenario, "ontovela_twin_agent")) return ontovelaTwinAgent(allocator, data);
    return error.UnknownCorScenario;
}