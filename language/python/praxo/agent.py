from __future__ import annotations

import asyncio
import copy
import json
import time
from dataclasses import dataclass, field
from enum import IntEnum
from typing import Any, Callable

from ._agent_options import _copy_options
from .context import (
    ContextBudget,
    ContextCompactor,
    ModelSummarizer,
    Offloader,
    estimate_tokens,
    load_agents_md,
)
from .errors import (
    ApprovalDeniedError,
    ContextBudgetError,
    InterruptDecisionInvalidError,
    InterruptUnhandledError,
    MaxStepsError,
    MaxTokensError,
    PolicyDeniedError,
    ToolNotFoundError,
)
from .event import Event, Sink
from .hitl import (
    INTERRUPT_APPROVE,
    INTERRUPT_EDIT,
    INTERRUPT_REJECT,
    INTERRUPT_RESPOND,
    Interrupt,
    InterruptApproval,
    InterruptDecision,
    InterruptHandler,
)
from .middleware import (
    Middleware,
    ModelCall,
    ModelMiddleware,
    RunState,
    PIIRedactor,
    StructuredOutput,
    ToolCall as MiddlewareToolCall,
    ToolResult,
    ToolSelector,
    call_limit_middleware,
    fallback_model,
    maybe_await,
    merge_middleware,
    pii_middleware,
    tool_selection_middleware,
)
from .model import (
    ROLE_SYSTEM,
    ROLE_TOOL,
    ROLE_USER,
    Message,
    Model,
    Request,
    Response,
    ResponseFormat,
    Usage,
)
from .policy import Action, Hook
from .tool import Registry


def _json_equal(left: Any, right: Any) -> bool:
    """Compare JSON values without collapsing distinct JSON types.

    Python considers ``1 == True`` and ``0 == False``. Tool arguments are JSON,
    where booleans and numbers are different types, so a bool/number change must
    count as a change and trigger final reauthorization.
    """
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


@dataclass
class Session:
    id: str
    tenant_id: str = "default"
    workspace_id: str = ""
    messages: list[Message] = field(default_factory=list)


@dataclass
class Result:
    run_id: str
    output: str
    steps: int
    usage: Usage = field(default_factory=Usage)


class ToolScopeMode(IntEnum):
    UNSPECIFIED = 0
    NONE = 1
    NAMED = 2
    ALL_REGISTERED = 3


@dataclass
class ToolScope:
    mode: ToolScopeMode
    names: list[str] = field(default_factory=list)


@dataclass
class AgentOptions:
    model: Model
    tools: Registry | None = None
    events: Sink | None = None
    policy: Hook | None = None
    system_prompt: str = ""
    memory_files: list[str] = field(default_factory=list)
    context: ContextBudget | None = None
    compactor: ContextCompactor | None = None
    offloader: Offloader | None = None
    offload_threshold_bytes: int = 0
    middleware: list[Middleware] = field(default_factory=list)
    model_middleware: list[ModelMiddleware] = field(default_factory=list)
    structured_output: StructuredOutput | None = None
    allowed_tools: list[str] = field(default_factory=list)
    tool_selector: ToolSelector | None = None
    pii_redactor: PIIRedactor | None = None
    model_call_limit: int = 0
    tool_call_limit: int = 0
    fallback_model: Model | None = None
    tool_choice: str | None = None
    response_format: ResponseFormat | None = None
    max_steps: int = 8
    max_tokens: int = 0
    max_parallel_tools: int = 1
    on_delta: Callable[[str], Any] | None = None
    interrupt_on: set[str] = field(default_factory=set)
    on_interrupt_decision: InterruptHandler | None = None
    on_interrupt: InterruptApproval | None = None
    require_policy: bool = False
    require_tool_scope: bool = False
    scope: ToolScope | None = None
    allow_no_policy: bool = False
    governed: bool = True
    legacy: bool = False


def _resolve_governed(options: AgentOptions) -> set[str]:
    if options.policy is None and not options.allow_no_policy:
        raise ValueError("agent: policy required unless explicitly allowed absent")
    if options.require_policy and options.allow_no_policy:
        raise ValueError("agent: require policy conflicts with allow no policy")
    if options.scope is not None and options.allowed_tools:
        raise ValueError("agent: legacy allowed_tools and scope must not be combined")
    scope = options.scope
    if scope is None:
        if not options.allowed_tools:
            raise ValueError("agent: explicit tool scope required")
        scope = ToolScope(ToolScopeMode.NAMED, list(options.allowed_tools))
    if scope.mode is ToolScopeMode.NONE:
        return set()
    if scope.mode is ToolScopeMode.NAMED:
        if not scope.names:
            raise ValueError("agent: named scope requires at least one name")
        if options.tools is None:
            raise ValueError("agent: named scope requires a tool registry")
        registered = {spec.name for spec in options.tools.specs()}
        for name in scope.names:
            if name not in registered:
                raise ValueError(f"agent: scoped tool {name!r} is not registered")
        return set(scope.names)
    if scope.mode is ToolScopeMode.ALL_REGISTERED:
        if options.tools is None:
            return set()
        return {spec.name for spec in options.tools.specs()}
    raise ValueError(f"agent: unknown tool scope mode {scope.mode!r}")


