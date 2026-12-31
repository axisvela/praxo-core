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
    attach_secondary,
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
from .lifecycle import (
    LIFECYCLE_TOOL_ACTION,
    LIFECYCLE_TOOL_ATTEMPT,
    _lifecycle_action,
    _lifecycle_attempt,
)
from .middleware import ToolCall as MiddlewareToolCall, ToolResult, maybe_await
from .model import ROLE_TOOL, Message
from .policy import Action
from .stream import STREAM_TASKS, STREAM_UPDATES, StreamPart
from .tool import _spec_for_tool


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
    action_id: str = ""


def tool_specs(agent: Any) -> list[Any]:
    if agent.governed_tools is not None:
        bindings = agent._governed_tool_bindings or {}
        specs = [_spec_for_tool(tool) for tool in bindings.values()]
        return sorted(specs, key=lambda spec: spec.name)
    if agent._execution_options.tools is None:
        return []
    specs = agent._execution_options.tools.specs()
    if agent._execution_options.allowed_tools:
        allowed = set(agent._execution_options.allowed_tools)
        specs = [spec for spec in specs if spec.name in allowed]
    return specs


def _resolve_tool(agent: Any, name: str) -> Any:
    if agent.governed_tools is not None:
        bindings = agent._governed_tool_bindings or {}
        tool = bindings.get(name)
        if tool is None:
            raise ToolNotFoundError(f"tool not found: {name}")
        return tool
    if agent._execution_options.tools is None:
        raise ToolNotFoundError(f"tool {name} is not registered")
    return agent._execution_options.tools.get(name)


def tool_allowed(agent: Any, name: str) -> bool:
    if agent.governed_tools is not None:
        return name in agent.governed_tools
    return (
        not agent._execution_options.allowed_tools
        or name in agent._execution_options.allowed_tools
    )


async def invoke_tools(
    agent: Any,
    calls: list[Any],
    run_id: str,
    session_id: str,
    step: int,
    base_messages: int,
) -> tuple[list[Message], list[Any]]:
    if agent._execution_options.max_parallel_tools <= 1 or len(calls) <= 1:
        messages_out: list[Message] = []
        effective: list[Any] = []
        for index, call in enumerate(calls):
            message, active = await invoke_tool(
                agent,
                call,
                run_id,
                session_id,
                step,
                base_messages + len(messages_out) + 1,
                index,
            )
            messages_out.append(message)
            effective.append(active)
        return messages_out, effective
    prepared = [
        await prepare_tool(agent, call, run_id, session_id, step, index)
        for index, call in enumerate(calls)
    ]
    limit = min(agent._execution_options.max_parallel_tools, len(prepared))
    semaphore = asyncio.Semaphore(limit)

    async def run(item: _PreparedTool) -> ToolResult:
        async with semaphore:
            if item.skip:
                return await execute_tool(agent, item)
            async with _lifecycle_action(
                agent._execution_options.lifecycle,
                LIFECYCLE_TOOL_ACTION,
                item.action_id,
            ):
                return await execute_tool(agent, item)

    results = await asyncio.gather(*(run(item) for item in prepared))
    messages_out: list[Message] = []
    effective: list[Any] = []
    first_error: BaseException | None = None
    success_count = 0
    for item, result in zip(prepared, results):
        try:
            message = await finish_tool(agent, item, result, step)
            messages_out.append(message)
            effective.append(item.call)
            success_count += 1
            if first_error is None:
                await agent._emit_stream(
                    StreamPart(
                        run_id=run_id,
                        session_id=session_id,
                        kind=STREAM_UPDATES,
                        step=step,
                        data={
                            "messages": base_messages + success_count,
                            "tool": item.call.name,
                        },
                    )
                )
        except BaseException as exc:
            if first_error is None:
                first_error = exc
    if first_error is not None:
        raise first_error
    return messages_out, effective


async def invoke_tool(
    agent: Any,
    call: Any,
    run_id: str,
    session_id: str,
    step: int,
    message_count: int,
    index: int = 0,
) -> tuple[Message, Any]:
    prepared = await prepare_tool(agent, call, run_id, session_id, step, index)
    if prepared.skip:
        result = await execute_tool(agent, prepared)
    else:
        async with _lifecycle_action(
            agent._execution_options.lifecycle,
            LIFECYCLE_TOOL_ACTION,
            prepared.action_id,
        ):
            result = await execute_tool(agent, prepared)
    message = await finish_tool(agent, prepared, result, step)
    await agent._emit_stream(
        StreamPart(
            run_id=run_id,
            session_id=session_id,
            kind=STREAM_UPDATES,
            step=step,
            data={"messages": message_count, "tool": prepared.call.name},
        )
    )
    return message, prepared.call


