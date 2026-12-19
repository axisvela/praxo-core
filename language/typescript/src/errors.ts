export class PraxoError extends Error {
  readonly code: string;
  readonly secondaryErrors: unknown[] = [];

  constructor(message: string, code = "PRAXO_ERROR") {
    super(message);
    this.name = "PraxoError";
    this.code = code;
  }

  addSecondary(error: unknown): void {
    if (error === undefined || error === null || error === this) return;
    if (!this.secondaryErrors.includes(error)) {
      this.secondaryErrors.push(error);
    }
  }
}

export function attachSecondaryError(primary: unknown, secondary: unknown): unknown {
  if (secondary === undefined || secondary === null || secondary === primary) {
    return primary;
  }
  if (primary instanceof PraxoError) {
    primary.addSecondary(secondary);
    if (primary.cause === undefined) {
      Object.defineProperty(primary, "cause", {
        value: secondary,
        configurable: true,
        writable: true,
        enumerable: false,
      });
    }
    return primary;
  }
  if (primary instanceof Error) {
    if (primary.cause === undefined) {
      Object.defineProperty(primary, "cause", {
        value: secondary,
        configurable: true,
        writable: true,
        enumerable: false,
      });
    }
    const existing = (primary as Error & { secondaryErrors?: unknown[] })
      .secondaryErrors;
    if (Array.isArray(existing)) {
      if (!existing.includes(secondary)) existing.push(secondary);
    } else {
      Object.defineProperty(primary, "secondaryErrors", {
        value: [secondary],
        configurable: true,
        writable: true,
        enumerable: false,
      });
    }
  }
  return primary;
}

export function secondaryErrors(error: unknown): unknown[] {
  if (error instanceof PraxoError) return [...error.secondaryErrors];
  if (error instanceof Error) {
    const existing = (error as Error & { secondaryErrors?: unknown[] })
      .secondaryErrors;
    return Array.isArray(existing) ? [...existing] : [];
  }
  return [];
}

export class MaxStepsError extends PraxoError {
  constructor(message = "agent: max steps exceeded") {
    super(message, "AGENT_MAX_STEPS");
    this.name = "MaxStepsError";
  }
}

export class MaxTokensError extends PraxoError {
  constructor(message = "agent: max tokens exceeded") {
    super(message, "AGENT_MAX_TOKENS");
    this.name = "MaxTokensError";
  }
}

export class DeadlineExceededError extends PraxoError {
  constructor(message = "agent: execution deadline exceeded") {
    super(message, "AGENT_DEADLINE_EXCEEDED");
    this.name = "DeadlineExceededError";
  }
}

export class StreamDeliveryError extends PraxoError {
  readonly cause?: unknown;

  constructor(message = "STREAM_DELIVERY_FAILED", cause?: unknown) {
    super(message, "STREAM_DELIVERY_FAILED");
    this.name = "StreamDeliveryError";
    this.cause = cause;
  }
}

export class ContextBudgetError extends PraxoError {
  constructor(message = "agent: context budget exceeded") {
    super(message, "AGENT_CONTEXT_BUDGET");
    this.name = "ContextBudgetError";
  }
}

export class ModelCallLimitError extends PraxoError {
  constructor(message = "agent: model call limit exceeded") {
    super(message, "AGENT_MODEL_CALL_LIMIT");
    this.name = "ModelCallLimitError";
  }
}

export class ToolCallLimitError extends PraxoError {
  constructor(message = "agent: tool call limit exceeded") {
    super(message, "AGENT_TOOL_CALL_LIMIT");
    this.name = "ToolCallLimitError";
  }
}

export class ApprovalDeniedError extends PraxoError {
  constructor(message = "agent: tool call denied by approval") {
    super(message, "AGENT_APPROVAL_DENIED");
    this.name = "ApprovalDeniedError";
  }
}

export class InterruptUnhandledError extends PraxoError {
  constructor(message = "agent: approval handler not configured") {
    super(message, "AGENT_INTERRUPT_UNHANDLED");
    this.name = "InterruptUnhandledError";
  }
}

export class InterruptDecisionInvalidError extends PraxoError {
  constructor(message = "agent: invalid interrupt decision") {
    super(message, "AGENT_INTERRUPT_DECISION_INVALID");
    this.name = "InterruptDecisionInvalidError";
  }
}

export class ToolNotSelectedError extends PraxoError {
  constructor(message = "agent: tool not selected") {
    super(message, "AGENT_TOOL_NOT_SELECTED");
    this.name = "ToolNotSelectedError";
  }
}

export class StructuredOutputError extends PraxoError {
  constructor(message = "agent: structured output validation failed") {
    super(message, "AGENT_STRUCTURED_OUTPUT");
    this.name = "StructuredOutputError";
  }
}

export class TypeNotAllowedError extends PraxoError {
  constructor(message: string) {
    super(message, "CHECKPOINT_TYPE_NOT_ALLOWED");
    this.name = "TypeNotAllowedError";
  }
}

export class CheckpointError extends PraxoError {
  constructor(message: string) {
    super(message, "CHECKPOINT_ERROR");
    this.name = "CheckpointError";
  }
}

export class PluginError extends PraxoError {
  constructor(message: string) {
    super(message, "PLUGIN_INVALID_MANIFEST");
    this.name = "PluginError";
  }
}

export class AbortError extends PraxoError {
  constructor(message = "agent: aborted") {
    super(message, "AGENT_ABORTED");
    this.name = "AbortError";
  }
}

export class PolicyError extends PraxoError {
  constructor(message: string) {
    super(message, "POLICY_ERROR");
    this.name = "PolicyError";
  }
}

export class PolicyDeniedError extends PraxoError {
  constructor(message: string) {
    super(message, "AGENT_POLICY_DENIED");
    this.name = "PolicyDeniedError";
  }
}

export class ToolNotFoundError extends PraxoError {
  constructor(message: string) {
    super(message, "TOOL_NOT_FOUND");
    this.name = "ToolNotFoundError";
  }
}

export class McpError extends PraxoError {
  constructor(message: string, code = "MCP_ERROR") {
    super(message, code);
    this.name = "McpError";
  }
}

export class McpProtocolError extends PraxoError {
  constructor(message: string) {
    super(message, "MCP_PROTOCOL");
    this.name = "McpProtocolError";
  }
}

export class McpTransportError extends PraxoError {
  constructor(message: string) {
    super(message, "MCP_TRANSPORT");
    this.name = "McpTransportError";
  }
}

export class McpTimeoutError extends PraxoError {
  constructor(message = "mcp: request timed out") {
    super(message, "MCP_TIMEOUT");
    this.name = "McpTimeoutError";
  }
}

export class McpCancelledError extends PraxoError {
  constructor(message = "mcp: request cancelled") {
    super(message, "MCP_CANCELLED");
    this.name = "McpCancelledError";
  }
}

export class McpToolError extends PraxoError {
  constructor(message: string) {
    super(message, "MCP_TOOL_ERROR");
    this.name = "McpToolError";
  }
}
