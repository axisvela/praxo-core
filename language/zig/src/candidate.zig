const std = @import("std");
const agent = @import("agent.zig");
const contract = @import("contract.zig");
const correlation = @import("correlation.zig");
const execution = @import("execution.zig");
const ids = @import("ids.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const options_module = @import("options.zig");
const runtime = @import("runtime.zig");
const lifecycle = @import("lifecycle.zig");

const Allocator = std.mem.Allocator;

pub const CANDIDATE_VERSION = "0.12.0";
pub const TARGET_SPEC_VERSION = "0.3.0";

pub const EffectCertainty = execution.EffectCertainty;
pub const ExecutionState = execution.ExecutionState;
pub const retryAuthorized = execution.retryAuthorized;
pub const MetricLabels = execution.MetricLabels;
pub const metricLabelAllowed = execution.metricLabelAllowed;
pub const CancelToken = execution.CancelToken;
pub const CompletionSink = execution.CompletionSink;
pub const ModelHandler = execution.ModelHandler;
pub const ModelMiddleware = execution.ModelMiddleware;
pub const ToolCallState = execution.ToolCallState;
pub const ToolMiddleware = execution.ToolMiddleware;
pub const ToolObservation = execution.ToolObservation;
pub const ToolResultHandler = execution.ToolResultHandler;

pub const Projection = contract.Projection;
pub const Failure = contract.Failure;
pub const CleanupHandler = contract.CleanupHandler;
pub const Boundary = contract.Boundary;
pub const classify = contract.classify;
pub const preserve = contract.preserve;
pub const metricLabels = contract.metricLabels;

pub const ToolScope = options_module.ToolScope;
pub const Options = options_module.Options;

pub const Outcome = union(enum) {
    ok: models.RunResult,
    failed: Failure,
};

const ToolBinding = struct {
    name: []const u8,
    tool: agent.Tool,
};

const Effective = struct {
    model: agent.Model,
    tools: []const ToolBinding,
    events: ?runtime.EventSink,
    lifecycle_observer: ?lifecycle.Observer,
    policy: ?agent.PolicyFn,
    policy_ctx: ?*anyopaque,
    policy_result: ?options_module.PolicyResultFn,
    policy_result_ctx: ?*anyopaque,
    system_prompt: []const u8,
    context: ?runtime.ContextBudget,
    max_steps: i64,
    max_tokens: i64,
    scope: []const []const u8,
    interrupt_on: []const []const u8,
    on_interrupt_decision: ?agent.InterruptHandler,
    on_interrupt: ?agent.InterruptApproval,
    on_delta: ?agent.DeltaHandler,
    on_stream: ?agent.StreamHandler,
    model_middleware: []const ModelMiddleware,
    tool_middleware: []const ToolMiddleware,
    on_tool_result: ?ToolResultHandler,
    on_cleanup: ?CleanupHandler,
    completion_sink: ?CompletionSink,
    cancel: ?*CancelToken,
    deadline_ms: ?i64,
    outcome_ledger: ?execution.OutcomeLedger,
};

const PrepareResult = union(enum) {
    effective: Effective,
    failed: Failure,
};

pub const Candidate = struct {
    options: Options,
    registered_snapshot: ?[]const []const u8 = null,
    frozen_scope: []const []const u8 = &.{},
    frozen_tools: []const ToolBinding = &.{},
    frozen_allow_no_policy: bool = false,
    frozen_require_policy: bool = false,
    frozen_allow_all_registered_tools: bool = false,
    frozen_require_tool_scope: bool = false,

    pub fn init(allocator: Allocator, options: Options) !Candidate {
        var frozen_scope: []const []const u8 = &.{};
        switch (options.tool_scope) {
            .explicit => |names| frozen_scope = try cloneNames(allocator, names),
            .omitted => {
                if (options.allow_all_registered_tools) {
                    frozen_scope = try snapshotNames(allocator, options.tools);
                }
            },
        }
        var self = Candidate{
            .options = options,
            .frozen_scope = frozen_scope,
            .frozen_tools = try snapshotTools(allocator, options.tools, frozen_scope),
            .frozen_allow_no_policy = options.allow_no_policy,
            .frozen_require_policy = options.require_policy,
            .frozen_allow_all_registered_tools = options.allow_all_registered_tools,
            .frozen_require_tool_scope = options.require_tool_scope,
        };
        if (options.allow_all_registered_tools and scopeOmitted(options.tool_scope)) {
            self.registered_snapshot = frozen_scope;
        }
        return self;
    }

    pub fn run(self: *Candidate, allocator: Allocator, session: models.Session, prompt: []const u8) !Outcome {
        if (self.options.deadline_ms) |timeout| {
            if (timeout <= 0) return .{ .failed = classify(.deadline, null) };
        }
        const prepared = try self.prepare(allocator);
        return switch (prepared) {
            .failed => |failure| Outcome{ .failed = failure },
            .effective => |effective| try execute(allocator, effective, session, prompt),
        };
    }

    fn prepare(self: *Candidate, allocator: Allocator) !PrepareResult {
        const options = self.options;
        const require_policy = options.require_policy or self.frozen_require_policy;
        if (options.policy == null and options.policy_result == null and (!self.frozen_allow_no_policy or require_policy)) {
            return .{ .failed = classify(.missing_policy, null) };
        }
        const omitted = scopeOmitted(options.tool_scope);
        const require_scope = options.require_tool_scope or self.frozen_require_tool_scope;
        if (omitted and (!self.frozen_allow_all_registered_tools or require_scope)) {
            return .{ .failed = classify(.omitted_scope, null) };
        }
        if (options.allow_all_registered_tools and !omitted) {
            return .{ .failed = classify(.invalid_options, null) };
        }
        var requested: []const []const u8 = &.{};
        switch (options.tool_scope) {
            .explicit => |names| {
                for (names) |name| {
                    if (name.len == 0) return .{ .failed = classify(.invalid_options, null) };
                }
                requested = names;
            },
            .omitted => {
                requested = self.frozen_scope;
            },
        }
        const scope = try intersectNames(allocator, requested, self.frozen_scope);
        return .{ .effective = .{
            .model = options.model,
            .tools = try scopedTools(allocator, self.frozen_tools, scope),
            .events = options.events,
            .lifecycle_observer = options.lifecycle_observer,
            .policy = options.policy,
            .policy_ctx = options.policy_ctx,
            .policy_result = options.policy_result,
            .policy_result_ctx = options.policy_result_ctx,
            .system_prompt = try allocator.dupe(u8, options.system_prompt),
            .context = options.context,
            .max_steps = options.max_steps,
            .max_tokens = options.max_tokens,
            .scope = scope,
            .interrupt_on = try cloneNames(allocator, options.interrupt_on),
            .on_interrupt_decision = options.on_interrupt_decision,
            .on_interrupt = options.on_interrupt,
            .on_delta = options.on_delta,
            .on_stream = options.on_stream,
            .model_middleware = try allocator.dupe(ModelMiddleware, options.model_middleware),
            .tool_middleware = try allocator.dupe(ToolMiddleware, options.tool_middleware),
            .on_tool_result = options.on_tool_result,
            .on_cleanup = options.on_cleanup,
            .completion_sink = options.completion_sink,
            .cancel = options.cancel,
            .deadline_ms = options.deadline_ms,
            .outcome_ledger = options.outcome_ledger,
        } };
    }
};

pub fn runCandidate(allocator: Allocator, options: Options, session: models.Session, prompt: []const u8) !Outcome {
    var instance = try Candidate.init(allocator, options);
    return instance.run(allocator, session, prompt);
}

fn scopeOmitted(scope: ToolScope) bool {
    return switch (scope) {
        .omitted => true,
        .explicit => false,
    };
}

fn cloneNames(allocator: Allocator, names: []const []const u8) ![]const []const u8 {
    const out = try allocator.alloc([]const u8, names.len);
    for (names, 0..) |name, index| out[index] = try allocator.dupe(u8, name);
    return out;
}

fn intersectNames(allocator: Allocator, requested: []const []const u8, ceiling: []const []const u8) ![]const []const u8 {
    var out = std.array_list.Managed([]const u8).init(allocator);
    for (requested) |name| {
        if (!allowed(ceiling, name)) continue;
        try out.append(try allocator.dupe(u8, name));
    }
    return out.toOwnedSlice();
}

fn snapshotNames(allocator: Allocator, registry: ?*agent.Registry) ![]const []const u8 {
    const reg = registry orelse return &.{};
    const specs = try reg.specs(allocator);
    var names = std.array_list.Managed([]const u8).init(allocator);
    for (specs) |spec| try names.append(try allocator.dupe(u8, spec.name));
    return names.toOwnedSlice();
}

fn snapshotTools(allocator: Allocator, registry: ?*agent.Registry, scope: []const []const u8) ![]const ToolBinding {
    const reg = registry orelse return &.{};
    var bindings = std.array_list.Managed(ToolBinding).init(allocator);
    var iterator = reg.tools.valueIterator();
    while (iterator.next()) |tool| {
        if (!allowed(scope, tool.name)) continue;
        try bindings.append(.{ .name = try allocator.dupe(u8, tool.name), .tool = tool.* });
    }
    std.mem.sort(ToolBinding, bindings.items, {}, lessBinding);
    return bindings.toOwnedSlice();
}

fn scopedTools(allocator: Allocator, bindings: []const ToolBinding, scope: []const []const u8) ![]const ToolBinding {
    var out = std.array_list.Managed(ToolBinding).init(allocator);
    for (bindings) |binding| {
        if (!allowed(scope, binding.name)) continue;
        try out.append(.{ .name = try allocator.dupe(u8, binding.name), .tool = binding.tool });
    }
    return out.toOwnedSlice();
}

fn lessBinding(_: void, left: ToolBinding, right: ToolBinding) bool {
    return std.mem.order(u8, left.name, right.name) == .lt;
}

const Prepared = struct {
    call: models.ToolCall,
    tool: ?agent.Tool = null,
    skip: bool = false,
    result: ?json.Json = null,
};

const PrepareToolResult = union(enum) {
    prepared: Prepared,
    failed: Failure,
};

fn execute(allocator: Allocator, effective: Effective, session: models.Session, prompt: []const u8) !Outcome {
    var deadline_scope = execution.DeadlineScope{};
    if (effective.deadline_ms) |timeout| {
        deadline_scope = execution.enterDeadline(timeout);
    }
    defer deadline_scope.deinit();
    const run_id = try std.fmt.allocPrint(allocator, "run-{d}", .{ids.next()});
    var correlation_scope = correlation.init(run_id, session.id);
    defer correlation_scope.deinit();
    var run_scope = lifecycle.Scope.init(effective.lifecycle_observer, .run, run_id, session.id);
    run_scope.start();
    errdefer run_scope.finish(.failed);
    const outcome = try executeInner(allocator, effective, session, prompt, run_id);
    const terminal = try recordTerminalOutcome(allocator, effective, session.id, run_id, outcome);
    run_scope.finish(switch (terminal) { .ok => .completed, .failed => |failure| failureOutcome(failure) });
    return terminal;
}

fn recordTerminalOutcome(
    allocator: Allocator,
    effective: Effective,
    session_id: []const u8,
    run_id: []const u8,
    outcome: Outcome,
) !Outcome {
    const ledger = effective.outcome_ledger orelse return outcome;
    var state: []const u8 = "failed";
    var reason: []const u8 = "EXECUTION_INTERNAL";
    switch (outcome) {
        .ok => {
            state = "succeeded";
            reason = "OK";
        },
        .failed => |failure| {
            if (failure.state == .cancelled) {
                state = "cancelled";
            }
            reason = failure.code;
        },
    }
    const record = execution.OutcomeRecord{
        .run_id = run_id,
        .session_id = session_id,
        .state = state,
        .reason = reason,
        .effect_certainty = .unknown,
        .retry_authorized = false,
    };
    ledger.recordOutcome(record) catch |err| {
        return switch (outcome) {
            .failed => |failure_value| blk: {
                var failure = failure_value;
                failure.attachSecondary(allocator, err);
                break :blk .{ .failed = failure };
            },
            .ok => .{ .failed = classify(.internal_failure, err) },
        };
    };
    return outcome;
}

fn executeInner(
    allocator: Allocator,
    effective: Effective,
    session: models.Session,
    prompt: []const u8,
    run_id: []const u8,
) !Outcome {
    const max_steps: i64 = if (effective.max_steps > 0) effective.max_steps else 8;
    if (execution.deadlineExpired()) {
        return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
    }
    var messages = std.array_list.Managed(models.Message).init(allocator);
    for (session.messages) |message| try messages.append(message);
    if (effective.system_prompt.len > 0) {
        try messages.insert(0, .{ .role = models.SYSTEM, .content = effective.system_prompt });
    }
    try messages.append(.{ .role = models.USER, .content = prompt });
    var values_data = std.json.ObjectMap.empty;
    try values_data.put(allocator, "prompt", .{ .string = prompt });
    try values_data.put(allocator, "messages", .{ .integer = @intCast(messages.items.len) });
    if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_VALUES, 0, .{ .object = values_data })) |failure| {
        return failedOutcome(allocator, effective, session.id, run_id, failure);
    }
    var usage = models.Usage{};
    emitEvent(effective, .{ .type = "run.started", .session_id = session.id, .run_id = run_id });
    var step: i64 = 0;
    while (step < max_steps) : (step += 1) {
        const step_number = step + 1;
        if (deadlineOrCancel(effective)) |failure| return failedOutcome(allocator, effective, session.id, run_id, failure);
        var model_scope = lifecycle.current(.model_action);
        model_scope.start();
        defer model_scope.finish(.unknown);
        if (authorize(effective, .{ .kind = "model.generate", .session_id = session.id })) |failure| {
            model_scope.finish(failureOutcome(failure));
            return failedOutcome(allocator, effective, session.id, run_id, failure);
        }
        if (effective.context) |budget| {
            const compacted = runtime.compact(allocator, budget, messages.items) catch |err| {
                return failedOutcome(allocator, effective, session.id, run_id, classify(.context_limit, err));
            };
            if (!compacted.ok) {
                return failedOutcome(allocator, effective, session.id, run_id, classify(.context_limit, null));
            }
            messages.clearRetainingCapacity();
            for (compacted.messages) |message| try messages.append(message);
        }
        const request = models.Request{
            .messages = messages.items,
            .tools = try advertisedTools(allocator, effective),
        };
        if (execution.deadlineExpired()) return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
        const response = execution.callModel(allocator, effective.model, effective.on_delta, effective.model_middleware, request) catch |err| {
            model_scope.finish(if (execution.deadlineExpired()) .timeout else lifecycle.outcomeFor(err));
            if (execution.deadlineExpired()) return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
            const boundary: Boundary = if (effective.on_delta != null) .model_stream_failure else .model_failure;
            return failedOutcome(allocator, effective, session.id, run_id, classify(boundary, err));
        };
        model_scope.finish(if (execution.deadlineExpired()) .timeout else .completed);
        if (execution.deadlineExpired()) return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
        const message_data = try models.messageWire(allocator, response.message);
        if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_MESSAGES, step_number, message_data)) |failure| {
            return failedOutcome(allocator, effective, session.id, run_id, failure);
        }
        usage = models.usagePlus(usage, response.usage);
        if (effective.max_tokens > 0 and usage.input_tokens + usage.output_tokens > effective.max_tokens) {
            return failedOutcome(allocator, effective, session.id, run_id, classify(.token_limit, null));
        }
        if (deadlineOrCancel(effective)) |failure| return failedOutcome(allocator, effective, session.id, run_id, failure);
        if (response.message.tool_calls.len == 0) {
            return finishRun(allocator, effective, session.id, run_id, .{
                .run_id = run_id,
                .output = response.message.content orelse "",
                .steps = step_number,
                .usage = usage,
            });
        }
        var prepared = std.array_list.Managed(Prepared).init(allocator);
        var history_calls = std.array_list.Managed(models.ToolCall).init(allocator);
        for (response.message.tool_calls) |original| {
            if (execution.deadlineExpired()) return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
            const tool_outcome = try prepareTool(allocator, effective, original, run_id, session.id);
            switch (tool_outcome) {
                .failed => |failure| return failedOutcome(allocator, effective, session.id, run_id, failure),
                .prepared => |item| {
                    try prepared.append(item);
                    try history_calls.append(item.call);
                },
            }
        }
        var history_message = response.message;
        history_message.tool_calls = history_calls.items;
        try messages.append(history_message);
        var first_failure: ?Failure = null;
        for (prepared.items) |item| {
            if (execution.deadlineExpired()) return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
            if (item.skip) {
                observeTool(effective, item.call, item.result, null);
                if (first_failure == null) {
                    const content = try json.stringify(allocator, item.result orelse json.Json{ .null = {} });
                    try messages.append(.{ .role = models.TOOL, .content = content, .tool_id = item.call.id });
                    var updates_data = std.json.ObjectMap.empty;
                    try updates_data.put(allocator, "messages", .{ .integer = @intCast(messages.items.len) });
                    try updates_data.put(allocator, "tool", .{ .string = item.call.name });
                    if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_UPDATES, step_number, .{ .object = updates_data })) |failure| {
                        return failedOutcome(allocator, effective, session.id, run_id, failure);
                    }
                }
                continue;
            }
            const tool = item.tool.?;
            var action_scope = lifecycle.current(.tool_action);
            action_scope.start();
            defer action_scope.finish(.unknown);
            var data = std.json.ObjectMap.empty;
            try data.put(allocator, "name", .{ .string = item.call.name });
            try data.put(allocator, "arguments", item.call.arguments);
            emitEvent(effective, .{ .type = "tool.call", .session_id = session.id, .run_id = run_id, .data = .{ .object = data } });
            var start_data = std.json.ObjectMap.empty;
            try start_data.put(allocator, "status", .{ .string = "start" });
            try start_data.put(allocator, "name", .{ .string = item.call.name });
            try start_data.put(allocator, "arguments", item.call.arguments);
            if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_TASKS, step_number, .{ .object = start_data })) |failure| {
                if (first_failure) |existing| return failedOutcome(allocator, effective, session.id, run_id, existing);
                return failedOutcome(allocator, effective, session.id, run_id, failure);
            }
            var attempt_scope = lifecycle.current(.tool_attempt);
            attempt_scope.start();
            const invoked = tool.invoke(item.call.arguments);
            const dispatch_outcome: lifecycle.Outcome = if (execution.deadlineExpired()) .timeout else if (invoked) |_| .completed else |err| lifecycle.outcomeFor(err);
            attempt_scope.finish(dispatch_outcome);
            action_scope.finish(dispatch_outcome);
            if (execution.deadlineExpired()) return failedOutcome(allocator, effective, session.id, run_id, classify(.deadline, null));
            if (invoked) |value| {
                var end_data = std.json.ObjectMap.empty;
                try end_data.put(allocator, "status", .{ .string = "end" });
                try end_data.put(allocator, "name", .{ .string = item.call.name });
                try end_data.put(allocator, "result", value);
                if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_TASKS, step_number, .{ .object = end_data })) |failure| {
                    if (first_failure) |existing| return failedOutcome(allocator, effective, session.id, run_id, existing);
                    return failedOutcome(allocator, effective, session.id, run_id, failure);
                }
                observeTool(effective, item.call, value, null);
                if (first_failure == null) {
                    const content = try json.stringify(allocator, value);
                    try messages.append(.{ .role = models.TOOL, .content = content, .tool_id = item.call.id });
                    var updates_data = std.json.ObjectMap.empty;
                    try updates_data.put(allocator, "messages", .{ .integer = @intCast(messages.items.len) });
                    try updates_data.put(allocator, "tool", .{ .string = item.call.name });
                    if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_UPDATES, step_number, .{ .object = updates_data })) |failure| {
                        return failedOutcome(allocator, effective, session.id, run_id, failure);
                    }
                }
            } else |err| {
                if (first_failure == null) first_failure = classify(.tool_failure, err);
                var end_data = std.json.ObjectMap.empty;
                try end_data.put(allocator, "status", .{ .string = "end" });
                try end_data.put(allocator, "name", .{ .string = item.call.name });
                try end_data.put(allocator, "result", .{ .null = {} });
                try end_data.put(allocator, "error", .{ .string = @errorName(err) });
                if (try emitStream(allocator, effective, run_id, session.id, models.STREAM_TASKS, step_number, .{ .object = end_data })) |failure| {
                    if (first_failure) |existing| return failedOutcome(allocator, effective, session.id, run_id, existing);
                    return failedOutcome(allocator, effective, session.id, run_id, failure);
                }
                observeTool(effective, item.call, null, err);
            }
        }
        if (first_failure) |failure| {
            return failedOutcome(allocator, effective, session.id, run_id, failure);
        }
    }
    return failedOutcome(allocator, effective, session.id, run_id, classify(.step_limit, null));
}

