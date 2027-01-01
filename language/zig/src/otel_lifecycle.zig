const std = @import("std");
const lifecycle = @import("lifecycle.zig");
const otel = @import("otel.zig");
const propagation = @import("correlation/propagation.zig");
const payload = @import("otel_lifecycle_payload.zig");
const http = @import("http_budget.zig");

const Allocator = std.mem.Allocator;
const Record = struct { traces: []u8, metrics: ?[]u8 };

pub const Options = struct {
    endpoint: []const u8,
    metrics_endpoint: []const u8 = otel.default_metrics_endpoint,
    capacity: usize = 64,
    include_correlation_ids: bool = false,
    traceparent: ?[]const u8 = null,
    tracestate: ?[]const u8 = null,
    links: []const []const u8 = &.{},
    transport: ?otel.Transport = null,
    timeout_ms: u64 = http.request_timeout_ms,
};

pub const LifecycleAdapter = struct {
    arena: std.heap.ArenaAllocator,
    allocator: Allocator,
    options: Options,
    queue: []Record,
    count: usize = 0,
    dropped: u64 = 0,
    failures: u64 = 0,

    pub fn init(allocator: Allocator, options: Options) !LifecycleAdapter {
        if (options.capacity == 0 or options.capacity > 1024 or options.endpoint.len == 0 or options.metrics_endpoint.len == 0) return error.InvalidOptions;
        if (options.links.len > 16 or (options.traceparent == null and options.tracestate != null)) return error.CorrelationInvalid;
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();
        var owned = options;
        owned.endpoint = try a.dupe(u8, options.endpoint);
        owned.metrics_endpoint = try a.dupe(u8, options.metrics_endpoint);
        if (options.traceparent) |parent| {
            _ = try propagation.validateTraceParent(a, .{ .string = parent });
            owned.traceparent = try a.dupe(u8, parent);
        }
        if (options.tracestate) |state| {
            _ = try propagation.parseTraceState(a, .{ .string = state });
            owned.tracestate = try a.dupe(u8, state);
        }
        const links = try a.alloc([]const u8, options.links.len);
        for (options.links, 0..) |link, i| {
            _ = try propagation.validateTraceParent(a, .{ .string = link });
            links[i] = try a.dupe(u8, link);
        }
        owned.links = links;
        const queue = try a.alloc(Record, options.capacity);
        return .{ .arena = arena, .allocator = allocator, .options = owned, .queue = queue };
    }

    pub fn deinit(self: *LifecycleAdapter) void {
        self.clear();
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn observer(self: *LifecycleAdapter) lifecycle.Observer {
        return .{ .ctx = self, .observeFn = observe };
    }

    fn observe(ctx: *anyopaque, event: lifecycle.Event) anyerror!void {
        const self: *LifecycleAdapter = @ptrCast(@alignCast(ctx));
        if (event.phase != .end) return;
        if (self.count == self.queue.len) {
            self.dropped +|= 1;
            return;
        }
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const traces = try payload.traces(a, event, self.options);
        const metrics = try payload.metrics(a, event);
        const trace_copy = try self.allocator.dupe(u8, traces);
        errdefer self.allocator.free(trace_copy);
        const metric_copy = if (metrics) |body| try self.allocator.dupe(u8, body) else null;
        self.queue[self.count] = .{ .traces = trace_copy, .metrics = metric_copy };
        self.count += 1;
    }

    pub fn flush(self: *LifecycleAdapter) !void {
        defer self.clear();
        var failed = false;
        for (self.queue[0..self.count]) |record| {
            self.send(self.options.endpoint, record.traces) catch {
                self.failures +|= 1;
                failed = true;
            };
            if (record.metrics) |body| self.send(self.options.metrics_endpoint, body) catch {
                self.failures +|= 1;
                failed = true;
            };
        }
        if (failed) return error.OtelHttp;
    }

    fn clear(self: *LifecycleAdapter) void {
        for (self.queue[0..self.count]) |record| {
            self.allocator.free(record.traces);
            if (record.metrics) |body| self.allocator.free(body);
        }
        self.count = 0;
    }

    fn send(self: *LifecycleAdapter, endpoint: []const u8, body: []const u8) !void {
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const request = otel.HttpRequest{ .method = "POST", .url = endpoint, .content_type = "application/json", .body = body };
        const response = if (self.options.transport) |transport|
            try transport.send(a, request)
        else blk: {
            const result = try http.fetchWithTimeout(a, .{
                .location = .{ .url = endpoint },
                .method = .POST,
                .payload = body,
                .extra_headers = &.{.{ .name = "content-type", .value = "application/json" }},
            }, http.response_limit, self.options.timeout_ms);
            break :blk otel.TransportResult{ .status = result.status, .body = result.body };
        };
        if (response.status < 200 or response.status >= 300) return error.OtelHttp;
    }
};
