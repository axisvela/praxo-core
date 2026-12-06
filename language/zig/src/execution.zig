const std = @import("std");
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