fn prepareTool(allocator: Allocator, effective: Effective, original: models.ToolCall, run_id: []const u8, session_id: []const u8) !PrepareToolResult {
    var call = try cloneToolCall(allocator, original);
    if (!allowed(effective.scope, call.name)) {
        return .{ .failed = classify(.out_of_scope, null) };
    }
    if (authorize(effective, toolAction(call, session_id))) |failure| {
        return .{ .failed = failure };
    }
    const authorized_snapshot = try cloneToolCall(allocator, call);
    var state = ToolCallState{ .call = call };
    for (effective.tool_middleware) |middleware| {
        middleware.before(&state) catch |err| {
            return .{ .failed = classify(.middleware_failure, err) };
        };
    }
    call = state.call;
    if (state.skip) {
        return .{ .prepared = .{ .call = call, .skip = true, .result = state.result } };
    }
    const interrupt_outcome = try applyInterrupt(allocator, effective, &call, run_id, session_id);
    switch (interrupt_outcome) {
        .failed => |failure| return .{ .failed = failure },
        .respond => |response| {
            return .{ .prepared = .{
                .call = call,
                .skip = true,
                .result = .{ .string = try allocator.dupe(u8, response) },
            } };
        },
        .proceed => {},
    }
    if (!std.mem.eql(u8, call.name, authorized_snapshot.name) or !json.equals(call.arguments, authorized_snapshot.arguments)) {
        if (!allowed(effective.scope, call.name)) {
            return .{ .failed = classify(.out_of_scope, null) };
        }
        if (authorize(effective, toolAction(call, session_id))) |failure| {
            return .{ .failed = failure };
        }
    }
    const tool = findTool(effective.tools, call.name) orelse return .{ .failed = classify(.tool_missing, null) };
    return .{ .prepared = .{ .call = call, .tool = tool, .skip = false } };
}

