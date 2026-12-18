from __future__ import annotations

import asyncio
import copy
import json
from dataclasses import dataclass
from typing import Any

from .errors import (
    ApprovalDeniedError,
    InterruptDecisionInvalidError,
    InterruptUnhandledError,
    ToolNotFoundError,
)
from .event import Event
from .hitl import (
    INTERRUPT_APPROVE,
    INTERRUPT_EDIT,
    INTERRUPT_REJECT,
    INTERRUPT_RESPOND,
    Interrupt,
    InterruptDecision,
)
from .middleware import ToolCall as MiddlewareToolCall, ToolResult, maybe_await
from .model import ROLE_TOOL, Message
from .policy import Action


def _json_equal(left: Any, right: Any) -> bool:
    if isinstance(left, bool) or isinstance(right, bool):
        return (
            isinstance(left, bool)
            and isinstance(right, bool)
            and left == right
        )
    if isinstance(left, (int, float)) and isinstance(right, (int, float)):
        return type(left) is type(right) and left == right
    if isinstance(left, str) or isinstance(right, str):
        return isinstance(left, str) and isinstance(right, str) and left == right
    if left is None or right is None:
        return left is None and right is None
    if isinstance(left, dict) or isinstance(right, dict):
        if not (isinstance(left, dict) and isinstance(right, dict)):
            return False
        if left.keys() != right.keys():
            return False
        return all(_json_equal(left[key], right[key]) for key in left)
    if isinstance(left, list) or isinstance(right, list):
        if not (isinstance(left, list) and isinstance(right, list)):
            return False
        return len(left) == len(right) and all(
            _json_equal(a, b) for a, b in zip(left, right)
        )
    return type(left) is type(right) and left == right


@dataclass
class _PreparedTool:
    middleware_call: MiddlewareToolCall
    call: Any
    execution: Any | None = None
    tool: Any | None = None
    skip: bool = False
    result: Any = None
    error: BaseException | None = None


def tool_specs(agent: Any) -> list[Any]:
    if agent._execution_options.tools is None:
        return []
    specs = agent._execution_options.tools.specs()
    if agent.governed_tools is not None:
        return [spec for spec in specs if spec.name in agent.governed_tools]
    if agent._execution_options.allowed_tools:
        allowed = set(agent._execution_options.allowed_tools)
        specs = [spec for spec in specs if spec.name in allowed]
    return specs


def tool_allowed(agent: Any, name: str) -> bool:
    if agent.governed_tools is not None:
        return name in agent.governed_tools
    return (
        not agent._execution_options.allowed_tools
        or name in agent._execution_options.allowed_tools
    )


async def invoke_tools(
    agent: Any, calls: list[Any], run_id: str, session_id: str
) -> tuple[list[Message], list[Any]]:
    if agent._execution_options.max_parallel_tools <= 1 or len(calls) <= 1:
        messages_out: list[Message] = []
        effective: list[Any] = []
        for call in calls:
            message, active = await invoke_tool(agent, call, run_id, session_id)
            messages_out.append(message)
            effective.append(active)
        return messages_out, effective
    prepared = [
        await prepare_tool(agent, call, run_id, session_id) for call in calls
    ]
    limit = min(agent._execution_options.max_parallel_tools, len(prepared))
    semaphore = asyncio.Semaphore(limit)

    async def run(item: _PreparedTool) -> ToolResult:
        async with semaphore:
            return await execute_tool(agent, item)

    results = await asyncio.gather(*(run(item) for item in prepared))
    messages_out: list[Message] = []
    first_error: BaseException | None = None
    for item, result in zip(prepared, results):
        try:
            messages_out.append(await finish_tool(agent, item, result))
        except BaseException as exc:
            if first_error is None:
                first_error = exc
    if first_error is not None:
        raise first_error
    return messages_out, [item.call for item in prepared]


async def invoke_tool(
    agent: Any, call: Any, run_id: str, session_id: str
) -> tuple[Message, Any]:
    prepared = await prepare_tool(agent, call, run_id, session_id)
    result = await execute_tool(agent, prepared)
    message = await finish_tool(agent, prepared, result)
    return message, prepared.call


