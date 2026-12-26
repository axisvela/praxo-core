const std = @import("std");

pub const Mutex = struct {
    locked: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    pub fn lock(self: *Mutex) void {
        while (self.locked.swap(true, .acquire)) {
            std.atomic.spinLoopHint();
        }
    }

    pub fn unlock(self: *Mutex) void {
        self.locked.store(false, .release);
    }
};

pub fn nowMs() i64 {
    const io = std.Io.Threaded.global_single_threaded.io();
    const timestamp = std.Io.Clock.awake.now(io);
    return std.Io.Timestamp.toMilliseconds(timestamp);
}

pub fn sleepMs(ms: i64) void {
    if (ms <= 0) return;
    const deadline = nowMs() + ms;
    while (nowMs() < deadline) {
        std.atomic.spinLoopHint();
        std.Thread.yield() catch {};
    }
}
