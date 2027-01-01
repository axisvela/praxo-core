const agent = @import("agent.zig");
const contract = @import("contract.zig");
const execution = @import("execution.zig");
const models = @import("models.zig");
const runtime = @import("runtime.zig");
const lifecycle = @import("lifecycle.zig");

pub const PolicyResultFn = *const fn (ctx: *anyopaque, action: models.Action) anyerror!models.Decision;

pub const ToolScope = union(enum) {
    omitted,
    explicit: []const []const u8,
};

pub const Options = struct {
    model: agent.Model,
    tools: ?*agent.Registry = null,
    events: ?runtime.EventSink = null,
    lifecycle_observer: ?lifecycle.Observer = null,
    policy: ?agent.PolicyFn = null,
    policy_ctx: ?*anyopaque = null,
    policy_result: ?PolicyResultFn = null,
    policy_result_ctx: ?*anyopaque = null,
    system_prompt: []const u8 = "",
    context: ?runtime.ContextBudget = null,
    max_steps: i64 = 8,
    max_tokens: i64 = 0,
    tool_scope: ToolScope = .omitted,
    interrupt_on: []const []const u8 = &.{},
    on_interrupt_decision: ?agent.InterruptHandler = null,
    on_interrupt: ?agent.InterruptApproval = null,
    on_delta: ?agent.DeltaHandler = null,
    on_stream: ?agent.StreamHandler = null,
    model_middleware: []const execution.ModelMiddleware = &.{},
    tool_middleware: []const execution.ToolMiddleware = &.{},
    on_tool_result: ?execution.ToolResultHandler = null,
    on_cleanup: ?contract.CleanupHandler = null,
    completion_sink: ?execution.CompletionSink = null,
    cancel: ?*execution.CancelToken = null,
    deadline_ms: ?i64 = null,
    outcome_ledger: ?execution.OutcomeLedger = null,
    require_policy: bool = false,
    require_tool_scope: bool = false,
    allow_no_policy: bool = false,
    allow_all_registered_tools: bool = false,
};
