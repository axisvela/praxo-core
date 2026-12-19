from __future__ import annotations

import asyncio
from dataclasses import dataclass

from .errors import (
    ApprovalDeniedError,
    BodyTooLargeError,
    ContextBudgetError,
    DeadlineExceededError,
    DrainCanceledError,
    DrainTimeoutError,
    InterruptDecisionInvalidError,
    InterruptUnhandledError,
    InvalidTransitionError,
    MaxStepsError,
    MaxTokensError,
    ModelCallLimitError,
    NotActiveError,
    PolicyDeniedError,
    PolicyError,
    StreamDeliveryError,
    StructuredOutputError,
    ToolCallLimitError,
    ToolNotFoundError,
    ToolNotSelectedError,
    TypeNotAllowedError,
    UnderflowError,
)


@dataclass(frozen=True)
class ErrorClass:
    code: str
    category: str
    operation: str


_CANCELLABLE = {"run.execute", "model.generate", "model.stream", "tool.invoke"}

_BOUNDARY = {
    "policy.authorize": ("AGENT_POLICY_FAILED", "governance"),
    "tool.resolve": ("TOOL_NOT_FOUND", "tool"),
    "tool.validate": ("TOOL_ARGUMENTS_INVALID", "tool"),
    "tool.invoke": ("TOOL_INVOCATION_FAILED", "tool"),
    "tool.result": ("TOOL_RESULT", "tool"),
    "model.generate": ("AGENT_MODEL_FAILED", "model"),
    "model.stream": ("AGENT_MODEL_FAILED", "model"),
    "middleware.invoke": ("MIDDLEWARE_FAILED", "internal"),
    "hook.invoke": ("HOOK_FAILED", "internal"),
    "sink.emit": ("SINK_DELIVERY_FAILED", "transport"),
    "stream.deliver": ("STREAM_DELIVERY_FAILED", "transport"),
    "run.cleanup": ("EXECUTION_CLEANUP_FAILED", "lifecycle"),
}


def _boundary(operation: str) -> ErrorClass:
    code, category = _BOUNDARY.get(operation, ("EXECUTION_INTERNAL", "internal"))
    return ErrorClass(code, category, operation if operation in _BOUNDARY else "run.execute")


def classify_error(error: BaseException, operation: str) -> ErrorClass:
    if isinstance(error, StreamDeliveryError):
        return ErrorClass("STREAM_DELIVERY_FAILED", "transport", "stream.deliver")
    if isinstance(error, MaxStepsError):
        return ErrorClass("AGENT_MAX_STEPS", "resource", "run.execute")
    if isinstance(error, MaxTokensError):
        return ErrorClass("AGENT_MAX_TOKENS", "resource", "run.execute")
    if isinstance(error, DeadlineExceededError) and operation in _CANCELLABLE:
        return ErrorClass("AGENT_DEADLINE_EXCEEDED", "lifecycle", operation)
    if isinstance(error, TimeoutError) and not isinstance(error, DeadlineExceededError):
        return _boundary(operation)
    if isinstance(error, ApprovalDeniedError):
        return ErrorClass("AGENT_APPROVAL_DENIED", "governance", "approval.decide")
    if isinstance(error, InterruptUnhandledError):
        return ErrorClass("AGENT_INTERRUPT_UNHANDLED", "configuration", "approval.decide")
    if isinstance(error, InterruptDecisionInvalidError):
        return ErrorClass(
            "AGENT_INTERRUPT_DECISION_INVALID", "governance", "approval.decide"
        )
    if isinstance(error, PolicyDeniedError):
        return ErrorClass("AGENT_POLICY_DENIED", "governance", "policy.authorize")
    if isinstance(error, PolicyError):
        return ErrorClass("POLICY_ERROR", "governance", "policy.authorize")
    if isinstance(error, ToolNotFoundError):
        return ErrorClass("TOOL_NOT_FOUND", "tool", "tool.resolve")
    if isinstance(error, ToolNotSelectedError):
        return ErrorClass("AGENT_TOOL_NOT_SELECTED", "governance", "tool.authorize")
    if isinstance(error, ContextBudgetError):
        return ErrorClass("AGENT_CONTEXT_BUDGET", "resource", "context.prepare")
    if isinstance(error, ModelCallLimitError):
        return ErrorClass("AGENT_MODEL_CALL_LIMIT", "resource", "model.generate")
    if isinstance(error, ToolCallLimitError):
        return ErrorClass("AGENT_TOOL_CALL_LIMIT", "resource", "tool.invoke")
    if isinstance(error, StructuredOutputError):
        return ErrorClass("AGENT_STRUCTURED_OUTPUT", "model", "model.generate")
    if isinstance(error, TypeNotAllowedError):
        return ErrorClass("CHECKPOINT_TYPE_NOT_ALLOWED", "governance", "checkpoint.decode")
    if isinstance(error, BodyTooLargeError):
        return ErrorClass("HTTP_BODY_TOO_LARGE", "resource", "http.read")
    if isinstance(error, NotActiveError):
        return ErrorClass("PLUGIN_NOT_ACTIVE", "lifecycle", "plugin.transition")
    if isinstance(error, InvalidTransitionError):
        return ErrorClass("PLUGIN_INVALID_TRANSITION", "lifecycle", "plugin.transition")
    if isinstance(error, DrainTimeoutError):
        return ErrorClass("PLUGIN_DRAIN_TIMEOUT", "lifecycle", "plugin.drain")
    if isinstance(error, DrainCanceledError):
        return ErrorClass("PLUGIN_DRAIN_CANCELED", "lifecycle", "plugin.drain")
    if isinstance(error, UnderflowError):
        return ErrorClass("PLUGIN_INFLIGHT_UNDERFLOW", "internal", "plugin.release")
    if isinstance(error, asyncio.CancelledError) and operation in _CANCELLABLE:
        return ErrorClass("AGENT_CANCELLED", "lifecycle", operation)
    return _boundary(operation)
