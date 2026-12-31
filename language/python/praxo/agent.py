from __future__ import annotations

import asyncio
from dataclasses import dataclass, field
from enum import IntEnum
from typing import Any, Callable

from . import _agent_tools
from ._agent_options import _copy_options
from ._policy_decision import authorize as _authorize_action
from .classify import classify_error
from .correlation import (
    _correlation_scope,
    _new_run_id,
    _run_correlation,
)
from .context import (
    ContextBudget,
    ContextCompactor,
    ModelSummarizer,
    Offloader,
    estimate_tokens,
    load_agents_md,
)
from .errors import (
    ContextBudgetError,
    DeadlineExceededError,
    MaxStepsError,
    MaxTokensError,
    PolicyDeniedError,
    StreamDeliveryError,
    attach_secondary,
)
from .execution import (
    EFFECT_UNKNOWN,
    OutcomeLedger,
    OutcomeRecord,
    deadline_expired,
    deadline_scope,
)
from .event import Event, Sink
from .lifecycle import (
    LIFECYCLE_END,
    LIFECYCLE_MODEL_ACTION,
    LIFECYCLE_MODEL_ATTEMPT,
    LIFECYCLE_POLICY,
    LIFECYCLE_RUN,
    LIFECYCLE_START,
    LifecycleObserver,
    _lifecycle_action,
    _lifecycle_action_ids,
    _lifecycle_attempt,
    _lifecycle_scope,
    _make_lifecycle_scope,
    _observe_lifecycle,
)
from .hitl import (
    INTERRUPT_APPROVE,
    INTERRUPT_EDIT,
    INTERRUPT_REJECT,
    INTERRUPT_RESPOND,
    InterruptApproval,
    InterruptHandler,
)
from .middleware import (
    Middleware,
    ModelCall,
    ModelMiddleware,
    RunState,
    PIIRedactor,
    StructuredOutput,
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
from .stream import (
    STREAM_CHECKPOINT,
    STREAM_MESSAGES,
    STREAM_VALUES,
    StreamPart,
)
from .tool import Registry, Tool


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
    on_stream: Callable[[StreamPart], Any] | None = None
    interrupt_on: set[str] = field(default_factory=set)
    on_interrupt_decision: InterruptHandler | None = None
    on_interrupt: InterruptApproval | None = None
    require_policy: bool = False
    require_tool_scope: bool = False
    scope: ToolScope | None = None
    allow_no_policy: bool = False
    governed: bool = True
    legacy: bool = False
    deadline: float | None = None
    outcome_ledger: OutcomeLedger | None = None
    lifecycle: LifecycleObserver | None = None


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


def _bind_governed_tools(
    tools: Registry | None, names: set[str]
) -> dict[str, Tool]:
    if tools is None:
        return {}
    return {name: tools.get(name) for name in sorted(names)}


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
            self._governed_tool_bindings: dict[str, Tool] | None = (
                _bind_governed_tools(options.tools, self.governed_tools)
            )
        else:
            if options.require_policy and options.policy is None:
                raise ValueError("agent: require policy: policy is required")
            if options.require_tool_scope and not options.allowed_tools:
                raise ValueError(
                    "agent: require tool scope: allowed_tools must not be empty"
                )
            self.governed_tools = None
            self._governed_tool_bindings = None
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
        run_id = _new_run_id()
        correlation = _run_correlation(run_id, session.id)
        lifecycle_scope = _make_lifecycle_scope(
            run_id,
            correlation.root_run_id,
            correlation.parent_run_id,
            session.id,
        )
        with _correlation_scope(correlation), _lifecycle_scope(lifecycle_scope):
            timeout = self._execution_options.deadline
            if timeout is None:
                return await self._run_impl(session, prompt, run_id)
            if timeout <= 0:
                raise DeadlineExceededError("agent: execution deadline exceeded")
            with deadline_scope(timeout):
                async with asyncio.timeout(timeout):
                    return await self._run_impl(session, prompt, run_id)

    async def _run_impl(self, session: Session, prompt: str, run_id: str) -> Result:
        model = self._execution_options.model
        if model is None:
            raise ValueError("agent: model is required")
        max_steps = (
            self._execution_options.max_steps
            if self._execution_options.max_steps > 0 else 8
        )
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
        outcome_recorded = False
        lifecycle_error: BaseException | None = None
        await _observe_lifecycle(
            self._execution_options.lifecycle, LIFECYCLE_RUN, LIFECYCLE_START
        )
        try:
            await self._emit_stream(
                StreamPart(
                    run_id=run_id,
                    session_id=session.id,
                    kind=STREAM_VALUES,
                    data={"prompt": prompt, "messages": len(messages)},
                )
            )
            await self._emit(Event("run.started", session.id, run_id))
            for step in range(1, max_steps + 1):
                async with _lifecycle_action(
                    self._execution_options.lifecycle,
                    LIFECYCLE_MODEL_ACTION,
                    f"{run_id}:model:{step}",
                ):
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
                        async with _lifecycle_attempt(
                            self._execution_options.lifecycle,
                            LIFECYCLE_MODEL_ATTEMPT,
                            "model",
                        ):
                            response = await self._generate(model_call.request)
                    await self._after_model(model_call, response)
                await self._emit_stream(
                    StreamPart(
                        run_id=run_id,
                        session_id=session.id,
                        kind=STREAM_MESSAGES,
                        step=step,
                        data=response.message,
                    )
                )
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
                    await self._emit_stream(
                        StreamPart(
                            run_id=run_id,
                            session_id=session.id,
                            kind=STREAM_CHECKPOINT,
                            step=result.steps,
                            data=result,
                        )
                    )
                    completion_started = True
                    await self._emit(
                        Event("run.completed", session.id, run_id)
                    )
                    outcome_recorded = True
                    await self._record_outcome(
                        run_id, session.id, "succeeded", "OK"
                    )
                    return result
                tool_messages, effective_calls = await self._invoke_tools(
                    response.message.tool_calls,
                    run_id,
                    session.id,
                    step,
                    len(messages) + 1,
                )
                response.message.tool_calls = effective_calls
                messages.append(response.message)
                messages.extend(tool_messages)
            raise MaxStepsError("agent: max steps exceeded")
        except BaseException as exc:
            final_exc = exc
            if isinstance(exc, asyncio.CancelledError) and deadline_expired():
                final_exc = DeadlineExceededError(
                    "agent: execution deadline exceeded"
                )
                final_exc.__cause__ = exc
            lifecycle_error = final_exc
            cleanup_error = None
            if not after_run_invoked:
                cleanup_error = await self._after_run(
                    entered, None, final_exc
                )
            if cleanup_error is not None:
                attach_secondary(final_exc, cleanup_error)
            if not completion_started:
                if isinstance(final_exc, asyncio.CancelledError):
                    try:
                        await self._emit_stream(
                            StreamPart(
                                run_id=run_id,
                                session_id=session.id,
                                kind=STREAM_VALUES,
                                data={
                                    "status": "cancelled",
                                    "reason": "AGENT_CANCELLED",
                                },
                            )
                        )
                    except BaseException:
                        pass
                try:
                    await self._emit(
                        Event(
                            "run.failed",
                            session.id,
                            run_id,
                            {"error": str(final_exc)},
                        )
                    )
                except BaseException:
                    pass
            if not outcome_recorded:
                outcome_recorded = True
                try:
                    if isinstance(final_exc, asyncio.CancelledError):
                        state = "cancelled"
                        reason = "AGENT_CANCELLED"
                    else:
                        state = "failed"
                        reason = classify_error(
                            final_exc, "run.execute"
                        ).code
                    await self._record_outcome(
                        run_id, session.id, state, reason
                    )
                except BaseException as ledger_error:
                    attach_secondary(final_exc, ledger_error)
            if final_exc is exc:
                raise
            raise final_exc from exc
        finally:
            await _observe_lifecycle(
                self._execution_options.lifecycle,
                LIFECYCLE_RUN,
                LIFECYCLE_END,
                lifecycle_error,
            )

    async def _record_outcome(
        self,
        run_id: str,
        session_id: str,
        state: str,
        reason: str,
    ) -> None:
        ledger = self._execution_options.outcome_ledger
        if ledger is None:
            return
        record = OutcomeRecord(
            run_id=run_id,
            session_id=session_id,
            state=state,
            reason=reason,
            effect_certainty=EFFECT_UNKNOWN,
            retry_authorized=False,
        )
        await maybe_await(ledger.record_outcome(record))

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
        return _agent_tools.tool_specs(self)

    async def _invoke_tools(
        self,
        calls: list[Any],
        run_id: str,
        session_id: str,
        step: int,
        base_messages: int,
    ) -> tuple[list[Message], list[Any]]:
        return await _agent_tools.invoke_tools(
            self, calls, run_id, session_id, step, base_messages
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
                else:
                    attach_secondary(first_error, exc)
                if error is None:
                    error = exc
        return first_error

    async def _authorize(
        self, action: Action, action_id: str | None = None
    ) -> None:
        if self._execution_options.policy is None:
            return
        if action_id is None:
            async with _lifecycle_attempt(
                self._execution_options.lifecycle, LIFECYCLE_POLICY, "policy"
            ):
                await _authorize_action(self._execution_options.policy, action)
            return
        with _lifecycle_action_ids(action_id):
            async with _lifecycle_attempt(
                self._execution_options.lifecycle, LIFECYCLE_POLICY, "policy"
            ):
                await _authorize_action(self._execution_options.policy, action)

    async def _emit(self, event: Event) -> None:
        if self._execution_options.events is None:
            return
        await self._execution_options.events.emit(event)

    async def _emit_stream(self, part: StreamPart) -> None:
        callback = self._execution_options.on_stream
        if callback is None:
            return
        try:
            await maybe_await(callback(part))
        except BaseException as exc:
            if self.governed_tools is None:
                raise
            wrapped = StreamDeliveryError(str(exc) or "stream delivery failed")
            wrapped.cause = exc
            raise wrapped from exc
