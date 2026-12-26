const std = @import("std");
const execution = @import("execution.zig");
const json = @import("json.zig");

const Allocator = std.mem.Allocator;

pub const Projection = struct {
    code: []const u8,
    category: []const u8,
    operation: []const u8,

    pub fn toJson(self: Projection, allocator: Allocator) !json.Json {
        var object = std.json.ObjectMap.empty;
        try object.put(allocator, "code", .{ .string = self.code });
        try object.put(allocator, "category", .{ .string = self.category });
        try object.put(allocator, "operation", .{ .string = self.operation });
        return .{ .object = object };
    }
};

pub const Failure = struct {
    code: []const u8,
    category: []const u8,
    operation: []const u8,
    cause: ?anyerror = null,
    detail: []const u8 = "",
    state: execution.ExecutionState = .failed,
    effect: execution.EffectCertainty = .unknown,
    secondary: ?anyerror = null,
    secondary_errors: []const anyerror = &.{},

    pub fn attachSecondary(self: *Failure, allocator: Allocator, err: anyerror) void {
        if (self.secondary) |existing| {
            if (existing == err) return;
        }
        var list = std.array_list.Managed(anyerror).init(allocator);
        for (self.secondary_errors) |existing| {
            if (existing == err) return;
            list.append(existing) catch return;
        }
        if (self.secondary) |existing| {
            var present = false;
            for (list.items) |item| {
                if (item == existing) {
                    present = true;
                    break;
                }
            }
            if (!present) list.append(existing) catch return;
        }
        list.append(err) catch return;
        self.secondary_errors = list.toOwnedSlice() catch return;
        if (self.secondary == null) self.secondary = err;
    }

    pub fn secondaryErrors(self: Failure) []const anyerror {
        return self.secondary_errors;
    }

    pub fn projection(self: Failure) Projection {
        return .{ .code = self.code, .category = self.category, .operation = self.operation };
    }

    pub fn toJson(self: Failure, allocator: Allocator) !json.Json {
        return self.projection().toJson(allocator);
    }

    pub fn executionState(self: Failure) execution.ExecutionState {
        return self.state;
    }

    pub fn effectCertainty(self: Failure) execution.EffectCertainty {
        return self.effect;
    }

    pub fn retryAuthorized(self: Failure, explicit_retry_safety: bool) bool {
        return execution.retryAuthorized(self.effect, explicit_retry_safety);
    }
};

pub fn metricLabels(failure: Failure) execution.MetricLabels {
    return .{ .code = failure.code, .category = failure.category, .operation = failure.operation };
}

pub const CleanupHandler = struct {
    ctx: *anyopaque,
    runFn: *const fn (ctx: *anyopaque, failure: Failure) anyerror!void,

    pub fn run(self: CleanupHandler, failure: Failure) !void {
        return self.runFn(self.ctx, failure);
    }
};

pub const Boundary = enum {
    missing_model,
    missing_policy,
    omitted_scope,
    invalid_options,
    policy_denial,
    policy_failure,
    out_of_scope,
    selector_exclusion,
    approval_denial,
    approval_handler_missing,
    approval_invalid,
    model_failure,
    model_stream_failure,
    model_invalid_response,
    model_unsupported,
    tool_missing,
    tool_invalid_arguments,
    tool_failure,
    tool_result_failure,
    step_limit,
    token_limit,
    context_limit,
    model_call_limit,
    tool_call_limit,
    cancel,
    abort,
    deadline,
    middleware_failure,
    hook_failure,
    sink_failure,
    provider_stream_failure,
    stream_delivery_failure,
    cleanup_failure,
    internal_failure,

    pub fn spec(self: Boundary) Projection {
        return switch (self) {
            .missing_model => .{ .code = "AGENT_MODEL_REQUIRED", .category = "configuration", .operation = "run.validate" },
            .missing_policy => .{ .code = "AGENT_POLICY_REQUIRED", .category = "configuration", .operation = "run.validate" },
            .omitted_scope => .{ .code = "AGENT_TOOL_SCOPE_REQUIRED", .category = "configuration", .operation = "run.validate" },
            .invalid_options => .{ .code = "AGENT_INVALID_OPTIONS", .category = "configuration", .operation = "run.validate" },
            .policy_denial => .{ .code = "AGENT_POLICY_DENIED", .category = "governance", .operation = "policy.authorize" },
            .policy_failure => .{ .code = "AGENT_POLICY_FAILED", .category = "governance", .operation = "policy.authorize" },
            .out_of_scope => .{ .code = "AGENT_TOOL_NOT_ALLOWED", .category = "governance", .operation = "tool.authorize" },
            .selector_exclusion => .{ .code = "AGENT_TOOL_NOT_SELECTED", .category = "governance", .operation = "tool.authorize" },
            .approval_denial => .{ .code = "AGENT_APPROVAL_DENIED", .category = "governance", .operation = "approval.decide" },
            .approval_handler_missing => .{ .code = "AGENT_INTERRUPT_UNHANDLED", .category = "configuration", .operation = "approval.decide" },
            .approval_invalid => .{ .code = "AGENT_INTERRUPT_DECISION_INVALID", .category = "governance", .operation = "approval.decide" },
            .model_failure => .{ .code = "AGENT_MODEL_FAILED", .category = "model", .operation = "model.generate" },
            .model_stream_failure => .{ .code = "AGENT_MODEL_FAILED", .category = "model", .operation = "model.stream" },
            .model_invalid_response => .{ .code = "MODEL_RESPONSE", .category = "model", .operation = "model.generate" },
            .model_unsupported => .{ .code = "MODEL_OPERATION_UNSUPPORTED", .category = "model", .operation = "model.stream" },
            .tool_missing => .{ .code = "TOOL_NOT_FOUND", .category = "tool", .operation = "tool.resolve" },
            .tool_invalid_arguments => .{ .code = "TOOL_ARGUMENTS_INVALID", .category = "tool", .operation = "tool.validate" },
            .tool_failure => .{ .code = "TOOL_INVOCATION_FAILED", .category = "tool", .operation = "tool.invoke" },
            .tool_result_failure => .{ .code = "TOOL_RESULT", .category = "tool", .operation = "tool.result" },
            .step_limit => .{ .code = "AGENT_MAX_STEPS", .category = "resource", .operation = "run.execute" },
            .token_limit => .{ .code = "AGENT_MAX_TOKENS", .category = "resource", .operation = "run.execute" },
            .context_limit => .{ .code = "AGENT_CONTEXT_BUDGET", .category = "resource", .operation = "context.prepare" },
            .model_call_limit => .{ .code = "AGENT_MODEL_CALL_LIMIT", .category = "resource", .operation = "model.generate" },
            .tool_call_limit => .{ .code = "AGENT_TOOL_CALL_LIMIT", .category = "resource", .operation = "tool.invoke" },
            .cancel => .{ .code = "AGENT_CANCELLED", .category = "lifecycle", .operation = "run.execute" },
            .abort => .{ .code = "AGENT_ABORTED", .category = "lifecycle", .operation = "run.execute" },
            .deadline => .{ .code = "AGENT_DEADLINE_EXCEEDED", .category = "lifecycle", .operation = "run.execute" },
            .middleware_failure => .{ .code = "MIDDLEWARE_FAILED", .category = "internal", .operation = "middleware.invoke" },
            .hook_failure => .{ .code = "HOOK_FAILED", .category = "internal", .operation = "hook.invoke" },
            .sink_failure => .{ .code = "SINK_DELIVERY_FAILED", .category = "transport", .operation = "sink.emit" },
            .provider_stream_failure => .{ .code = "MODEL_STREAM", .category = "model", .operation = "model.stream" },
            .stream_delivery_failure => .{ .code = "STREAM_DELIVERY_FAILED", .category = "transport", .operation = "stream.deliver" },
            .cleanup_failure => .{ .code = "EXECUTION_CLEANUP_FAILED", .category = "lifecycle", .operation = "run.cleanup" },
            .internal_failure => .{ .code = "EXECUTION_INTERNAL", .category = "internal", .operation = "run.execute" },
        };
    }
};

