const std = @import("std");
const ids = @import("ids.zig");

pub const Kind = enum { run, policy, model_action, model_attempt, tool_action, tool_attempt };
pub const Outcome = enum { completed, policy_denied, failed, cancelled, timeout, unknown };
pub const Phase = enum { start, end };
pub const Event = struct {
    id: u64,
    parent_id: u64,
    root_id: u64,
    trace_key: u64,
    kind: Kind,
    phase: Phase,
    outcome: Outcome = .unknown,
    at_ns: i96,
    duration_ns: u64 = 0,
    run_id: []const u8,
    session_id: []const u8,
};
pub const Observer = struct {
    ctx: *anyopaque,
    observeFn: *const fn (*anyopaque, Event) anyerror!void,

    pub fn observe(self: Observer, event: Event) void {
        self.observeFn(self.ctx, event) catch {};
    }
};
threadlocal var active: ?*Scope = null;

pub const Scope = struct {
    observer: ?Observer,
    event: Event,
    previous: ?*Scope = null,
    entered: bool = false,

    pub fn init(observer: ?Observer, kind: Kind, run_id: []const u8, session_id: []const u8) Scope {
        const id = ids.next();
        return .{ .observer = observer, .event = .{
            .id = id,
            .parent_id = if (active) |parent| parent.event.id else 0,
            .root_id = if (active) |parent| parent.event.root_id else id,
            .trace_key = if (active) |parent| parent.event.trace_key else @truncate(@as(u128, @bitCast(@as(i128, now())))),
            .kind = kind,
            .phase = .start,
            .at_ns = now(),
            .run_id = run_id,
            .session_id = session_id,
        } };
    }

    pub fn start(self: *Scope) void {
        self.previous = active;
        active = self;
        self.entered = true;
        if (self.observer) |observer| observer.observe(self.event);
    }

    pub fn finish(self: *Scope, outcome: Outcome) void {
        if (!self.entered) return;
        self.entered = false;
        active = self.previous;
        self.event.phase = .end;
        self.event.outcome = outcome;
        const end = now();
        self.event.duration_ns = @intCast(@min(@as(i96, std.math.maxInt(u64)), @max(0, end - self.event.at_ns)));
        self.event.at_ns = end;
        if (self.observer) |observer| observer.observe(self.event);
    }
};

pub fn current(kind: Kind) Scope {
    const parent = active;
    return Scope.init(if (parent) |p| p.observer else null, kind, if (parent) |p| p.event.run_id else "", if (parent) |p| p.event.session_id else "");
}

pub fn outcomeFor(err: anyerror) Outcome {
    const name = @errorName(err);
    if (std.mem.indexOf(u8, name, "Cancel") != null) return .cancelled;
    if (std.mem.indexOf(u8, name, "Timeout") != null) return .timeout;
    if (err == error.PolicyError or err == error.AgentToolNotAllowed or err == error.AgentApprovalDenied) return .policy_denied;
    return .failed;
}

pub fn spanName(kind: Kind) []const u8 {
    return switch (kind) {
        .run => "agent.run",
        .policy => "policy.evaluate",
        .model_action => "model.generate",
        .model_attempt => "model.attempt",
        .tool_action => "tool.invoke",
        .tool_attempt => "tool.attempt",
    };
}

fn now() i96 {
    return std.Io.Clock.real.now(std.Io.Threaded.global_single_threaded.io()).nanoseconds;
}