fn cloneToolCall(allocator: Allocator, call: models.ToolCall) !models.ToolCall {
    return .{
        .id = try allocator.dupe(u8, call.id),
        .name = try allocator.dupe(u8, call.name),
        .arguments = try json.clone(allocator, call.arguments),
    };
}

fn toolAction(call: models.ToolCall, session_id: []const u8) models.Action {
    return .{ .kind = "tool.invoke", .session_id = session_id, .tool_name = call.name, .arguments = call.arguments };
}

fn observeTool(effective: Effective, call: models.ToolCall, value: ?json.Json, err: ?anyerror) void {
    if (effective.on_tool_result) |handler| {
        handler.observe(.{ .call = call, .value = value, .err = err });
    }
}

const InterruptOutcome = union(enum) {
    proceed: void,
    respond: []const u8,
    failed: Failure,
};

fn applyInterrupt(allocator: Allocator, effective: Effective, call: *models.ToolCall, run_id: []const u8, session_id: []const u8) !InterruptOutcome {
    if (!interruptOn(effective, call.name)) return .{ .proceed = {} };
    if (effective.on_interrupt_decision == null and effective.on_interrupt == null) {
        return .{ .failed = classify(.approval_handler_missing, null) };
    }
    var data = std.json.ObjectMap.empty;
    try data.put(allocator, "name", .{ .string = call.name });
    try data.put(allocator, "arguments", call.arguments);
    emitEvent(effective, .{ .type = "tool.interrupt", .session_id = session_id, .run_id = run_id, .data = .{ .object = data } });
    const interrupt = agent.Interrupt{
        .run_id = run_id,
        .session_id = session_id,
        .call = .{
            .id = call.id,
            .name = call.name,
            .arguments = try json.clone(allocator, call.arguments),
        },
    };
    if (effective.on_interrupt_decision) |handler| {
        const decision = handler.decide(interrupt);
        if (std.mem.eql(u8, decision.action, agent.INTERRUPT_APPROVE)) return .{ .proceed = {} };
        if (std.mem.eql(u8, decision.action, agent.INTERRUPT_EDIT)) {
            const arguments = decision.arguments orelse return .{ .failed = classify(.approval_invalid, null) };
            call.arguments = arguments;
            return .{ .proceed = {} };
        }
        if (std.mem.eql(u8, decision.action, agent.INTERRUPT_REJECT)) {
            var failure = classify(.approval_denial, null);
            failure.detail = "denied by approval";
            return .{ .failed = failure };
        }
        if (std.mem.eql(u8, decision.action, agent.INTERRUPT_RESPOND)) return .{ .respond = decision.response };
        return .{ .failed = classify(.approval_invalid, null) };
    }
    if (effective.on_interrupt) |approval| {
        if (!approval.approve(interrupt)) {
            var failure = classify(.approval_denial, null);
            failure.detail = "denied by approval";
            return .{ .failed = failure };
        }
        return .{ .proceed = {} };
    }
    return .{ .failed = classify(.approval_handler_missing, null) };
}

