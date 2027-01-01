const std = @import("std");
const correlation = @import("correlation.zig");
const ids = @import("ids.zig");
const json = @import("json.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");
const lifecycle = @import("lifecycle.zig");

const Allocator = std.mem.Allocator;

pub const ExecutionCorrelation = correlation.ExecutionCorrelation;
pub const currentCorrelation = correlation.currentCorrelation;

pub const DeltaHandler = struct {
    ctx: *anyopaque,
    emitFn: *const fn (ctx: *anyopaque, delta: []const u8) void,

    pub fn emit(self: DeltaHandler, delta: []const u8) void {
        self.emitFn(self.ctx, delta);
    }
};

pub const StreamHandler = struct {
    ctx: *anyopaque,
    emitFn: *const fn (ctx: *anyopaque, part: models.StreamPart) anyerror!void,

    pub fn emit(self: StreamHandler, part: models.StreamPart) !void {
        return self.emitFn(self.ctx, part);
    }
};

pub const Model = struct {
    ctx: *anyopaque,
    generateFn: *const fn (ctx: *anyopaque, request: models.Request) anyerror!models.Response,
    streamFn: ?*const fn (ctx: *anyopaque, request: models.Request, on_delta: DeltaHandler) anyerror!models.Response = null,

    pub fn generate(self: Model, request: models.Request) !models.Response {
        return self.generateFn(self.ctx, request);
    }

    pub fn generateStream(self: Model, request: models.Request, on_delta: DeltaHandler) !models.Response {
        if (self.streamFn) |stream_fn| {
            return stream_fn(self.ctx, request, on_delta);
        }
        const response = try self.generate(request);
        if (response.message.content) |content| {
            if (content.len > 0) on_delta.emit(content);
        }
        return response;
    }
};

pub const Tool = struct {
    ctx: *anyopaque,
    name: []const u8,
    description: []const u8,
    parameters: ?json.Json = null,
    risk: ?[]const u8 = null,
    invokeFn: *const fn (ctx: *anyopaque, arguments: json.Json) anyerror!json.Json,

    pub fn invoke(self: Tool, arguments: json.Json) !json.Json {
        return self.invokeFn(self.ctx, arguments);
    }

    pub fn spec(self: Tool) models.ToolSpec {
        return .{
            .name = self.name,
            .description = self.description,
            .parameters = self.parameters,
            .risk = self.risk,
        };
    }
};

pub const Registry = struct {
    allocator: Allocator,
    tools: std.StringHashMap(Tool),

    pub fn init(allocator: Allocator) Registry {
        return .{ .allocator = allocator, .tools = std.StringHashMap(Tool).init(allocator) };
    }

    pub fn register(self: *Registry, tool: Tool) !void {
        try self.tools.put(tool.name, tool);
    }

    pub fn get(self: *Registry, name: []const u8) !Tool {
        return self.tools.get(name) orelse error.ToolNotFound;
    }

    pub fn specs(self: *Registry, allocator: Allocator) ![]models.ToolSpec {
        var out = std.array_list.Managed(models.ToolSpec).init(allocator);
        var iterator = self.tools.valueIterator();
        while (iterator.next()) |tool| {
            try out.append(tool.spec());
        }
        std.mem.sort(models.ToolSpec, out.items, {}, lessByName);
        return out.toOwnedSlice();
    }
};

fn lessByName(_: void, left: models.ToolSpec, right: models.ToolSpec) bool {
    return std.mem.order(u8, left.name, right.name) == .lt;
}

pub const StaticModel = struct {
    content: []const u8,

    pub fn model(self: *StaticModel) Model {
        return .{ .ctx = self, .generateFn = generateFn };
    }

    fn generateFn(ctx: *anyopaque, request: models.Request) anyerror!models.Response {
        _ = request;
        const self: *StaticModel = @ptrCast(@alignCast(ctx));
        return .{ .message = .{ .role = models.ASSISTANT, .content = self.content } };
    }
};

pub const PolicyFn = *const fn (ctx: *anyopaque, action: models.Action) models.Decision;

