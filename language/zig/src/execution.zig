const std = @import("std");
const lifecycle = @import("lifecycle.zig");
const agent = @import("agent.zig");
const json = @import("json.zig");
const models = @import("models.zig");

const Allocator = std.mem.Allocator;

pub const EffectCertainty = enum {
    committed,
    no_effect,
    unknown,

    pub fn label(self: EffectCertainty) []const u8 {
        return switch (self) {
            .committed => "committed",
            .no_effect => "no-effect",
            .unknown => "unknown",
        };
    }
};

const Deadline = struct {
    at_ms: i64,
    owned: bool,
};

threadlocal var current_deadline: ?Deadline = null;

pub const DeadlineScope = struct {
    previous: ?Deadline = null,
    entered: bool = false,

    pub fn deinit(self: *DeadlineScope) void {
        if (!self.entered) return;
        current_deadline = self.previous;
        self.entered = false;
    }
};

fn deadlineNowMs() i64 {
    const io = std.Io.Threaded.global_single_threaded.io();
    const timestamp = std.Io.Clock.awake.now(io);
    return std.Io.Timestamp.toMilliseconds(timestamp);
}

pub fn enterDeadline(timeout_ms: i64) DeadlineScope {
    const previous = current_deadline;
    if (timeout_ms <= 0) {
        current_deadline = null;
    } else {
        current_deadline = .{ .at_ms = deadlineNowMs() +| timeout_ms, .owned = true };
    }
    return .{ .previous = previous, .entered = true };
}

pub fn currentDeadlineMs() ?i64 {
    return if (current_deadline) |context| context.at_ms else null;
}

pub fn remainingTimeMs() ?i64 {
    const context = current_deadline orelse return null;
    const remaining = context.at_ms - deadlineNowMs();
    return if (remaining > 0) remaining else 0;
}

pub fn deadlineExpired() bool {
    const context = current_deadline orelse return false;
    return deadlineNowMs() >= context.at_ms;
}

pub fn deadlineOwned() bool {
    return if (current_deadline) |context| context.owned else false;
}

pub const OutcomeRecord = struct {
    run_id: []const u8,
    session_id: []const u8,
    state: []const u8,
    reason: []const u8,
    effect_certainty: EffectCertainty = .unknown,
    retry_authorized: bool = false,
};

pub const OutcomeLedger = struct {
    ctx: *anyopaque,
    recordFn: *const fn (ctx: *anyopaque, record: OutcomeRecord) anyerror!void,

    pub fn recordOutcome(self: OutcomeLedger, record: OutcomeRecord) !void {
        return self.recordFn(self.ctx, record);
    }
};

pub fn validateOutcomeRecord(record: OutcomeRecord) !void {
    if (std.mem.trim(u8, record.run_id, " \t\r\n").len == 0) return error.InvalidOutcome;
    if (!std.mem.eql(u8, record.state, "succeeded") and
        !std.mem.eql(u8, record.state, "failed") and
        !std.mem.eql(u8, record.state, "cancelled")) return error.InvalidOutcome;
    if (std.mem.trim(u8, record.reason, " \t\r\n").len == 0) return error.InvalidOutcome;
    if (record.retry_authorized and record.effect_certainty == .unknown) return error.InvalidOutcome;
}

pub const MemoryOutcomeLedger = struct {
    records: std.array_list.Managed(OutcomeRecord),

    pub fn init(allocator: Allocator) MemoryOutcomeLedger {
        return .{ .records = std.array_list.Managed(OutcomeRecord).init(allocator) };
    }

    pub fn recordOutcome(self: *MemoryOutcomeLedger, record: OutcomeRecord) !void {
        try validateOutcomeRecord(record);
        for (self.records.items) |*existing| {
            if (std.mem.eql(u8, existing.run_id, record.run_id)) {
                existing.* = record;
                return;
            }
        }
        try self.records.append(record);
    }

    pub fn loadOutcome(self: *const MemoryOutcomeLedger, run_id: []const u8) ?OutcomeRecord {
        for (self.records.items) |record| {
            if (std.mem.eql(u8, record.run_id, run_id)) return record;
        }
        return null;
    }

    pub fn allRecords(self: *const MemoryOutcomeLedger) []OutcomeRecord {
        return self.records.items;
    }

    pub fn ledger(self: *MemoryOutcomeLedger) OutcomeLedger {
        return .{ .ctx = self, .recordFn = recordFn };
    }

    fn recordFn(ctx: *anyopaque, record: OutcomeRecord) anyerror!void {
        const self: *MemoryOutcomeLedger = @ptrCast(@alignCast(ctx));
        return self.recordOutcome(record);
    }
};

pub const ExecutionState = enum { completed, failed, cancelled };

pub fn retryAuthorized(effect: EffectCertainty, explicit_retry_safety: bool) bool {
    return explicit_retry_safety and effect == .no_effect;
}

pub const MetricLabels = struct {
    code: []const u8,
    category: []const u8,
    operation: []const u8,
};

