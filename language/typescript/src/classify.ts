import { DeadlineExceededError, PraxoError } from "./errors";

export interface ErrorClass {
  code: string;
  category: string;
  operation: string;
}

const CANCELLABLE = new Set([
  "run.execute",
  "model.generate",
  "model.stream",
  "tool.invoke",
]);

const CODE_MAP: Record<string, [string, string]> = {
  AGENT_MAX_STEPS: ["resource", "run.execute"],
  AGENT_MAX_TOKENS: ["resource", "run.execute"],
  STREAM_DELIVERY_FAILED: ["transport", "stream.deliver"],
  AGENT_CONTEXT_BUDGET: ["resource", "context.prepare"],
  AGENT_MODEL_CALL_LIMIT: ["resource", "model.generate"],
  AGENT_TOOL_CALL_LIMIT: ["resource", "tool.invoke"],
  AGENT_APPROVAL_DENIED: ["governance", "approval.decide"],
  AGENT_INTERRUPT_UNHANDLED: ["configuration", "approval.decide"],
  AGENT_INTERRUPT_DECISION_INVALID: ["governance", "approval.decide"],
  AGENT_TOOL_NOT_SELECTED: ["governance", "tool.authorize"],
  AGENT_STRUCTURED_OUTPUT: ["model", "model.generate"],
  AGENT_ABORTED: ["lifecycle", "run.execute"],
  AGENT_POLICY_DENIED: ["governance", "policy.authorize"],
  POLICY_ERROR: ["governance", "policy.authorize"],
  TOOL_NOT_FOUND: ["tool", "tool.resolve"],
  CHECKPOINT_TYPE_NOT_ALLOWED: ["governance", "checkpoint.decode"],
  CHECKPOINT_ERROR: ["lifecycle", "checkpoint.store"],
  PLUGIN_INVALID_MANIFEST: ["configuration", "plugin.validate"],
  MCP_ERROR: ["transport", "mcp.call"],
  MCP_PROTOCOL: ["transport", "mcp.call"],
  MCP_TRANSPORT: ["transport", "mcp.call"],
  MCP_TIMEOUT: ["transport", "mcp.call"],
  MCP_CANCELLED: ["lifecycle", "mcp.call"],
  MCP_TOOL_ERROR: ["tool", "mcp.call"],
  PRAXO_ERROR: ["internal", "run.execute"],
};

const BOUNDARY: Record<string, [string, string]> = {
  "policy.authorize": ["AGENT_POLICY_FAILED", "governance"],
  "tool.resolve": ["TOOL_NOT_FOUND", "tool"],
  "tool.validate": ["TOOL_ARGUMENTS_INVALID", "tool"],
  "tool.invoke": ["TOOL_INVOCATION_FAILED", "tool"],
  "tool.result": ["TOOL_RESULT", "tool"],
  "model.generate": ["AGENT_MODEL_FAILED", "model"],
  "model.stream": ["AGENT_MODEL_FAILED", "model"],
  "middleware.invoke": ["MIDDLEWARE_FAILED", "internal"],
  "hook.invoke": ["HOOK_FAILED", "internal"],
  "sink.emit": ["SINK_DELIVERY_FAILED", "transport"],
  "stream.deliver": ["STREAM_DELIVERY_FAILED", "transport"],
  "run.cleanup": ["EXECUTION_CLEANUP_FAILED", "lifecycle"],
};

function boundary(operation: string): ErrorClass {
  const entry = BOUNDARY[operation];
  return entry
    ? { code: entry[0], category: entry[1], operation }
    : { code: "EXECUTION_INTERNAL", category: "internal", operation: "run.execute" };
}

export function classifyError(error: unknown, operation: string): ErrorClass {
  if (error instanceof DeadlineExceededError) {
    if (CANCELLABLE.has(operation)) {
      return { code: "AGENT_DEADLINE_EXCEEDED", category: "lifecycle", operation };
    }
    return boundary(operation);
  }
  if (error instanceof PraxoError) {
    if (error.code === "AGENT_CANCELLED" && CANCELLABLE.has(operation)) {
      return { code: "AGENT_CANCELLED", category: "lifecycle", operation };
    }
    const entry = CODE_MAP[error.code];
    if (entry) {
      return { code: error.code, category: entry[0], operation: entry[1] };
    }
  }
  if (
    error instanceof Error &&
    error.name === "AbortError" &&
    CANCELLABLE.has(operation)
  ) {
    return { code: "AGENT_CANCELLED", category: "lifecycle", operation };
  }
  return boundary(operation);
}