class _RedactingModel:
    def __init__(self, model: Model, middleware: Middleware) -> None:
        self._model = model
        self._middleware = middleware

    async def generate(self, request: Request) -> Response:
        call = ModelCall("", "", request)
        if self._middleware.before_model is not None:
            await maybe_await(self._middleware.before_model(call))
        if call.request is None:
            raise ValueError("agent: redaction replaced request with null")
        return await self._model.generate(call.request)


class Agent:
    def __init__(self, options: AgentOptions) -> None:
        options = _copy_options(options)
        if (
            options.pii_redactor is not None
            and isinstance(options.compactor, ModelSummarizer)
            and options.compactor.model is not None
        ):
            options.compactor = ModelSummarizer(
                _RedactingModel(
                    options.compactor.model,
                    pii_middleware(options.pii_redactor),
                ),
                options.compactor.prompt,
                options.compactor.max_summary_tokens,
            )
        self._execution_options = options
        if options.governed and not options.legacy:
            self.governed_tools: set[str] | None = _resolve_governed(options)
        else:
            if options.require_policy and options.policy is None:
                raise ValueError("agent: require policy: policy is required")
            if options.require_tool_scope and not options.allowed_tools:
                raise ValueError(
                    "agent: require tool scope: allowed_tools must not be empty"
                )
            self.governed_tools = None
        self.options = _copy_options(options)
        system_prompt = options.system_prompt
        memory = load_agents_md(options.memory_files)
        if memory:
            system_prompt = (system_prompt + "\n\n" + memory).strip()
        self.system_prompt = system_prompt

        middleware = list(options.middleware)
        if options.structured_output is not None:
            middleware.append(options.structured_output.middleware())
        if options.pii_redactor is not None:
            middleware.append(pii_middleware(options.pii_redactor))
        if options.tool_selector is not None:
            middleware.append(tool_selection_middleware(options.tool_selector))
        if options.model_call_limit > 0 or options.tool_call_limit > 0:
            middleware.append(
                call_limit_middleware(
                    options.model_call_limit, options.tool_call_limit
                )
            )
        self.middleware = merge_middleware(middleware)

        model_middleware = list(options.model_middleware)
        if options.fallback_model is not None:
            model_middleware.append(fallback_model(options.fallback_model))
        self.model_middleware = model_middleware

    async def run(self, session: Session, prompt: str) -> Result:
        model = self._execution_options.model
        if model is None:
            raise ValueError("agent: model is required")
        max_steps = (
            self._execution_options.max_steps
            if self._execution_options.max_steps > 0 else 8
        )
        run_id = f"run-{time.time_ns()}"
        messages = list(session.messages)
        if self.system_prompt:
            messages.insert(
                0, Message(role=ROLE_SYSTEM, content=self.system_prompt)
            )
        messages.append(Message(role=ROLE_USER, content=prompt))
        usage = Usage()

        entered: list[Middleware] = []
        try:
            await self._before_run(RunState(run_id, session, prompt), entered)
        except BaseException as exc:
            try:
                await self._after_run(entered, None, exc)
            except BaseException:
                pass
            raise
        after_run_invoked = False
        completion_started = False
        try:
            await self._emit(Event("run.started", session.id, run_id))
            for step in range(1, max_steps + 1):
                await self._authorize(
                    Action(kind="model.generate", session_id=session.id)
                )
                messages = await self._compact(messages)
                request = Request(
                    messages=messages,
                    tools=self._tool_specs(),
                    tool_choice=self._execution_options.tool_choice,
                    response_format=self._execution_options.response_format,
                )
                model_call = ModelCall(run_id, session.id, request)
                await self._before_model(model_call)
                if model_call.skip:
                    if model_call.response is None:
                        raise ValueError(
                            "agent: model middleware skipped without a response"
                        )
                    response = model_call.response
                else:
                    response = await self._generate(model_call.request)
                await self._after_model(model_call, response)
                usage = Usage(
                    input_tokens=usage.input_tokens + response.usage.input_tokens,
                    output_tokens=usage.output_tokens
                    + response.usage.output_tokens,
                    cached_tokens=usage.cached_tokens
                    + response.usage.cached_tokens,
                    measured=usage.measured and response.usage.measured,
                )
                if self._execution_options.max_tokens > 0:
                    if not usage.measured:
                        raise MaxTokensError(
                            "agent: max tokens exceeded: usage unavailable"
                        )
                    if (
                        usage.input_tokens + usage.output_tokens
                        > self._execution_options.max_tokens
                    ):
                        raise MaxTokensError("agent: max tokens exceeded")
                if not response.message.tool_calls:
                    messages.append(response.message)
                    result = Result(
                        run_id=run_id,
                        output=response.message.content,
                        steps=step,
                        usage=usage,
                    )
                    after_run_invoked = True
                    cleanup_error = await self._after_run(entered, result, None)
                    if cleanup_error is not None:
                        raise cleanup_error
                    completion_started = True
                    await self._emit(
                        Event("run.completed", session.id, run_id)
                    )
                    return result
                tool_messages, effective_calls = await self._invoke_tools(
                    response.message.tool_calls, run_id, session.id
                )
                response.message.tool_calls = effective_calls
                messages.append(response.message)
                messages.extend(tool_messages)
            raise MaxStepsError("agent: max steps exceeded")
        except BaseException as exc:
            if not after_run_invoked:
                try:
                    await self._after_run(entered, None, exc)
                except BaseException:
                    pass
            if not completion_started:
                try:
                    await self._emit(
                        Event("run.failed", session.id, run_id, {"error": str(exc)})
                    )
                except BaseException:
                    pass
            raise

    async def _compact(self, messages: list[Message]) -> list[Message]:
        budget = self._execution_options.context
        if budget is None or budget.max_tokens <= 0:
            return messages
        if (
            self._execution_options.compactor is not None
            and estimate_tokens(messages) > budget.max_tokens
        ):
            messages = await self._execution_options.compactor.compact(messages, budget)
        out, ok = budget.compact(messages)
        if not ok:
            raise ContextBudgetError("agent: context budget exceeded")
        return out

    def _tool_specs(self) -> list[Any]:
        if self._execution_options.tools is None:
            return []
        specs = self._execution_options.tools.specs()
        if self.governed_tools is not None:
            return [spec for spec in specs if spec.name in self.governed_tools]
        if self._execution_options.allowed_tools:
            allowed = set(self._execution_options.allowed_tools)
            specs = [spec for spec in specs if spec.name in allowed]
        return specs

    def _tool_allowed(self, name: str) -> bool:
        if self.governed_tools is not None:
            return name in self.governed_tools
        return (
            not self._execution_options.allowed_tools
            or name in self._execution_options.allowed_tools
        )

    async def _generate(self, request: Request) -> Response:
        model = self._execution_options.model

        async def base(req: Request) -> Response:
            if self._execution_options.on_delta is not None and callable(
                getattr(model, "generate_stream", None)
            ):
                return await model.generate_stream(req, self._execution_options.on_delta)
            return await model.generate(req)

        handler = base
        for middleware in reversed(self.model_middleware):
            handler = middleware(handler)
        return await handler(request)

    async def _invoke_tools(
        self, calls: list[Any], run_id: str, session_id: str
    ) -> tuple[list[Message], list[Any]]:
        if self._execution_options.max_parallel_tools <= 1 or len(calls) <= 1:
            messages_out: list[Message] = []
            effective: list[Any] = []
            for call in calls:
                message, active = await self._invoke_tool(call, run_id, session_id)
                messages_out.append(message)
                effective.append(active)
            return messages_out, effective
        prepared = [
            await self._prepare_tool(call, run_id, session_id)
            for call in calls
        ]
        limit = min(self._execution_options.max_parallel_tools, len(prepared))
        semaphore = asyncio.Semaphore(limit)

        async def run(item: _PreparedTool) -> ToolResult:
            async with semaphore:
                return await self._execute_tool(item)

        results = await asyncio.gather(*(run(item) for item in prepared))
        messages_out: list[Message] = []
        first_error: BaseException | None = None
        for item, result in zip(prepared, results):
            try:
                messages_out.append(await self._finish_tool(item, result))
            except BaseException as exc:
                if first_error is None:
                    first_error = exc
        if first_error is not None:
            raise first_error
        return messages_out, [item.call for item in prepared]

    async def _invoke_tool(
        self, call: Any, run_id: str, session_id: str
    ) -> tuple[Message, Any]:
        prepared = await self._prepare_tool(call, run_id, session_id)
        result = await self._execute_tool(prepared)
        message = await self._finish_tool(prepared, result)
        return message, prepared.call

    async def _prepare_tool(
        self, call: Any, run_id: str, session_id: str
    ) -> _PreparedTool:
        original_name = call.name
        original_arguments = copy.deepcopy(call.arguments)
        if not self._tool_allowed(original_name):
            raise ValueError(f"agent: tool {original_name} is not allowed")
        await self._authorize(
            Action(
                kind="tool.invoke",
                session_id=session_id,
                tool_name=original_name,
                arguments=copy.deepcopy(original_arguments),
            )
        )
        if self._execution_options.tools is None:
            raise ToolNotFoundError(f"tool {original_name} is not registered")
        tool_call = MiddlewareToolCall(run_id, session_id, call)
        await self._before_tool(tool_call)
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
        skip, result = await self._apply_interrupt(
            active, run_id, session_id
        )
        if skip:
            return _PreparedTool(
                middleware_call=tool_call,
                call=active,
                execution=active,
                skip=True,
                result=result,
            )
        if not self._tool_allowed(active.name):
            raise ValueError(f"agent: tool {active.name} is not allowed")
        if (
            active.name != original_name
            or not _json_equal(active.arguments, original_arguments)
        ):
            await self._authorize(
                Action(
                    kind="tool.invoke",
                    session_id=session_id,
                    tool_name=active.name,
                    arguments=copy.deepcopy(active.arguments),
                )
            )
        execution = copy.deepcopy(active)
        tool = self._execution_options.tools.get(execution.name)
        await self._emit(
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

    async def _apply_interrupt(
        self, call: Any, run_id: str, session_id: str
    ) -> tuple[bool, Any]:
        if call.name not in self._execution_options.interrupt_on:
            return False, None
        if (
            self._execution_options.on_interrupt_decision is None
            and self._execution_options.on_interrupt is None
        ):
            raise InterruptUnhandledError(
                f"agent: approval handler not configured: {call.name}"
            )
        await self._emit(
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
        if self._execution_options.on_interrupt_decision is not None:
            decision = await maybe_await(
                self._execution_options.on_interrupt_decision(interrupt)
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
        approved = await maybe_await(self._execution_options.on_interrupt(interrupt))
        if not approved:
            raise ApprovalDeniedError(
                f"agent: tool call denied by approval: {call.name}"
            )
        return False, None

    async def _execute_tool(self, prepared: _PreparedTool) -> ToolResult:
        if prepared.skip:
            return ToolResult(value=prepared.result, error=prepared.error)
        try:
            value = await prepared.tool.invoke(
                copy.deepcopy(prepared.call.arguments)
            )
            return ToolResult(value=value)
        except Exception as exc:
            return ToolResult(value=None, error=exc)

    async def _finish_tool(
        self, prepared: _PreparedTool, result: ToolResult
    ) -> Message:
        observer_error: BaseException | None = None
        try:
            await self._after_tool(prepared.middleware_call, result)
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
            self._execution_options.offloader is not None
            and self._execution_options.offload_threshold_bytes > 0
            and len(raw) > self._execution_options.offload_threshold_bytes
        ):
            ref = await self._execution_options.offloader.offload(
                active.name, active.id, raw
            )
            if not ref:
                raise ValueError("agent: offloader returned an empty placeholder")
            content = ref
        return Message(role=ROLE_TOOL, content=content, tool_id=active.id)

    async def _before_run(
        self, state: RunState, entered: list[Middleware]
    ) -> None:
        for middleware in self.middleware:
            entered.append(middleware)
            if middleware.before_run is not None:
                await maybe_await(middleware.before_run(state))

    async def _before_model(self, call: ModelCall) -> None:
        for middleware in self.middleware:
            if middleware.before_model is not None:
                await maybe_await(middleware.before_model(call))
            if call.skip:
                break

    async def _after_model(
        self, call: ModelCall, response: Response
    ) -> None:
        for middleware in self.middleware:
            if middleware.after_model is not None:
                await maybe_await(middleware.after_model(call, response))

    async def _before_tool(self, call: MiddlewareToolCall) -> None:
        for middleware in self.middleware:
            if middleware.before_tool is not None:
                await maybe_await(middleware.before_tool(call))
            if call.skip:
                break

    async def _after_tool(
        self, call: MiddlewareToolCall, result: ToolResult
    ) -> None:
        for middleware in self.middleware:
            if middleware.after_tool is not None:
                await maybe_await(middleware.after_tool(call, result))

    async def _after_run(
        self,
        entered: list[Middleware],
        result: Result | None,
        error: BaseException | None,
    ) -> BaseException | None:
        first_error: BaseException | None = None
        for middleware in entered:
            if middleware.after_run is None:
                continue
            try:
                await maybe_await(middleware.after_run(result, error))
            except BaseException as exc:
                if first_error is None:
                    first_error = exc
                if error is None:
                    error = exc
        return first_error

    async def _authorize(self, action: Action) -> None:
        if self._execution_options.policy is None:
            return
        decision = await self._execution_options.policy.authorize(action)
        if not decision.allowed:
            raise PolicyDeniedError(
                f"agent: {action.kind} denied: {decision.reason}"
            )

    async def _emit(self, event: Event) -> None:
        if self._execution_options.events is None:
            return
        await self._execution_options.events.emit(event)
