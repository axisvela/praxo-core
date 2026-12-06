const std = @import("std");
const agent = @import("agent.zig");
const ids = @import("ids.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");

const Allocator = std.mem.Allocator;

pub const CANDIDATE_VERSION = "0.12.0";
pub const TARGET_SPEC_VERSION = "0.3.0";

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

    pub fn projection(self: Failure) Projection {
        return .{ .code = self.code, .category = self.category, .operation = self.operation };
    }

    pub fn toJson(self: Failure, allocator: Allocator) !json.Json {
        return self.projection().toJson(allocator);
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
    if (value == error.AgentInterruptUnhandled) return .{ .code = "AGENT_INTERRUPT_UNHANDLED", .category = "configuration", .operation = "approval.decide" };
    if (value == error.AgentApprovalDenied) return .{ .code = "AGENT_APPROVAL_DENIED", .category = "governance", .operation = "approval.decide" };
    if (value == error.AgentInterruptDecisionInvalid) return .{ .code = "AGENT_INTERRUPT_DECISION_INVALID", .category = "governance", .operation = "approval.decide" };
    if (value == error.ToolNotFound) return .{ .code = "TOOL_NOT_FOUND", .category = "tool", .operation = "tool.resolve" };
    if (value == error.CheckpointError) return .{ .code = "CHECKPOINT_ERROR", .category = "lifecycle", .operation = "checkpoint.store" };
    if (value == error.CheckpointTypeNotAllowed) return .{ .code = "CHECKPOINT_TYPE_NOT_ALLOWED", .category = "governance", .operation = "checkpoint.decode" };
    return null;
}

pub const ToolScope = union(enum) {
    omitted,
    explicit: []const []const u8,
};

pub const Options = struct {
    model: agent.Model,
    tools: ?*agent.Registry = null,
    events: ?runtime.EventSink = null,
    policy: ?agent.PolicyFn = null,
    policy_ctx: ?*anyopaque = null,
    system_prompt: []const u8 = "",
    context: ?runtime.ContextBudget = null,
    max_steps: i64 = 8,
    max_tokens: i64 = 0,
    tool_scope: ToolScope = .omitted,
    interrupt_on: []const []const u8 = &.{},
    on_interrupt_decision: ?agent.InterruptHandler = null,
    on_interrupt: ?agent.InterruptApproval = null,
    on_delta: ?agent.DeltaHandler = null,
    require_policy: bool = false,
    require_tool_scope: bool = false,
    allow_no_policy: bool = false,
    allow_all_registered_tools: bool = false,
};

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
    policy: ?agent.PolicyFn,
    policy_ctx: ?*anyopaque,
    system_prompt: []const u8,
    context: ?runtime.ContextBudget,
    max_steps: i64,
    max_tokens: i64,
    scope: []const []const u8,
    interrupt_on: []const []const u8,
    on_interrupt_decision: ?agent.InterruptHandler,
    on_interrupt: ?agent.InterruptApproval,
    on_delta: ?agent.DeltaHandler,
};

const PrepareResult = union(enum) {
    effective: Effective,
    failed: Failure,
};