pub const INTERRUPT_APPROVE = "approve";
pub const INTERRUPT_EDIT = "edit";
pub const INTERRUPT_REJECT = "reject";
pub const INTERRUPT_RESPOND = "respond";

pub const Interrupt = struct {
    run_id: []const u8,
    session_id: []const u8,
    call: models.ToolCall,
};

pub const InterruptDecision = struct {
    action: []const u8,
    arguments: ?json.Json = null,
    response: []const u8 = "",
    reason: []const u8 = "",
};

pub const InterruptHandler = struct {
    ctx: *anyopaque,
    decideFn: *const fn (ctx: *anyopaque, interrupt: Interrupt) InterruptDecision,

    pub fn decide(self: InterruptHandler, interrupt: Interrupt) InterruptDecision {
        return self.decideFn(self.ctx, interrupt);
    }
};

pub const InterruptApproval = struct {
    ctx: *anyopaque,
    approveFn: *const fn (ctx: *anyopaque, interrupt: Interrupt) bool,

    pub fn approve(self: InterruptApproval, interrupt: Interrupt) bool {
        return self.approveFn(self.ctx, interrupt);
    }
};

pub const AgentOptions = struct {
    model: Model,
    tools: ?*Registry = null,
    events: ?runtime.EventSink = null,
    policy: ?PolicyFn = null,
    policy_ctx: ?*anyopaque = null,
    system_prompt: []const u8 = "",
    context: ?runtime.ContextBudget = null,
    max_steps: i64 = 8,
    max_tokens: i64 = 0,
    allowed_tools: []const []const u8 = &.{},
    interrupt_on: []const []const u8 = &.{},
    on_interrupt_decision: ?InterruptHandler = null,
    on_interrupt: ?InterruptApproval = null,
    on_delta: ?DeltaHandler = null,
    on_stream: ?StreamHandler = null,
    require_policy: bool = false,
    require_tool_scope: bool = false,
    lifecycle_observer: ?lifecycle.Observer = null,
};

pub const AgentError = error{
    AgentInvalidOptions,
    AgentMaxSteps,
    AgentMaxTokens,
    AgentContextBudget,
    AgentToolNotAllowed,
    AgentInterruptUnhandled,
    AgentApprovalDenied,
    AgentInterruptDecisionInvalid,
    ToolNotFound,
    PolicyError,
};