pub fn classify(boundary: Boundary, cause: ?anyerror) Failure {
    if (cause) |value| {
        if (known(value)) |projection| {
            return .{
                .code = projection.code,
                .category = projection.category,
                .operation = projection.operation,
                .cause = value,
            };
        }
    }
    const projection = boundary.spec();
    return .{
        .code = projection.code,
        .category = projection.category,
        .operation = projection.operation,
        .cause = cause,
    };
}

pub fn preserve(inner: Failure) Failure {
    return inner;
}

fn known(value: anyerror) ?Projection {
    if (value == error.AgentInvalidOptions) return .{ .code = "AGENT_INVALID_OPTIONS", .category = "configuration", .operation = "run.validate" };
    if (value == error.AgentMaxSteps) return .{ .code = "AGENT_MAX_STEPS", .category = "resource", .operation = "run.execute" };
    if (value == error.AgentMaxTokens) return .{ .code = "AGENT_MAX_TOKENS", .category = "resource", .operation = "run.execute" };
    if (value == error.AgentContextBudget) return .{ .code = "AGENT_CONTEXT_BUDGET", .category = "resource", .operation = "context.prepare" };
    if (value == error.AgentToolNotAllowed) return .{ .code = "AGENT_TOOL_NOT_ALLOWED", .category = "governance", .operation = "tool.authorize" };
    if (value == error.AgentModelCallLimit) return .{ .code = "AGENT_MODEL_CALL_LIMIT", .category = "resource", .operation = "model.generate" };
    if (value == error.AgentToolCallLimit) return .{ .code = "AGENT_TOOL_CALL_LIMIT", .category = "resource", .operation = "tool.invoke" };
    if (value == error.AgentCancelled) return .{ .code = "AGENT_CANCELLED", .category = "lifecycle", .operation = "run.execute" };
    if (value == error.PolicyError) return .{ .code = "POLICY_ERROR", .category = "governance", .operation = "policy.authorize" };
    if (value == error.AgentInterruptUnhandled) return .{ .code = "AGENT_INTERRUPT_UNHANDLED", .category = "configuration", .operation = "approval.decide" };
    if (value == error.AgentApprovalDenied) return .{ .code = "AGENT_APPROVAL_DENIED", .category = "governance", .operation = "approval.decide" };
    if (value == error.AgentInterruptDecisionInvalid) return .{ .code = "AGENT_INTERRUPT_DECISION_INVALID", .category = "governance", .operation = "approval.decide" };
    if (value == error.ToolNotFound) return .{ .code = "TOOL_NOT_FOUND", .category = "tool", .operation = "tool.resolve" };
    if (value == error.ModelOperationUnsupported) return .{ .code = "MODEL_OPERATION_UNSUPPORTED", .category = "model", .operation = "model.stream" };
    if (value == error.CheckpointError) return .{ .code = "CHECKPOINT_ERROR", .category = "lifecycle", .operation = "checkpoint.store" };
    if (value == error.CheckpointTypeNotAllowed) return .{ .code = "CHECKPOINT_TYPE_NOT_ALLOWED", .category = "governance", .operation = "checkpoint.decode" };
    return null;
}
