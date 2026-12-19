from __future__ import annotations

from typing import Any


class PraxoError(Exception):
    code = "PRAXO_ERROR"

    def __init__(self, message: str | None = None) -> None:
        super().__init__(message or self.code)
        self.message = message or self.code
        self.secondary_errors: list[BaseException] = []

    def add_secondary(self, error: BaseException) -> None:
        if error is self or error is None:
            return
        if not any(existing is error for existing in self.secondary_errors):
            self.secondary_errors.append(error)


def attach_secondary(primary: BaseException, secondary: BaseException) -> BaseException:
    if secondary is None or secondary is primary:
        return primary
    if isinstance(primary, PraxoError):
        primary.add_secondary(secondary)
        return primary
    existing = getattr(primary, "__secondary_errors__", None)
    if not isinstance(existing, list):
        existing = []
        try:
            setattr(primary, "__secondary_errors__", existing)
        except Exception:
            return primary
    if not any(item is secondary for item in existing):
        existing.append(secondary)
    return primary


def secondary_errors(error: BaseException) -> list[BaseException]:
    if isinstance(error, PraxoError):
        return list(error.secondary_errors)
    existing = getattr(error, "__secondary_errors__", None)
    return list(existing) if isinstance(existing, list) else []


class MaxStepsError(PraxoError):
    code = "AGENT_MAX_STEPS"


class MaxTokensError(PraxoError):
    code = "AGENT_MAX_TOKENS"


class DeadlineExceededError(PraxoError):
    code = "AGENT_DEADLINE_EXCEEDED"


class StreamDeliveryError(PraxoError):
    code = "STREAM_DELIVERY_FAILED"


class ApprovalDeniedError(PraxoError):
    code = "AGENT_APPROVAL_DENIED"


class InterruptUnhandledError(PraxoError):
    code = "AGENT_INTERRUPT_UNHANDLED"


class ContextBudgetError(PraxoError):
    code = "AGENT_CONTEXT_BUDGET"


class SubagentUpdateUnsupportedError(PraxoError):
    code = "AGENT_SUBAGENT_UPDATE_UNSUPPORTED"


class RubricFailedError(PraxoError):
    code = "AGENT_RUBRIC_FAILED"


class InterruptDecisionInvalidError(PraxoError):
    code = "AGENT_INTERRUPT_DECISION_INVALID"


class ModelCallLimitError(PraxoError):
    code = "AGENT_MODEL_CALL_LIMIT"


class ToolCallLimitError(PraxoError):
    code = "AGENT_TOOL_CALL_LIMIT"


class StructuredOutputError(PraxoError):
    code = "AGENT_STRUCTURED_OUTPUT"


class ToolNotSelectedError(PraxoError):
    code = "AGENT_TOOL_NOT_SELECTED"


class CheckpointError(PraxoError):
    code = "CHECKPOINT_ERROR"


class TypeNotAllowedError(PraxoError):
    code = "CHECKPOINT_TYPE_NOT_ALLOWED"


class BodyTooLargeError(PraxoError):
    code = "HTTP_BODY_TOO_LARGE"


class NotActiveError(PraxoError):
    code = "PLUGIN_NOT_ACTIVE"


class InvalidTransitionError(PraxoError):
    code = "PLUGIN_INVALID_TRANSITION"


class DrainTimeoutError(PraxoError):
    code = "PLUGIN_DRAIN_TIMEOUT"


class DrainCanceledError(PraxoError):
    code = "PLUGIN_DRAIN_CANCELED"


class UnderflowError(PraxoError):
    code = "PLUGIN_INFLIGHT_UNDERFLOW"


class PolicyError(PraxoError):
    code = "POLICY_ERROR"


class PolicyDeniedError(PraxoError):
    code = "AGENT_POLICY_DENIED"


class PluginError(PraxoError):
    code = "PLUGIN_INVALID_MANIFEST"


class ToolNotFoundError(PraxoError):
    code = "TOOL_NOT_FOUND"


class MCPError(PraxoError):
    code = "MCP_ERROR"


class MCPProtocolError(MCPError):
    code = "MCP_PROTOCOL"


class MCPTransportError(MCPError):
    code = "MCP_TRANSPORT"


class MCPHandshakeError(MCPError):
    code = "MCP_HANDSHAKE"


class MCPPaginationError(MCPError):
    code = "MCP_PAGINATION"


class MCPDuplicateToolError(MCPError):
    code = "MCP_DUPLICATE_TOOL"


class MCPToolError(MCPError):
    code = "MCP_TOOL_ERROR"


class MCPRPCError(MCPError):
    code = "MCP_RPC"

    def __init__(
        self,
        message: str | None = None,
        rpc_code: int | None = None,
        data: Any = None,
    ) -> None:
        super().__init__(message)
        self.rpc_code = rpc_code
        self.data = data


class MCPTimeoutError(MCPError):
    code = "MCP_TIMEOUT"


class MCPClosedError(MCPError):
    code = "MCP_CLOSED"
