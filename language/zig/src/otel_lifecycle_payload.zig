const std = @import("std");
const json = @import("json.zig");
const lifecycle = @import("lifecycle.zig");
const Allocator = std.mem.Allocator;
const Json = json.Json;

fn object(a: Allocator, keys: []const []const u8, values: []const Json) !Json {
    var map = std.json.ObjectMap.empty;
    for (keys, values) |key, value| try map.put(a, key, value);
    return .{ .object = map };
}
fn array(a: Allocator, values: []const Json) !Json {
    var items = std.json.Array.init(a);
    try items.appendSlice(values);
    return .{ .array = items };
}
fn text(value: []const u8) Json {
    return .{ .string = value };
}
fn attribute(a: Allocator, key: []const u8, value: []const u8) !Json {
    return object(a, &.{ "key", "value" }, &.{ text(key), try object(a, &.{"stringValue"}, &.{text(value)}) });
}
fn stamp(a: Allocator, value: i96) !Json {
    return text(try std.fmt.allocPrint(a, "{d}", .{@max(0, value)}));
}
fn spanId(a: Allocator, id: u64) ![]const u8 {
    return std.fmt.allocPrint(a, "{x:0>16}", .{id});
}

pub fn traces(a: Allocator, event: lifecycle.Event, options: anytype) ![]u8 {
    const trace_id = if (options.traceparent) |parent| parent[3..35] else try std.fmt.allocPrint(a, "{x:0>16}{x:0>16}", .{
        event.trace_key, event.root_id,
    });
    var attrs = std.json.Array.init(a);
    try attrs.append(try attribute(a, "praxo.outcome", @tagName(event.outcome)));
    if (options.include_correlation_ids) {
        try attrs.append(try attribute(a, "praxo.run.id", event.run_id));
        try attrs.append(try attribute(a, "praxo.session.id", event.session_id));
    }
    var links = std.json.Array.init(a);
    for (options.links) |link| try links.append(try object(a, &.{ "traceId", "spanId", "flags" }, &.{
        text(link[3..35]), text(link[36..52]), .{ .integer = try std.fmt.parseInt(u8, link[53..55], 16) },
    }));
    const status: i64 = switch (event.outcome) {
        .completed => 1,
        .failed, .timeout, .cancelled => 2,
        else => 0,
    };
    const parent_id = if (event.parent_id != 0) try spanId(a, event.parent_id) else if (options.traceparent) |parent| parent[36..52] else "";
    const span = try object(a, &.{
        "traceId", "spanId", "parentSpanId", "name", "kind", "startTimeUnixNano", "endTimeUnixNano", "attributes", "status", "links", "traceState", "flags",
    }, &.{
        text(trace_id), text(try spanId(a, event.id)), text(parent_id), text(lifecycle.spanName(event.kind)), .{ .integer = 1 },
        try stamp(a, event.at_ns - event.duration_ns), try stamp(a, event.at_ns), .{ .array = attrs },
        try object(a, &.{"code"}, &.{.{ .integer = status }}), .{ .array = links }, text(options.tracestate orelse ""),
        .{ .integer = if (options.traceparent) |parent| try std.fmt.parseInt(u8, parent[53..55], 16) else 1 },
    });
    const scope = try object(a, &.{"spans"}, &.{try array(a, &.{span})});
    const resource = try object(a, &.{"scopeSpans"}, &.{try array(a, &.{scope})});
    return json.stringify(a, try object(a, &.{"resourceSpans"}, &.{try array(a, &.{resource})}));
}

fn labels(a: Allocator, event: lifecycle.Event) !Json {
    const category = switch (event.outcome) {
        .completed => "none",
        .policy_denied => "authorization",
        .cancelled => "cancelled",
        .timeout => "timeout",
        else => "internal",
    };
    const code = switch (event.outcome) {
        .completed => "OK",
        .policy_denied => "POLICY_DENIED",
        .cancelled => "CANCELLED",
        .timeout => "TIMEOUT",
        else => "INTERNAL",
    };
    return array(a, &.{
        try attribute(a, "code", code), try attribute(a, "category", category), try attribute(a, "operation", lifecycle.spanName(event.kind)),
    });
}

fn counter(a: Allocator, name: []const u8, event: lifecycle.Event) !Json {
    const point = try object(a, &.{ "attributes", "timeUnixNano", "asInt" }, &.{ try labels(a, event), try stamp(a, event.at_ns), text("1") });
    const sum = try object(a, &.{ "dataPoints", "aggregationTemporality", "isMonotonic" }, &.{ try array(a, &.{point}), .{ .integer = 1 }, .{ .bool = true } });
    return object(a, &.{ "name", "sum" }, &.{ text(name), sum });
}

pub fn metrics(a: Allocator, event: lifecycle.Event) !?[]u8 {
    if (event.kind != .run and event.kind != .model_attempt and event.kind != .tool_attempt) return null;
    var items = std.json.Array.init(a);
    try items.append(try counter(a, if (event.kind == .run) "praxo.execution.runs" else "praxo.execution.attempts", event));
    if (event.kind == .run) {
        const point = try object(a, &.{ "attributes", "timeUnixNano", "count", "sum", "bucketCounts", "explicitBounds" }, &.{
            try labels(a, event), try stamp(a, event.at_ns), text("1"), .{ .float = @as(f64, @floatFromInt(event.duration_ns)) / 1e9 },
            try array(a, &.{text("1")}), try array(a, &.{}),
        });
        const histogram = try object(a, &.{ "dataPoints", "aggregationTemporality" }, &.{ try array(a, &.{point}), .{ .integer = 1 } });
        try items.append(try object(a, &.{ "name", "unit", "histogram" }, &.{ text("praxo.execution.run.duration"), text("s"), histogram }));
    }
    const scope = try object(a, &.{"metrics"}, &.{.{ .array = items }});
    const resource = try object(a, &.{"scopeMetrics"}, &.{try array(a, &.{scope})});
    return try json.stringify(a, try object(a, &.{"resourceMetrics"}, &.{try array(a, &.{resource})}));
}
