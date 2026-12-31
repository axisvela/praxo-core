const std = @import("std");
const json = @import("../json.zig");
const corr = @import("mod.zig");

const Allocator = std.mem.Allocator;
const Json = corr.Json;

pub fn opt(node: Json, key: []const u8) ?Json {
    if (node != .object) return null;
    return node.object.get(key);
}

pub fn optNonNull(node: Json, key: []const u8) ?Json {
    const value = opt(node, key) orelse return null;
    if (value == .null) return null;
    return value;
}

pub fn boolField(node: Json, key: []const u8, fallback: bool) bool {
    const value = opt(node, key) orelse return fallback;
    if (value != .bool) return fallback;
    return value.bool;
}

pub fn errorCode(err: anyerror) ?[]const u8 {
    return switch (err) {
        error.CorrelationInvalid => corr.ErrorCodeInvalid,
        error.CorrelationConflict => corr.ErrorCodeConflict,
        else => null,
    };
}

fn stringJson(allocator: Allocator, text: []const u8) !Json {
    return .{ .string = try allocator.dupe(u8, text) };
}

pub fn dispatch(allocator: Allocator, op: []const u8, data: Json) !Json {
    if (std.mem.eql(u8, op, "validate")) {
        return corr.validateSnapshot(allocator, opt(data, "snapshot") orelse .{ .null = {} }, boolField(data, "untrusted", false));
    }
    if (std.mem.eql(u8, op, "start_run")) {
        return corr.startRun(allocator, opt(data, "parent"), opt(data, "run_id") orelse .{ .null = {} },
            optNonNull(data, "session_id"), optNonNull(data, "host"));
    }
    if (std.mem.eql(u8, op, "start_action")) {
        return corr.startAction(allocator, opt(data, "snapshot") orelse .{ .null = {} }, opt(data, "action_id") orelse .{ .null = {} });
    }
    if (std.mem.eql(u8, op, "start_attempt")) {
        return corr.startAttempt(allocator, opt(data, "snapshot") orelse .{ .null = {} }, opt(data, "attempt_id") orelse .{ .null = {} });
    }
    if (std.mem.eql(u8, op, "authorize_retry")) return corr.authorizeRetry(allocator, data);
    if (std.mem.eql(u8, op, "resume_run")) {
        const relation: ?Json = if (data == .object) data.object.get("relation") else null;
        return corr.resumeRun(allocator, opt(data, "previous") orelse .{ .null = {} },
            opt(data, "new_run_id") orelse .{ .null = {} }, optNonNull(data, "checkpoint_ref"),
            relation, optNonNull(data, "host_scope_ref"));
    }
    if (std.mem.eql(u8, op, "add_causal_link")) {
        return corr.addCausalLink(allocator, opt(data, "snapshot") orelse .{ .null = {} },
            opt(data, "link") orelse .{ .null = {} }, boolField(data, "untrusted", false));
    }
    if (std.mem.eql(u8, op, "add_domain_ref")) {
        return corr.addDomainRef(allocator, opt(data, "snapshot") orelse .{ .null = {} },
            opt(data, "ref") orelse .{ .null = {} }, boolField(data, "untrusted", false));
    }
    if (std.mem.eql(u8, op, "resolve_context")) {
        return corr.resolveContext(allocator, opt(data, "explicit"), opt(data, "ambient"), boolField(data, "untrusted_explicit", false));
    }
    if (std.mem.eql(u8, op, "project")) {
        return corr.project(allocator, opt(data, "snapshot") orelse .{ .null = {} },
            boolField(data, "include_scope_ref", false), boolField(data, "include_domain_refs", false));
    }
    if (std.mem.eql(u8, op, "validate_traceparent")) return corr.validateTraceParent(allocator, data);
    if (std.mem.eql(u8, op, "format_traceparent")) {
        const flags = if (data == .object) (data.object.get("flags") orelse Json{ .string = "01" }) else Json{ .string = "01" };
        const text = try corr.formatTraceParent(allocator, opt(data, "trace_id"), opt(data, "span_id"), flags);
        return stringJson(allocator, text);
    }
    if (std.mem.eql(u8, op, "validate_tracestate")) return corr.validateTraceStateJson(allocator, data);
    if (std.mem.eql(u8, op, "encode_observation")) {
        const flags = if (data == .object) (data.object.get("flags") orelse Json{ .string = "01" }) else Json{ .string = "01" };
        return corr.encodeObservation(allocator, opt(data, "trace_id"), opt(data, "span_id"),
            flags, opt(data, "tracestate"), opt(data, "traceparent"));
    }
    if (std.mem.eql(u8, op, "decode_observation")) return corr.decodeObservation(allocator, data);
    if (std.mem.eql(u8, op, "encode_envelope")) return corr.encodeEnvelope(allocator, opt(data, "snapshot") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "decode_envelope")) return corr.decodeEnvelope(allocator, data);
    if (std.mem.eql(u8, op, "encode_worker")) {
        const text = try corr.encodeWorker(allocator, opt(data, "snapshot") orelse .{ .null = {} });
        return stringJson(allocator, text);
    }
    if (std.mem.eql(u8, op, "decode_worker")) return corr.decodeWorker(allocator, opt(data, "payload") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "encode_mcp_meta")) return corr.encodeMcpMeta(allocator, opt(data, "snapshot") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "decode_mcp_meta")) return corr.decodeMcpMeta(allocator, data);
    if (std.mem.eql(u8, op, "adopt_worker_context")) {
        return corr.adoptWorkerContext(allocator, opt(data, "payload") orelse .{ .null = {} },
            opt(data, "local_run_id") orelse .{ .null = {} }, optNonNull(data, "session_id"), optNonNull(data, "host_scope_ref"));
    }
    if (std.mem.eql(u8, op, "adopt_mcp_context")) {
        return corr.adoptMcpContext(allocator, opt(data, "meta") orelse .{ .null = {} },
            opt(data, "local_run_id") orelse .{ .null = {} }, optNonNull(data, "session_id"), optNonNull(data, "host_scope_ref"));
    }
    if (std.mem.eql(u8, op, "map_ref")) {
        return corr.mapRef(allocator, opt(data, "product") orelse .{ .null = {} }, opt(data, "kind") orelse .{ .null = {} },
            opt(data, "record") orelse .{ .null = {} }, boolField(data, "trusted", false));
    }
    if (std.mem.eql(u8, op, "map_nomivela_evidence")) return corr.mapNomivelaEvidence(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_eidovela_context")) {
        return corr.mapEidovelaContext(allocator, opt(data, "record") orelse .{ .null = {} }, opt(data, "profile") orelse .{ .null = {} });
    }
    if (std.mem.eql(u8, op, "map_symbivela_record")) return corr.mapSymbivelaRecord(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_rheovela_record")) return corr.mapRheovelaRecord(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_aegivela_record")) return corr.mapAegivelaRecord(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_harmovela_envelope")) return corr.mapHarmovelaEnvelope(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_ontovela_assertion")) return corr.mapOntovelaAssertion(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_ontovela_effect")) return corr.mapOntovelaEffect(allocator, opt(data, "record") orelse .{ .null = {} });
    if (std.mem.eql(u8, op, "map_kelivela_record")) return corr.mapKelivelaRecord(allocator, opt(data, "record") orelse .{ .null = {} });
    return error.UnknownVectorOp;
}

pub fn executeCase(allocator: Allocator, case: Json) !Json {
    if (case != .object) return error.InvalidFixture;
    const opValue = case.object.get("op") orelse Json{ .null = {} };
    if (opValue != .string) return error.InvalidFixture;
    const data = case.object.get("input") orelse Json{ .null = {} };
    var out = std.json.ObjectMap.empty;
    const result = dispatch(allocator, opValue.string, data) catch |err| {
        const code = errorCode(err) orelse {
            if (err == error.UnknownVectorOp) return error.UnknownVectorOp;
            return err;
        };
        try out.put(allocator, "ok", .{ .bool = false });
        try out.put(allocator, "code", .{ .string = code });
        return .{ .object = out };
    };
    try out.put(allocator, "ok", .{ .bool = true });
    try out.put(allocator, "result", result);
    return .{ .object = out };
}