fn interruptOn(effective: Effective, name: []const u8) bool {
    for (effective.interrupt_on) |item| {
        if (std.mem.eql(u8, item, name)) return true;
    }
    return false;
}

fn allowed(scope: []const []const u8, name: []const u8) bool {
    for (scope) |item| {
        if (std.mem.eql(u8, item, name)) return true;
    }
    return false;
}

fn findTool(bindings: []const ToolBinding, name: []const u8) ?agent.Tool {
    for (bindings) |binding| {
        if (std.mem.eql(u8, binding.name, name)) return binding.tool;
    }
    return null;
}

fn advertisedTools(allocator: Allocator, effective: Effective) ![]models.ToolSpec {
    var specs = std.array_list.Managed(models.ToolSpec).init(allocator);
    for (effective.tools) |binding| {
        try specs.append(binding.tool.spec());
    }
    return specs.toOwnedSlice();
}

fn authorize(effective: Effective, action: models.Action) ?Failure {
    if (effective.policy_result == null and effective.policy == null) return null;
    var scope = lifecycle.current(.policy);
    scope.start();
    const failure = authorizeInner(effective, action);
    scope.finish(if (failure) |value| failureOutcome(value) else .completed);
    return failure;
}

fn authorizeInner(effective: Effective, action: models.Action) ?Failure {
    if (effective.policy_result) |policy_result| {
        const ctx = effective.policy_result_ctx orelse return classify(.policy_failure, null);
        const decision = policy_result(ctx, action) catch |err| {
            const failure = classify(.policy_failure, err);
            return failure;
        };
        if (!decision.allowed) {
            var failure = classify(.policy_denial, null);
            failure.detail = if (decision.reason.len > 0) decision.reason else "denied";
            return failure;
        }
        return null;
    }
    const policy = effective.policy orelse return null;
    const ctx = effective.policy_ctx orelse return classify(.policy_failure, null);
    const decision = policy(ctx, action);
    if (!decision.allowed) {
        var failure = classify(.policy_denial, null);
        failure.detail = if (decision.reason.len > 0) decision.reason else "denied";
        return failure;
    }
    return null;
}