pub const metric_label_names = [_][]const u8{ "code", "category", "operation" };

pub fn metricLabelAllowed(key: []const u8) bool {
    for (metric_label_names) |name| {
        if (std.mem.eql(u8, name, key)) return true;
    }
    return false;
}

pub const CancelToken = struct {
    flag: std.atomic.Value(bool) = std.atomic.Value(bool).init(false),

    pub fn cancel(self: *CancelToken) void {
        self.flag.store(true, .seq_cst);
    }

    pub fn isCancelled(self: *const CancelToken) bool {
        return self.flag.load(.seq_cst);
    }
};

pub const CompletionSink = struct {
    ctx: *anyopaque,
    emitFn: *const fn (ctx: *anyopaque, event: models.Event) anyerror!void,

    pub fn emit(self: CompletionSink, event: models.Event) !void {
        return self.emitFn(self.ctx, event);
    }
};

pub const ModelHandler = struct {
    ctx: *anyopaque,
    callFn: *const fn (ctx: *anyopaque, request: models.Request, on_delta: ?agent.DeltaHandler) anyerror!models.Response,

    pub fn call(self: ModelHandler, request: models.Request, on_delta: ?agent.DeltaHandler) !models.Response {
        return self.callFn(self.ctx, request, on_delta);
    }
};

pub const ModelMiddleware = struct {
    ctx: *anyopaque,
    callFn: *const fn (
        ctx: *anyopaque,
        next: ModelHandler,
        request: models.Request,
        on_delta: ?agent.DeltaHandler,
    ) anyerror!models.Response,

    pub fn run(self: ModelMiddleware, next: ModelHandler, request: models.Request, on_delta: ?agent.DeltaHandler) !models.Response {
        return self.callFn(self.ctx, next, request, on_delta);
    }
};

const BaseModel = struct {
    model: agent.Model,
    on_delta: ?agent.DeltaHandler,

    fn handler(self: *BaseModel) ModelHandler {
        return .{ .ctx = self, .callFn = callFn };
    }

    fn callFn(ctx: *anyopaque, request: models.Request, on_delta: ?agent.DeltaHandler) anyerror!models.Response {
        _ = on_delta;
        const self: *BaseModel = @ptrCast(@alignCast(ctx));
        if (self.on_delta != null and self.model.streamFn == null) return error.ModelOperationUnsupported;
        var attempt = lifecycle.current(.model_attempt);
        attempt.start();
        const response = self.dispatch(request) catch |err| {
            attempt.finish(if (deadlineExpired()) .timeout else lifecycle.outcomeFor(err));
            return err;
        };
        attempt.finish(if (deadlineExpired()) .timeout else .completed);
        return response;
    }

    fn dispatch(self: *BaseModel, request: models.Request) !models.Response {
        if (self.on_delta) |stream_handler| {
            const stream_fn = self.model.streamFn orelse return error.ModelOperationUnsupported;
            return stream_fn(self.model.ctx, request, stream_handler);
        }
        return self.model.generate(request);
    }
};

const ModelNode = struct {
    middleware: ModelMiddleware,
    next: ModelHandler,

    fn handler(self: *ModelNode) ModelHandler {
        return .{ .ctx = self, .callFn = callFn };
    }

    fn callFn(ctx: *anyopaque, request: models.Request, on_delta: ?agent.DeltaHandler) anyerror!models.Response {
        const self: *ModelNode = @ptrCast(@alignCast(ctx));
        return self.middleware.run(self.next, request, on_delta);
    }
};

pub fn callModel(
    allocator: Allocator,
    model: agent.Model,
    on_delta: ?agent.DeltaHandler,
    middleware: []const ModelMiddleware,
    request: models.Request,
) !models.Response {
    var base = BaseModel{ .model = model, .on_delta = on_delta };
    var next = base.handler();
    var index = middleware.len;
    while (index > 0) {
        index -= 1;
        const node = try allocator.create(ModelNode);
        node.* = .{ .middleware = middleware[index], .next = next };
        next = node.handler();
    }
    return next.call(request, on_delta);
}

pub const ToolCallState = struct {
    call: models.ToolCall,
    skip: bool = false,
    result: ?json.Json = null,
};

pub const ToolMiddleware = struct {
    ctx: *anyopaque,
    beforeFn: *const fn (ctx: *anyopaque, state: *ToolCallState) anyerror!void,

    pub fn before(self: ToolMiddleware, state: *ToolCallState) !void {
        return self.beforeFn(self.ctx, state);
    }
};

pub const ToolObservation = struct {
    call: models.ToolCall,
    value: ?json.Json,
    err: ?anyerror,
};

pub const ToolResultHandler = struct {
    ctx: *anyopaque,
    observeFn: *const fn (ctx: *anyopaque, observation: ToolObservation) void,

    pub fn observe(self: ToolResultHandler, observation: ToolObservation) void {
        self.observeFn(self.ctx, observation);
    }
};
