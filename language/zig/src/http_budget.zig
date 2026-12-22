const std = @import("std");

const Allocator = std.mem.Allocator;

pub const response_limit: usize = 16 * 1024 * 1024;
pub const stream_limit: usize = 64 * 1024 * 1024;
pub const request_timeout_ms: u64 = 30000;

pub const Response = struct {
    status: u16,
    body: []u8,
};

const Collector = struct {
    limit: usize,
    list: std.array_list.Managed(u8),
    exceeded: bool = false,
    writer: std.Io.Writer,

    fn init(allocator: Allocator, limit: usize) Collector {
        var collector = Collector{
            .limit = limit,
            .list = std.array_list.Managed(u8).init(allocator),
            .writer = undefined,
        };
        collector.writer = .{
            .vtable = &.{ .drain = drain },
            .buffer = &.{},
        };
        return collector;
    }

    fn deinit(self: *Collector) void {
        self.list.deinit();
    }

    fn toOwnedSlice(self: *Collector) ![]u8 {
        return self.list.toOwnedSlice();
    }

    fn drain(w: *std.Io.Writer, data: []const []const u8, splat: usize) std.Io.Writer.Error!usize {
        const self: *Collector = @fieldParentPtr("writer", w);
        const buffered = w.buffer[0..w.end];
        w.end = 0;
        const total = std.Io.Writer.countSplat(data, splat);
        const remaining = if (self.list.items.len >= self.limit) 0 else self.limit - self.list.items.len;
        if (buffered.len + total > remaining) {
            self.exceeded = true;
            return error.WriteFailed;
        }
        if (buffered.len > 0) {
            self.list.appendSlice(buffered) catch return error.WriteFailed;
        }
        for (data[0 .. data.len - 1]) |chunk| {
            self.list.appendSlice(chunk) catch return error.WriteFailed;
        }
        const pattern = data[data.len - 1];
        var count = splat;
        while (count > 0) : (count -= 1) {
            self.list.appendSlice(pattern) catch return error.WriteFailed;
        }
        return total;
    }
};

const Outcome = union(enum) {
    response: anyerror!Response,
    timeout: void,
};

const Timer = struct {
    event: std.Io.Event = .unset,
};

fn fetchWithClient(
    allocator: Allocator,
    client: *std.http.Client,
    options: std.http.Client.FetchOptions,
    limit: usize,
) anyerror!Response {
    var io_buffer: [4096]u8 = undefined;
    var collector = Collector.init(allocator, limit);
    defer collector.deinit();
    collector.writer.buffer = &io_buffer;
    var fetch_options = options;
    fetch_options.redirect_behavior = .unhandled;
    fetch_options.response_writer = &collector.writer;
    const response = client.fetch(fetch_options) catch |err| {
        if (collector.exceeded) return error.ResponseTooLarge;
        return err;
    };
    collector.writer.flush() catch {
        if (collector.exceeded) return error.ResponseTooLarge;
        return error.WriteFailed;
    };
    return .{
        .status = @backingInt(response.status),
        .body = try collector.toOwnedSlice(),
    };
}

fn fetchTask(
    allocator: Allocator,
    io: std.Io,
    options: std.http.Client.FetchOptions,
    limit: usize,
) anyerror!Response {
    var client = std.http.Client{ .allocator = allocator, .io = io };
    defer client.deinit();
    return fetchWithClient(allocator, &client, options, limit);
}

fn timeoutTask(io: std.Io, timer: *Timer, timeout_ms: u64) void {
    timer.event.waitTimeout(io, .{ .duration = .{
        .raw = .fromNanoseconds(@as(i96, @intCast(timeout_ms)) * 1_000_000),
        .clock = .awake,
    } }) catch {};
}

pub fn fetch(
    allocator: Allocator,
    options: std.http.Client.FetchOptions,
    limit: usize,
) !Response {
    return fetchWithTimeout(allocator, options, limit, request_timeout_ms);
}

pub fn fetchWithTimeout(
    allocator: Allocator,
    options: std.http.Client.FetchOptions,
    limit: usize,
    timeout_ms: u64,
) !Response {
    var threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
    defer threaded.deinit();
    const io = threaded.io();
    var timer = Timer{};
    var buffer: [2]Outcome = undefined;
    var select = std.Io.Select(Outcome).init(io, &buffer);
    select.async(.response, fetchTask, .{ allocator, io, options, limit });
    select.async(.timeout, timeoutTask, .{ io, &timer, timeout_ms });
    const first = try select.await();
    switch (first) {
        .response => |result| {
            timer.event.set(io);
            select.cancelDiscard();
            return result;
        },
        .timeout => {
            if (select.cancel()) |late| {
                switch (late) {
                    .response => |late_result| {
                        if (late_result) |late_response| allocator.free(late_response.body) else |_| {}
                    },
                    .timeout => {},
                }
            }
            return error.Timeout;
        },
    }
}

test "bounded collector accepts exact limit and rejects overflow" {
    var collector = Collector.init(std.testing.allocator, 4);
    defer collector.deinit();
    try collector.writer.writeAll("abcd");
    try std.testing.expect(!collector.exceeded);
    try std.testing.expectEqualStrings("abcd", collector.list.items);
    try std.testing.expectError(error.WriteFailed, collector.writer.writeAll("e"));
    try std.testing.expect(collector.exceeded);
    try std.testing.expectEqualStrings("abcd", collector.list.items);
    const body = try collector.toOwnedSlice();
    defer std.testing.allocator.free(body);
    try std.testing.expectEqualStrings("abcd", body);
}

test "bounded collector counts splat bytes" {
    var collector = Collector.init(std.testing.allocator, 3);
    defer collector.deinit();
    var data = [_][]const u8{ "ab", "c" };
    try std.testing.expectError(error.WriteFailed, collector.writer.writeSplatAll(&data, 2));
    try std.testing.expect(collector.exceeded);
    try std.testing.expectEqual(@as(usize, 0), collector.list.items.len);
}