pub const Agent = struct {
    options: AgentOptions,

    pub fn init(options: AgentOptions) Agent {
        return .{ .options = options };
    }

    pub fn run(self: *Agent, allocator: Allocator, session: models.Session, prompt: []const u8) !models.RunResult {
        const options = self.options;
        if (options.require_policy and options.policy == null) {
            return AgentError.AgentInvalidOptions;
        }
        if (options.require_tool_scope and options.allowed_tools.len == 0) {
            return AgentError.AgentInvalidOptions;
        }
        const max_steps: i64 = if (options.max_steps > 0) options.max_steps else 8;
        const run_id = try std.fmt.allocPrint(allocator, "run-{d}", .{ids.next()});
        var correlation_scope = correlation.init(run_id, session.id);
        defer correlation_scope.deinit();
        var run_scope = lifecycle.Scope.init(options.lifecycle_observer, .run, run_id, session.id);
        run_scope.start();
        return self.runInner(allocator, session, prompt, run_id, max_steps, &run_scope) catch |err| {
            run_scope.finish(lifecycle.outcomeFor(err));
            return err;
        };
    }

    fn runInner(self: *Agent, allocator: Allocator, session: models.Session, prompt: []const u8, run_id: []const u8, max_steps: i64, run_scope: *lifecycle.Scope) !models.RunResult {
        const options = self.options;
        var messages = std.array_list.Managed(models.Message).init(allocator);
        for (session.messages) |message| try messages.append(message);
        if (options.system_prompt.len > 0) {
            try messages.insert(0, .{ .role = models.SYSTEM, .content = options.system_prompt });
        }
        try messages.append(.{ .role = models.USER, .content = prompt });
        var values_data = std.json.ObjectMap.empty;
        try values_data.put(allocator, "prompt", .{ .string = prompt });
        try values_data.put(allocator, "messages", .{ .integer = @intCast(messages.items.len) });
        self.emitStream(allocator, run_id, session.id, models.STREAM_VALUES, 0, .{ .object = values_data }) catch |error_value| {
            self.emitFailure(session.id, run_id, error_value);
            return error_value;
        };
        var usage = models.Usage{};
        self.emit(.{ .type = "run.started", .session_id = session.id, .run_id = run_id });
        var step: i64 = 0;
        while (step < max_steps) : (step += 1) {
            const step_number = step + 1;
            var model_scope = lifecycle.current(.model_action);
            model_scope.start();
            defer model_scope.finish(.completed);
            errdefer model_scope.finish(.failed);
            self.authorize(.{ .kind = "model.generate", .session_id = session.id }) catch |error_value| {
                model_scope.finish(lifecycle.outcomeFor(error_value));
                self.emitFailure(session.id, run_id, error_value);
                return error_value;
            };
            if (options.context) |budget| {
                const compacted = runtime.compact(allocator, budget, messages.items) catch |error_value| {
                    self.emitFailure(session.id, run_id, error_value);
                    return AgentError.AgentContextBudget;
                };
                if (!compacted.ok) {
                    self.emitFailure(session.id, run_id, AgentError.AgentContextBudget);
                    return AgentError.AgentContextBudget;
                }
                messages.clearRetainingCapacity();
                for (compacted.messages) |message| try messages.append(message);
            }
            const request = models.Request{
                .messages = messages.items,
                .tools = try self.advertisedTools(allocator),
            };
            var attempt = lifecycle.current(.model_attempt);
            attempt.start();
            errdefer attempt.finish(.failed);
            const response = if (options.on_delta) |on_delta|
                options.model.generateStream(request, on_delta) catch |error_value| {
                    attempt.finish(lifecycle.outcomeFor(error_value));
                    model_scope.finish(lifecycle.outcomeFor(error_value));
                    self.emitFailure(session.id, run_id, error_value);
                    return error_value;
                }
            else
                options.model.generate(request) catch |error_value| {
                    attempt.finish(lifecycle.outcomeFor(error_value));
                    model_scope.finish(lifecycle.outcomeFor(error_value));
                    self.emitFailure(session.id, run_id, error_value);
                    return error_value;
                };
            attempt.finish(.completed);
            model_scope.finish(.completed);
            const message_data = try models.messageWire(allocator, response.message);
            self.emitStream(allocator, run_id, session.id, models.STREAM_MESSAGES, step_number, message_data) catch |error_value| {
                self.emitFailure(session.id, run_id, error_value);
                return error_value;
            };
            usage = models.usagePlus(usage, response.usage);
            if (options.max_tokens > 0 and usage.input_tokens + usage.output_tokens > options.max_tokens) {
                self.emitFailure(session.id, run_id, AgentError.AgentMaxTokens);
                return AgentError.AgentMaxTokens;
            }
            try messages.append(response.message);
            if (response.message.tool_calls.len == 0) {
                const result = models.RunResult{
                    .run_id = run_id,
                    .output = response.message.content orelse "",
                    .steps = step_number,
                    .usage = usage,
                };
                const checkpoint_data = try models.runResultWire(allocator, result);
                self.emitStream(allocator, run_id, session.id, models.STREAM_CHECKPOINT, result.steps, checkpoint_data) catch |error_value| {
                    self.emitFailure(session.id, run_id, error_value);
                    return error_value;
                };
                self.emit(.{ .type = "run.completed", .session_id = session.id, .run_id = run_id });
                run_scope.finish(.completed);
                return result;
            }
            for (response.message.tool_calls) |call| {
                const message = self.invokeTool(allocator, call, run_id, session.id, step_number) catch |error_value| {
                    self.emitFailure(session.id, run_id, error_value);
                    return error_value;
                };
                try messages.append(message);
                var updates_data = std.json.ObjectMap.empty;
                try updates_data.put(allocator, "messages", .{ .integer = @intCast(messages.items.len) });
                try updates_data.put(allocator, "tool", .{ .string = call.name });
                self.emitStream(allocator, run_id, session.id, models.STREAM_UPDATES, step_number, .{ .object = updates_data }) catch |error_value| {
                    self.emitFailure(session.id, run_id, error_value);
                    return error_value;
                };
            }
        }
        self.emitFailure(session.id, run_id, AgentError.AgentMaxSteps);
        return AgentError.AgentMaxSteps;
    }

    fn invokeTool(self: *Agent, allocator: Allocator, call: models.ToolCall, run_id: []const u8, session_id: []const u8, step: i64) !models.Message {
        var action_scope = lifecycle.current(.tool_action);
        action_scope.start();
        const result = self.invokeToolInner(allocator, call, run_id, session_id, step) catch |err| {
            action_scope.finish(lifecycle.outcomeFor(err));
            return err;
        };
        action_scope.finish(.completed);
        return result;
    }

    fn invokeToolInner(self: *Agent, allocator: Allocator, call: models.ToolCall, run_id: []const u8, session_id: []const u8, step: i64) !models.Message {
        if (!self.allowed(call.name)) return AgentError.AgentToolNotAllowed;
        try self.authorize(.{ .kind = "tool.invoke", .session_id = session_id, .tool_name = call.name, .arguments = call.arguments });
        const registry = self.options.tools orelse return AgentError.ToolNotFound;
        var active = call;
        const original_arguments = call.arguments;
        if (try self.applyInterrupt(allocator, &active, run_id, session_id)) |response| {
            return .{
                .role = models.TOOL,
                .content = try json.stringify(allocator, .{ .string = response }),
                .tool_id = active.id,
            };
        }
        if (!self.allowed(active.name)) return AgentError.AgentToolNotAllowed;
        if (!std.mem.eql(u8, active.name, call.name) or !json.equals(active.arguments, original_arguments)) {
            try self.authorize(.{ .kind = "tool.invoke", .session_id = session_id, .tool_name = active.name, .arguments = active.arguments });
        }
        const tool = registry.get(active.name) catch return AgentError.ToolNotFound;
        var data = std.json.ObjectMap.empty;
        try data.put(allocator, "name", .{ .string = active.name });
        try data.put(allocator, "arguments", active.arguments);
        self.emit(.{ .type = "tool.call", .session_id = session_id, .run_id = run_id, .data = .{ .object = data } });
        var start_data = std.json.ObjectMap.empty;
        try start_data.put(allocator, "status", .{ .string = "start" });
        try start_data.put(allocator, "name", .{ .string = active.name });
        try start_data.put(allocator, "arguments", active.arguments);
        self.emitStream(allocator, run_id, session_id, models.STREAM_TASKS, step, .{ .object = start_data }) catch |error_value| {
            self.emitFailure(session_id, run_id, error_value);
            return error_value;
        };
        var attempt = lifecycle.current(.tool_attempt);
        attempt.start();
        errdefer attempt.finish(.failed);
        const value = tool.invoke(active.arguments) catch |error_value| {
            attempt.finish(lifecycle.outcomeFor(error_value));
            var end_data = std.json.ObjectMap.empty;
            try end_data.put(allocator, "status", .{ .string = "end" });
            try end_data.put(allocator, "name", .{ .string = active.name });
            try end_data.put(allocator, "result", .{ .null = {} });
            try end_data.put(allocator, "error", .{ .string = @errorName(error_value) });
            self.emitStream(allocator, run_id, session_id, models.STREAM_TASKS, step, .{ .object = end_data }) catch {
                self.emitFailure(session_id, run_id, error_value);
                return error_value;
            };
            self.emitFailure(session_id, run_id, error_value);
            return error_value;
        };
        attempt.finish(.completed);
        var end_data = std.json.ObjectMap.empty;
        try end_data.put(allocator, "status", .{ .string = "end" });
        try end_data.put(allocator, "name", .{ .string = active.name });
        try end_data.put(allocator, "result", value);
        self.emitStream(allocator, run_id, session_id, models.STREAM_TASKS, step, .{ .object = end_data }) catch |error_value| {
            self.emitFailure(session_id, run_id, error_value);
            return error_value;
        };
        return .{
            .role = models.TOOL,
            .content = try json.stringify(allocator, value),
            .tool_id = active.id,
        };
    }

    fn applyInterrupt(self: *Agent, allocator: Allocator, call: *models.ToolCall, run_id: []const u8, session_id: []const u8) !?[]const u8 {
        if (!self.interruptOn(call.name)) return null;
        if (self.options.on_interrupt_decision == null and self.options.on_interrupt == null) {
            return AgentError.AgentInterruptUnhandled;
        }
        var data = std.json.ObjectMap.empty;
        try data.put(allocator, "name", .{ .string = call.name });
        try data.put(allocator, "arguments", call.arguments);
        self.emit(.{ .type = "tool.interrupt", .session_id = session_id, .run_id = run_id, .data = .{ .object = data } });
        const interrupt = Interrupt{
            .run_id = run_id,
            .session_id = session_id,
            .call = .{
                .id = call.id,
                .name = call.name,
                .arguments = try json.clone(allocator, call.arguments),
            },
        };
        if (self.options.on_interrupt_decision) |handler| {
            const decision = handler.decide(interrupt);
            if (std.mem.eql(u8, decision.action, INTERRUPT_APPROVE)) return null;
            if (std.mem.eql(u8, decision.action, INTERRUPT_EDIT)) {
                const arguments = decision.arguments orelse return AgentError.AgentInterruptDecisionInvalid;
                call.arguments = arguments;
                return null;
            }
            if (std.mem.eql(u8, decision.action, INTERRUPT_REJECT)) return AgentError.AgentApprovalDenied;
            if (std.mem.eql(u8, decision.action, INTERRUPT_RESPOND)) return decision.response;
            return AgentError.AgentInterruptDecisionInvalid;
        }
        if (self.options.on_interrupt) |approval| {
            if (!approval.approve(interrupt)) return AgentError.AgentApprovalDenied;
            return null;
        }
        return AgentError.AgentInterruptUnhandled;
    }

    fn interruptOn(self: *Agent, name: []const u8) bool {
        for (self.options.interrupt_on) |item| {
            if (std.mem.eql(u8, item, name)) return true;
        }
        return false;
    }

    fn advertisedTools(self: *Agent, allocator: Allocator) ![]models.ToolSpec {
        const registry = self.options.tools orelse return &.{};
        const specs = try registry.specs(allocator);
        if (self.options.allowed_tools.len == 0) return specs;
        var filtered = std.array_list.Managed(models.ToolSpec).init(allocator);
        for (specs) |spec| {
            if (self.allowed(spec.name)) try filtered.append(spec);
        }
        return filtered.toOwnedSlice();
    }

    fn allowed(self: *Agent, name: []const u8) bool {
        if (self.options.allowed_tools.len == 0) return true;
        for (self.options.allowed_tools) |item| {
            if (std.mem.eql(u8, item, name)) return true;
        }
        return false;
    }

    fn authorize(self: *Agent, action: models.Action) !void {
        const policy = self.options.policy orelse return;
        const ctx = self.options.policy_ctx orelse return AgentError.PolicyError;
        var scope = lifecycle.current(.policy);
        scope.start();
        const decision = policy(ctx, action);
        scope.finish(if (decision.allowed) .completed else .policy_denied);
        if (!decision.allowed) return AgentError.PolicyError;
    }

    fn emit(self: *Agent, event: models.Event) void {
        if (self.options.events) |sink| sink.emit(event);
    }

    fn emitStream(self: *Agent, allocator: Allocator, run_id: []const u8, session_id: []const u8, kind: []const u8, step: i64, data: json.Json) !void {
        const handler = self.options.on_stream orelse return;
        const part = try models.streamPart(allocator, run_id, session_id, kind, step, data);
        try handler.emit(part);
    }

    fn emitFailure(self: *Agent, session_id: []const u8, run_id: []const u8, error_value: anyerror) void {
        _ = @errorName(error_value);
        self.emit(.{ .type = "run.failed", .session_id = session_id, .run_id = run_id });
    }
};

pub fn runAgent(allocator: Allocator, options: AgentOptions, session: models.Session, prompt: []const u8) !models.RunResult {
    var agent = Agent.init(options);
    return agent.run(allocator, session, prompt);
}
