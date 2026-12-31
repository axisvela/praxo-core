package com.axisvela.praxo;

import java.util.Map;
import java.util.Set;
import java.util.concurrent.CancellationException;

public final class ErrorClassifier {
    public record ErrorClass(String code, String category, String operation) {
    }

    private static final Set<String> CANCELLABLE = Set.of(
            "run.execute", "model.generate", "model.stream", "tool.invoke");

    private static final Map<String, String[]> KNOWN = Map.ofEntries(
            Map.entry("AGENT_ABORTED", new String[]{"lifecycle", "run.execute"}),
            Map.entry("AGENT_CORRELATION_INVALID", new String[]{"configuration", "correlation.validate"}),
            Map.entry("AGENT_CORRELATION_CONFLICT", new String[]{"configuration", "correlation.validate"}),
            Map.entry("AGENT_MAX_STEPS", new String[]{"resource", "run.execute"}),
            Map.entry("AGENT_MAX_TOKENS", new String[]{"resource", "run.execute"}),
            Map.entry("AGENT_CONTEXT_BUDGET", new String[]{"resource", "context.prepare"}),
            Map.entry("AGENT_MODEL_CALL_LIMIT", new String[]{"resource", "model.generate"}),
            Map.entry("AGENT_TOOL_CALL_LIMIT", new String[]{"resource", "tool.invoke"}),
            Map.entry("AGENT_TOOL_NOT_SELECTED", new String[]{"governance", "tool.authorize"}),
            Map.entry("AGENT_APPROVAL_DENIED", new String[]{"governance", "approval.decide"}),
            Map.entry("AGENT_INTERRUPT_UNHANDLED", new String[]{"configuration", "approval.decide"}),
            Map.entry("AGENT_INTERRUPT_DECISION_INVALID", new String[]{"governance", "approval.decide"}),
            Map.entry("AGENT_STRUCTURED_OUTPUT", new String[]{"model", "model.generate"}),
            Map.entry("AGENT_POLICY_DENIED", new String[]{"governance", "policy.authorize"}),
            Map.entry("POLICY_ERROR", new String[]{"governance", "policy.authorize"}),
            Map.entry("TOOL_NOT_FOUND", new String[]{"tool", "tool.resolve"}),
            Map.entry("CHECKPOINT_TYPE_NOT_ALLOWED", new String[]{"governance", "checkpoint.decode"}),
            Map.entry("CHECKPOINT_ERROR", new String[]{"lifecycle", "checkpoint.store"}),
            Map.entry("PLUGIN_INVALID_MANIFEST", new String[]{"configuration", "plugin.validate"}),
            Map.entry("MCP_ERROR", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_PROTOCOL", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_TRANSPORT", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_HANDSHAKE", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_PAGINATION", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_RPC", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_TIMEOUT", new String[]{"transport", "mcp.call"}),
            Map.entry("MCP_DUPLICATE_TOOL", new String[]{"configuration", "mcp.call"}),
            Map.entry("MCP_TOOL_ERROR", new String[]{"tool", "mcp.call"}),
            Map.entry("MCP_CLOSED", new String[]{"lifecycle", "mcp.call"}),
            Map.entry("MCP_CANCELLED", new String[]{"lifecycle", "mcp.call"}),
            Map.entry("PRAXO_ERROR", new String[]{"internal", "run.execute"})
    );

    private static final Map<String, String[]> BOUNDARY = Map.ofEntries(
            Map.entry("policy.authorize", new String[]{"AGENT_POLICY_FAILED", "governance"}),
            Map.entry("tool.resolve", new String[]{"TOOL_NOT_FOUND", "tool"}),
            Map.entry("tool.validate", new String[]{"TOOL_ARGUMENTS_INVALID", "tool"}),
            Map.entry("tool.invoke", new String[]{"TOOL_INVOCATION_FAILED", "tool"}),
            Map.entry("tool.result", new String[]{"TOOL_RESULT", "tool"}),
            Map.entry("model.generate", new String[]{"AGENT_MODEL_FAILED", "model"}),
            Map.entry("model.stream", new String[]{"AGENT_MODEL_FAILED", "model"}),
            Map.entry("middleware.invoke", new String[]{"MIDDLEWARE_FAILED", "internal"}),
            Map.entry("hook.invoke", new String[]{"HOOK_FAILED", "internal"}),
            Map.entry("sink.emit", new String[]{"SINK_DELIVERY_FAILED", "transport"}),
            Map.entry("stream.deliver", new String[]{"STREAM_DELIVERY_FAILED", "transport"}),
            Map.entry("run.cleanup", new String[]{"EXECUTION_CLEANUP_FAILED", "lifecycle"})
    );

    private ErrorClassifier() {
    }

    public static ErrorClass classify(Throwable error, String operation) {
        if (error instanceof PraxoException praxo) {
            if ("AGENT_CANCELLED".equals(praxo.code) && CANCELLABLE.contains(operation)) {
                return new ErrorClass("AGENT_CANCELLED", "lifecycle", operation);
            }
            if ("AGENT_DEADLINE_EXCEEDED".equals(praxo.code)
                    && CANCELLABLE.contains(operation)) {
                return new ErrorClass("AGENT_DEADLINE_EXCEEDED", "lifecycle", operation);
            }
            String[] known = KNOWN.get(praxo.code);
            if (known != null) {
                return new ErrorClass(praxo.code, known[0], known[1]);
            }
        }
        if (error instanceof CancellationException && CANCELLABLE.contains(operation)) {
            return new ErrorClass("AGENT_CANCELLED", "lifecycle", operation);
        }
        String[] boundary = BOUNDARY.get(operation);
        if (boundary != null) {
            return new ErrorClass(boundary[0], boundary[1], operation);
        }
        return new ErrorClass("EXECUTION_INTERNAL", "internal", "run.execute");
    }
}