async def prepare_tool(
    agent: Any, call: Any, run_id: str, session_id: str
) -> _PreparedTool:
    original_name = call.name
    original_arguments = copy.deepcopy(call.arguments)
    if not tool_allowed(agent, original_name):
        raise ValueError(f"agent: tool {original_name} is not allowed")
    await agent._authorize(
        Action(
            kind="tool.invoke",
            session_id=session_id,
            tool_name=original_name,
            arguments=copy.deepcopy(original_arguments),
        )
    )
    if agent._execution_options.tools is None:
        raise ToolNotFoundError(f"tool {original_name} is not registered")
    tool_call = MiddlewareToolCall(run_id, session_id, call)
    await agent._before_tool(tool_call)
    active = tool_call.call
    if tool_call.skip:
        return _PreparedTool(
            middleware_call=tool_call,
            call=active,
            execution=active,
            skip=True,
            result=tool_call.result,
            error=tool_call.error,
        )
    skip, result = await apply_interrupt(agent, active, run_id, session_id)
    if skip:
        return _PreparedTool(
            middleware_call=tool_call,
            call=active,
            execution=active,
            skip=True,
            result=result,
        )
    if not tool_allowed(agent, active.name):
        raise ValueError(f"agent: tool {active.name} is not allowed")
    if (
        active.name != original_name
        or not _json_equal(active.arguments, original_arguments)
    ):
        await agent._authorize(
            Action(
                kind="tool.invoke",
                session_id=session_id,
                tool_name=active.name,
                arguments=copy.deepcopy(active.arguments),
            )
        )
    execution = copy.deepcopy(active)
    tool = agent._execution_options.tools.get(execution.name)
    await agent._emit(
        Event(
            "tool.call",
            session_id,
            run_id,
            {
                "name": execution.name,
                "arguments": copy.deepcopy(execution.arguments),
            },
        )
    )
    return _PreparedTool(
        middleware_call=tool_call,
        call=execution,
        execution=execution,
        tool=tool,
    )


async def apply_interrupt(
    agent: Any, call: Any, run_id: str, session_id: str
) -> tuple[bool, Any]:
    if call.name not in agent._execution_options.interrupt_on:
        return False, None
    if (
        agent._execution_options.on_interrupt_decision is None
        and agent._execution_options.on_interrupt is None
    ):
        raise InterruptUnhandledError(
            f"agent: approval handler not configured: {call.name}"
        )
    await agent._emit(
        Event(
            "tool.interrupt",
            session_id,
            run_id,
            {
                "name": call.name,
                "arguments": copy.deepcopy(call.arguments),
            },
        )
    )
    interrupt = Interrupt(run_id, session_id, call)
    if agent._execution_options.on_interrupt_decision is not None:
        decision = await maybe_await(
            agent._execution_options.on_interrupt_decision(interrupt)
        )
        if not isinstance(decision, InterruptDecision):
            raise InterruptDecisionInvalidError(
                "agent: invalid interrupt decision"
            )
        if decision.action == INTERRUPT_APPROVE:
            return False, None
        if decision.action == INTERRUPT_EDIT:
            if decision.arguments is None:
                raise InterruptDecisionInvalidError(
                    "agent: edit requires arguments"
                )
            call.arguments = copy.deepcopy(decision.arguments)
            return False, None
        if decision.action == INTERRUPT_REJECT:
            raise ApprovalDeniedError(
                f"agent: tool call denied by approval: {call.name}: "
                f"{decision.reason}"
            )
        if decision.action == INTERRUPT_RESPOND:
            return True, decision.response
        raise InterruptDecisionInvalidError(
            f"agent: invalid interrupt decision: {decision.action!r}"
        )
    approved = await maybe_await(agent._execution_options.on_interrupt(interrupt))
    if not approved:
        raise ApprovalDeniedError(
            f"agent: tool call denied by approval: {call.name}"
        )
    return False, None


async def execute_tool(agent: Any, prepared: _PreparedTool) -> ToolResult:
    if prepared.skip:
        return ToolResult(value=prepared.result, error=prepared.error)
    try:
        value = await prepared.tool.invoke(
            copy.deepcopy(prepared.call.arguments)
        )
        return ToolResult(value=value)
    except Exception as exc:
        return ToolResult(value=None, error=exc)


async def finish_tool(
    agent: Any, prepared: _PreparedTool, result: ToolResult
) -> Message:
    observer_error: BaseException | None = None
    try:
        await agent._after_tool(prepared.middleware_call, result)
    except BaseException as exc:
        observer_error = exc
    if result.error is not None:
        if observer_error is not None:
            note = (
                "after_tool observer failed: "
                f"{type(observer_error).__name__}: {observer_error}"
            )
            result.error.add_note(note)
        raise result.error
    if observer_error is not None:
        raise observer_error
    active = prepared.call
    try:
        raw = json.dumps(
            result.value, ensure_ascii=False, separators=(",", ":")
        ).encode("utf-8")
    except (TypeError, ValueError) as exc:
        raise ValueError(
            f"agent: tool {active.name} result is not JSON-serializable: {exc}"
        ) from exc
    content = raw.decode("utf-8")
    if (
        agent._execution_options.offloader is not None
        and agent._execution_options.offload_threshold_bytes > 0
        and len(raw) > agent._execution_options.offload_threshold_bytes
    ):
        ref = await agent._execution_options.offloader.offload(
            active.name, active.id, raw
        )
        if not ref:
            raise ValueError("agent: offloader returned an empty placeholder")
        content = ref
    return Message(role=ROLE_TOOL, content=content, tool_id=active.id)