fn failureOutcome(failure: Failure) lifecycle.Outcome {
    if (std.mem.eql(u8, failure.code, "AGENT_CANCELLED")) return .cancelled;
    if (std.mem.eql(u8, failure.code, "AGENT_DEADLINE_EXCEEDED")) return .timeout;
    if (std.mem.eql(u8, failure.code, "POLICY_DENIED") or std.mem.eql(u8, failure.code, "AGENT_TOOL_NOT_ALLOWED") or std.mem.eql(u8, failure.code, "AGENT_APPROVAL_DENIED")) return .policy_denied;
    return .failed;
}

fn emitEvent(effective: Effective, event: models.Event) void {
    if (effective.events) |sink| sink.emit(event);
}

fn emitStream(
    allocator: Allocator,
    effective: Effective,
    run_id: []const u8,
    session_id: []const u8,
    kind: []const u8,
    step: i64,
    data: json.Json,
) !?Failure {
    const handler = effective.on_stream orelse return null;
    const part = try models.streamPart(allocator, run_id, session_id, kind, step, data);
    handler.emit(part) catch |err| return classify(.stream_delivery_failure, err);
    return null;
}

fn cancelled(effective: Effective) bool {
    if (effective.cancel) |token| return token.isCancelled();
    return false;
}

fn deadlineOrCancel(effective: Effective) ?Failure {
    if (execution.deadlineExpired()) return classify(.deadline, null);
    if (cancelled(effective)) {
        var failure = classify(.cancel, null);
        failure.state = .cancelled;
        return failure;
    }
    return null;
}