pub const Candidate = struct {
    options: Options,
    registered_snapshot: ?[]const []const u8 = null,

    pub fn init(allocator: Allocator, options: Options) !Candidate {
        var self = Candidate{ .options = options };
        if (options.allow_all_registered_tools and scopeOmitted(options.tool_scope)) {
            self.registered_snapshot = try snapshotNames(allocator, options.tools);
        }
        return self;
    }

    pub fn run(self: *Candidate, allocator: Allocator, session: models.Session, prompt: []const u8) !Outcome {
        const prepared = try self.prepare(allocator);
        return switch (prepared) {
            .failed => |failure| Outcome{ .failed = failure },
            .effective => |effective| try execute(allocator, effective, session, prompt),
        };
    }

    fn prepare(self: *Candidate, allocator: Allocator) !PrepareResult {
        const options = self.options;
        if (options.policy == null and (!options.allow_no_policy or options.require_policy)) {
            return .{ .failed = classify(.missing_policy, null) };
        }
        const omitted = scopeOmitted(options.tool_scope);
        if (omitted and (!options.allow_all_registered_tools or options.require_tool_scope)) {
            return .{ .failed = classify(.omitted_scope, null) };
        }
        if (options.allow_all_registered_tools and !omitted) {
            return .{ .failed = classify(.invalid_options, null) };
        }
        var scope: []const []const u8 = &.{};
        switch (options.tool_scope) {
            .explicit => |names| {
                for (names) |name| {
                    if (name.len == 0) return .{ .failed = classify(.invalid_options, null) };
                }
                scope = try cloneNames(allocator, names);
            },
            .omitted => {
                scope = try cloneNames(allocator, self.registered_snapshot orelse &.{});
            },
        }
        return .{ .effective = .{
            .model = options.model,
            .tools = try snapshotTools(allocator, options.tools, scope),
            .events = options.events,
            .policy = options.policy,
            .policy_ctx = options.policy_ctx,
            .system_prompt = try allocator.dupe(u8, options.system_prompt),
            .context = options.context,
            .max_steps = options.max_steps,
            .max_tokens = options.max_tokens,
            .scope = scope,
            .interrupt_on = try cloneNames(allocator, options.interrupt_on),
            .on_interrupt_decision = options.on_interrupt_decision,
            .on_interrupt = options.on_interrupt,
            .on_delta = options.on_delta,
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

fn lessBinding(_: void, left: ToolBinding, right: ToolBinding) bool {
    return std.mem.order(u8, left.name, right.name) == .lt;
}

fn execute(allocator: Allocator, effective: Effective, session: models.Session, prompt: []const u8) !Outcome {
    const max_steps: i64 = if (effective.max_steps > 0) effective.max_steps else 8;
    const run_id = try std.fmt.allocPrint(allocator, "run-{d}", .{ids.next()});
    var messages = std.array_list.Managed(models.Message).init(allocator);
    for (session.messages) |message| try messages.append(message);
    if (effective.system_prompt.len > 0) {
        try messages.insert(0, .{ .role = models.SYSTEM, .content = effective.system_prompt });
    }
    try messages.append(.{ .role = models.USER, .content = prompt });
    var usage = models.Usage{};
    emitEvent(effective, .{ .type = "run.started", .session_id = session.id, .run_id = run_id });
    var step: i64 = 0;
    while (step < max_steps) : (step += 1) {
        if (authorize(effective, .{ .kind = "model.generate", .session_id = session.id })) |failure| {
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
        const response = if (effective.on_delta) |on_delta| blk: {
            if (effective.model.streamFn == null) {
                return failedOutcome(allocator, effective, session.id, run_id, classify(.model_unsupported, null));
            }
            break :blk effective.model.generateStream(request, on_delta) catch |err| {
                return failedOutcome(allocator, effective, session.id, run_id, classify(.model_stream_failure, err));
            };
        } else effective.model.generate(request) catch |err| {
            return failedOutcome(allocator, effective, session.id, run_id, classify(.model_failure, err));
        };
        usage = models.usagePlus(usage, response.usage);
        if (effective.max_tokens > 0 and usage.input_tokens + usage.output_tokens > effective.max_tokens) {
            return failedOutcome(allocator, effective, session.id, run_id, classify(.token_limit, null));
        }
        try messages.append(response.message);
        if (response.message.tool_calls.len == 0) {
            emitEvent(effective, .{ .type = "run.completed", .session_id = session.id, .run_id = run_id });
            return .{ .ok = .{
                .run_id = run_id,
                .output = response.message.content orelse "",
                .steps = step + 1,
                .usage = usage,
            } };
        }
        for (response.message.tool_calls) |call| {
            const tool_outcome = try invokeTool(allocator, effective, call, run_id, session.id);
            switch (tool_outcome) {
                .message => |message| try messages.append(message),
                .failed => |failure| return failedOutcome(allocator, effective, session.id, run_id, failure),
            }
        }
    }
    return failedOutcome(allocator, effective, session.id, run_id, classify(.step_limit, null));
}

const ToolOutcome = union(enum) {
    message: models.Message,
    failed: Failure,
};

fn invokeTool(allocator: Allocator, effective: Effective, call: models.ToolCall, run_id: []const u8, session_id: []const u8) !ToolOutcome {
    if (!allowed(effective.scope, call.name)) {
        return .{ .failed = classify(.out_of_scope, null) };
    }
    if (authorize(effective, .{ .kind = "tool.invoke", .session_id = session_id, .tool_name = call.name, .arguments = call.arguments })) |failure| {
        return .{ .failed = failure };
    }
    var active = call;
    const original_arguments = call.arguments;
    const interrupt_outcome = try applyInterrupt(allocator, effective, &active, run_id, session_id);
    switch (interrupt_outcome) {
        .failed => |failure| return .{ .failed = failure },
        .respond => |response| return .{ .message = .{
            .role = models.TOOL,
            .content = try json.stringify(allocator, .{ .string = response }),
            .tool_id = active.id,
        } },
        .proceed => {},
    }
    if (!allowed(effective.scope, active.name)) {
        return .{ .failed = classify(.out_of_scope, null) };
    }
    if (!std.mem.eql(u8, active.name, call.name) or !json.equals(active.arguments, original_arguments)) {
        if (authorize(effective, .{ .kind = "tool.invoke", .session_id = session_id, .tool_name = active.name, .arguments = active.arguments })) |failure| {
            return .{ .failed = failure };
        }
    }
    const tool = findTool(effective.tools, active.name) orelse return .{ .failed = classify(.tool_missing, null) };
    var data = std.json.ObjectMap.empty;
    try data.put(allocator, "name", .{ .string = active.name });
    try data.put(allocator, "arguments", active.arguments);
    emitEvent(effective, .{ .type = "tool.call", .session_id = session_id, .run_id = run_id, .data = .{ .object = data } });
    const value = tool.invoke(active.arguments) catch |err| {
        return .{ .failed = classify(.tool_failure, err) };
    };
    const content = json.stringify(allocator, value) catch |err| {
        return .{ .failed = classify(.tool_result_failure, err) };
    };
    return .{ .message = .{
        .role = models.TOOL,
        .content = content,
        .tool_id = active.id,
    } };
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
            return .{ .failed = classify(.approval_denial, null) };
        }
        if (std.mem.eql(u8, decision.action, agent.INTERRUPT_RESPOND)) return .{ .respond = decision.response };
        return .{ .failed = classify(.approval_invalid, null) };
    }
    if (effective.on_interrupt) |approval| {
        if (!approval.approve(interrupt)) return .{ .failed = classify(.approval_denial, null) };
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
        try specs.append(.{ .name = binding.name, .description = binding.tool.description });
    }
    return specs.toOwnedSlice();
}

fn authorize(effective: Effective, action: models.Action) ?Failure {
    const policy = effective.policy orelse return null;
    const ctx = effective.policy_ctx orelse return classify(.policy_failure, null);
    const decision = policy(ctx, action);
    if (!decision.allowed) return classify(.policy_denial, null);
    return null;
}

fn emitEvent(effective: Effective, event: models.Event) void {
    if (effective.events) |sink| sink.emit(event);
}

fn failedOutcome(allocator: Allocator, effective: Effective, session_id: []const u8, run_id: []const u8, failure: Failure) Outcome {
    const data = failure.toJson(allocator) catch null;
    emitEvent(effective, .{
        .type = "run.failed",
        .session_id = session_id,
        .run_id = run_id,
        .data = data,
    });
    return .{ .failed = failure };
}
