namespace Praxo.Core;

public sealed record ErrorClass(string Code, string Category, string Operation);

public static class ErrorClassifier
{
    private static readonly Dictionary<string, (string Category, string Operation)> Known = new()
    {
        ["AGENT_ABORTED"] = ("lifecycle", "run.execute"),
        ["AGENT_MAX_STEPS"] = ("resource", "run.execute"),
        ["AGENT_MAX_TOKENS"] = ("resource", "run.execute"),
        ["AGENT_CONTEXT_BUDGET"] = ("resource", "context.prepare"),
        ["AGENT_MODEL_CALL_LIMIT"] = ("resource", "model.generate"),
        ["AGENT_TOOL_CALL_LIMIT"] = ("resource", "tool.invoke"),
        ["AGENT_TOOL_NOT_SELECTED"] = ("governance", "tool.authorize"),
        ["AGENT_APPROVAL_DENIED"] = ("governance", "approval.decide"),
        ["AGENT_INTERRUPT_UNHANDLED"] = ("configuration", "approval.decide"),
        ["AGENT_INTERRUPT_DECISION_INVALID"] = ("governance", "approval.decide"),
        ["AGENT_STRUCTURED_OUTPUT"] = ("model", "model.generate"),
        ["AGENT_POLICY_DENIED"] = ("governance", "policy.authorize"),
        ["POLICY_ERROR"] = ("governance", "policy.authorize"),
        ["TOOL_NOT_FOUND"] = ("tool", "tool.resolve"),
        ["CHECKPOINT_TYPE_NOT_ALLOWED"] = ("governance", "checkpoint.decode"),
        ["CHECKPOINT_ERROR"] = ("lifecycle", "checkpoint.store"),
        ["PLUGIN_INVALID_MANIFEST"] = ("configuration", "plugin.validate"),
        ["MCP_ERROR"] = ("transport", "mcp.call"),
        ["MCP_PROTOCOL"] = ("transport", "mcp.call"),
        ["MCP_TRANSPORT"] = ("transport", "mcp.call"),
        ["MCP_HANDSHAKE"] = ("transport", "mcp.call"),
        ["MCP_PAGINATION"] = ("transport", "mcp.call"),
        ["MCP_RPC"] = ("transport", "mcp.call"),
        ["MCP_TIMEOUT"] = ("transport", "mcp.call"),
        ["MCP_DUPLICATE_TOOL"] = ("configuration", "mcp.call"),
        ["MCP_TOOL_ERROR"] = ("tool", "mcp.call"),
        ["MCP_CLOSED"] = ("lifecycle", "mcp.call"),
        ["MCP_CANCELLED"] = ("lifecycle", "mcp.call"),
        ["PRAXO_ERROR"] = ("internal", "run.execute"),
    };

    private static readonly Dictionary<string, (string Code, string Category)> Boundary = new()
    {
        ["policy.authorize"] = ("AGENT_POLICY_FAILED", "governance"),
        ["tool.resolve"] = ("TOOL_NOT_FOUND", "tool"),
        ["tool.validate"] = ("TOOL_ARGUMENTS_INVALID", "tool"),
        ["tool.invoke"] = ("TOOL_INVOCATION_FAILED", "tool"),
        ["tool.result"] = ("TOOL_RESULT", "tool"),
        ["model.generate"] = ("AGENT_MODEL_FAILED", "model"),
        ["model.stream"] = ("AGENT_MODEL_FAILED", "model"),
        ["middleware.invoke"] = ("MIDDLEWARE_FAILED", "internal"),
        ["hook.invoke"] = ("HOOK_FAILED", "internal"),
        ["sink.emit"] = ("SINK_DELIVERY_FAILED", "transport"),
        ["stream.deliver"] = ("STREAM_DELIVERY_FAILED", "transport"),
        ["run.cleanup"] = ("EXECUTION_CLEANUP_FAILED", "lifecycle"),
    };

    private static bool Cancellable(string operation)
        => operation is "run.execute" or "model.generate" or "model.stream" or "tool.invoke";

    public static ErrorClass Classify(Exception error, string operation)
    {
        if (error is PraxoException praxo)
        {
            if (praxo.Code == "AGENT_CANCELLED" && Cancellable(operation))
            {
                return new ErrorClass("AGENT_CANCELLED", "lifecycle", operation);
            }
            if (praxo.Code == "AGENT_DEADLINE_EXCEEDED" && Cancellable(operation))
            {
                return new ErrorClass("AGENT_DEADLINE_EXCEEDED", "lifecycle", operation);
            }
            if (Known.TryGetValue(praxo.Code, out var known))
            {
                return new ErrorClass(praxo.Code, known.Category, known.Operation);
            }
        }
        if (error is OperationCanceledException && Cancellable(operation))
        {
            return new ErrorClass("AGENT_CANCELLED", "lifecycle", operation);
        }
        if (Boundary.TryGetValue(operation, out var boundary))
        {
            return new ErrorClass(boundary.Code, boundary.Category, operation);
        }
        return new ErrorClass("EXECUTION_INTERNAL", "internal", "run.execute");
    }
}