fn cancelledOutcome(allocator: Allocator, effective: Effective, session_id: []const u8, run_id: []const u8) Outcome {
    var failure = classify(.cancel, null);
    failure.state = .cancelled;
    return failedOutcome(allocator, effective, session_id, run_id, failure);
}

fn finishRun(allocator: Allocator, effective: Effective, session_id: []const u8, run_id: []const u8, result: models.RunResult) !Outcome {
    if (deadlineOrCancel(effective)) |failure| return failedOutcome(allocator, effective, session_id, run_id, failure);
    const checkpoint_data = try models.runResultWire(allocator, result);
    if (try emitStream(allocator, effective, run_id, session_id, models.STREAM_CHECKPOINT, result.steps, checkpoint_data)) |failure| {
        return failedOutcome(allocator, effective, session_id, run_id, failure);
    }
    const event = models.Event{ .type = "run.completed", .session_id = session_id, .run_id = run_id };
    if (effective.completion_sink) |sink| {
        sink.emit(event) catch |err| {
            var failure = classify(.sink_failure, err);
            failure.state = .completed;
            failure.effect = .committed;
            return .{ .failed = failure };
        };
    } else {
        emitEvent(effective, event);
    }
    return .{ .ok = result };
}

fn failedOutcome(allocator: Allocator, effective: Effective, session_id: []const u8, run_id: []const u8, failure_in: Failure) Outcome {
    var failure = failure_in;
    if (effective.on_cleanup) |cleanup| {
        cleanup.run(failure) catch |err| {
            failure.attachSecondary(allocator, err);
        };
    }
    if (std.mem.eql(u8, failure.code, "AGENT_CANCELLED")) {
        emitCancellationProjection(allocator, effective, session_id, run_id);
    }
    const data = failure.toJson(allocator) catch null;
    emitEvent(effective, .{
        .type = "run.failed",
        .session_id = session_id,
        .run_id = run_id,
        .data = data,
    });
    return .{ .failed = failure };
}

fn emitCancellationProjection(allocator: Allocator, effective: Effective, session_id: []const u8, run_id: []const u8) void {
    const handler = effective.on_stream orelse return;
    var data = std.json.ObjectMap.empty;
    data.put(allocator, "status", .{ .string = "cancelled" }) catch return;
    data.put(allocator, "reason", .{ .string = "AGENT_CANCELLED" }) catch return;
    const part = models.streamPart(allocator, run_id, session_id, models.STREAM_VALUES, 0, .{ .object = data }) catch return;
    handler.emit(part) catch return;
}