async def prepare_tool(
    agent: Any,
    call: Any,
    run_id: str,
    session_id: str,
    step: int,
    index: int = 0,
) -> _PreparedTool:
    action_id = f"{run_id}:tool:{step}:{index}"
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
        ),
        action_id,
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
            action_id=action_id,
        )
    skip, result = await apply_interrupt(agent, active, run_id, session_id)
    if skip:
        return _PreparedTool(
            middleware_call=tool_call,
            call=active,
            execution=active,
            skip=True,
            result=result,
            action_id=action_id,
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
            ),
            action_id,
        )
    execution = copy.deepcopy(active)
    tool = _resolve_tool(agent, execution.name)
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
    await agent._emit_stream(
        StreamPart(
            run_id=run_id,
            session_id=session_id,
            kind=STREAM_TASKS,
            step=step,
            data={
                "status": "start",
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
        action_id=action_id,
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
    call_snapshot = copy.deepcopy(call)
    interrupt_call = copy.deepcopy(call)
    interrupt = Interrupt(run_id, session_id, interrupt_call)
    if agent._execution_options.on_interrupt_decision is not None:
        decision = await maybe_await(
            agent._execution_options.on_interrupt_decision(interrupt)
        )
        _check_approval_call_unchanged(call, call_snapshot, interrupt, call_snapshot)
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
                f"agent: tool call denied by approval: {call_snapshot.name}: "
                f"{decision.reason}"
            )
        if decision.action == INTERRUPT_RESPOND:
            return True, decision.response
        raise InterruptDecisionInvalidError(
            f"agent: invalid interrupt decision: {decision.action!r}"
        )
    approved = await maybe_await(agent._execution_options.on_interrupt(interrupt))
    _check_approval_call_unchanged(call, call_snapshot, interrupt, call_snapshot)
    if not approved:
        raise ApprovalDeniedError(
            f"agent: tool call denied by approval: {call_snapshot.name}"
        )
    return False, None


def _check_approval_call_unchanged(
    call: Any, snapshot: Any, interrupt: Interrupt, interrupt_snapshot: Any
) -> None:
    if (
        call.id != snapshot.id
        or call.name != snapshot.name
        or not _json_equal(call.arguments, snapshot.arguments)
        or interrupt.call.id != interrupt_snapshot.id
        or interrupt.call.name != interrupt_snapshot.name
        or not _json_equal(interrupt.call.arguments, interrupt_snapshot.arguments)
    ):
        raise ApprovalDeniedError(
            f"agent: tool call denied by approval: {snapshot.name}: "
            "arguments changed after approval"
        )


async def execute_tool(agent: Any, prepared: _PreparedTool) -> ToolResult:
    if prepared.skip:
        return ToolResult(value=prepared.result, error=prepared.error)
    try:
        async with _lifecycle_attempt(
            agent._execution_options.lifecycle,
            LIFECYCLE_TOOL_ATTEMPT,
            "tool",
        ):
            value = await prepared.tool.invoke(
                copy.deepcopy(prepared.call.arguments)
            )
        return ToolResult(value=value)
    except Exception as exc:
        return ToolResult(value=None, error=exc)


async def _emit_task_end(
    agent: Any, prepared: _PreparedTool, result: ToolResult, step: int
) -> None:
    data: dict[str, Any] = {
        "status": "end",
        "name": prepared.call.name,
        "result": result.value,
    }
    if result.error is not None:
        data["error"] = str(result.error)
    await agent._emit_stream(
        StreamPart(
            run_id=prepared.middleware_call.run_id,
            session_id=prepared.middleware_call.session_id,
            kind=STREAM_TASKS,
            step=step,
            data=data,
        )
    )


async def finish_tool(
    agent: Any, prepared: _PreparedTool, result: ToolResult, step: int
) -> Message:
    observer_error: BaseException | None = None
    try:
        await agent._after_tool(prepared.middleware_call, result)
    except BaseException as exc:
        observer_error = exc
    if result.error is not None:
        if observer_error is not None:
            attach_secondary(result.error, observer_error)
            note = (
                "after_tool observer failed: "
                f"{type(observer_error).__name__}: {observer_error}"
            )
            try:
                result.error.add_note(note)
            except AttributeError:
                pass
        try:
            await _emit_task_end(agent, prepared, result, step)
        except BaseException as stream_error:
            attach_secondary(result.error, stream_error)
        raise result.error
    if observer_error is not None:
        raise observer_error
    await _emit_task_end(agent, prepared, result, step)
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
