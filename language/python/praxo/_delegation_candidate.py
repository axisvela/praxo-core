"""Development-only 0.4.0 delegation candidate; not part of public API or active wire."""

from __future__ import annotations

import asyncio
import copy
import json
from dataclasses import dataclass, field, replace
from datetime import datetime, timezone
from typing import Any, Callable

from .agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from .delegation import SubagentMode, SubagentRequest, SubagentResult, SubagentStatus, SubagentTask
from .policy import Action, Decision, Hook
from ._policy_decision import validate_decision
from ._delegation_lifecycle import _TaskLifecycle, _TaskQueue
from .tool import Registry, Tool
from ._delegation_candidate_input import (
    CandidateLimits, DelegationBudgetError, DelegationCancelledError,
    DelegationCandidateError, DelegationDepthError, DelegationInputError,
    DelegationParentError, DelegationPolicyDeniedError, DelegationQueueFullError,
    DelegationReservationError, DelegationResetError, DelegationScopeError,
    parse_launch, parse_limits,
)


class _Reservation:
    def __init__(self, ledger, owner, unit):
        self.ledger = ledger
        self.owner = owner
        self.unit = unit
        self.state = 0

    def _dispatch_now(self):
        if self.state != 0:
            raise DelegationReservationError("reservation is no longer pending")
        if self.owner.is_canceled():
            self.ledger._release_locked(self)
            raise DelegationCancelledError("owner is canceled")
        self.ledger.reserved[self.unit] -= 1
        self.ledger.used[self.unit] += 1
        self.ledger.pending.pop(self, None)
        self.state = 1

    async def dispatch(self):
        self._dispatch_now()

    def release(self):
        if self.state != 0:
            raise DelegationReservationError("reservation cannot be released")
        self.ledger._release_locked(self)


class _Ledger:
    def __init__(self, limits: CandidateLimits):
        self.limits = limits
        self.used = [0, 0, 0]
        self.reserved = [0, 0, 0]
        self.pending: dict[_Reservation, None] = {}

    def _release_locked(self, reservation):
        self.reserved[reservation.unit] -= 1
        self.pending.pop(reservation, None)
        reservation.state = 2

    def reserve(self, owner, unit) -> _Reservation:
        if owner.is_canceled():
            raise DelegationCancelledError("owner is canceled")
        limit = (self.limits.child_runs, self.limits.model_calls, self.limits.tool_calls)[unit]
        if self.used[unit] + self.reserved[unit] >= limit:
            raise DelegationBudgetError("shared delegation budget exhausted")
        reservation = _Reservation(self, owner, unit)
        self.reserved[unit] += 1
        self.pending[reservation] = None
        return reservation

    def release_canceled(self):
        for reservation in list(self.pending):
            if reservation.owner.is_canceled():
                self._release_locked(reservation)


class _PreparedCall:
    def __init__(self, reservation, authorize, invoke):
        self.reservation = reservation
        self.authorize = authorize
        self.invoke = invoke

    async def dispatch(self):
        if self.reservation.state != 0:
            raise DelegationReservationError("reservation is no longer pending")
        if self.authorize is not None:
            try:
                await self.authorize()
            except BaseException:
                if self.reservation.state == 0:
                    self.reservation.release()
                raise
        await self.reservation.dispatch()
        return await self.invoke()


class _CandidateNode:
    def __init__(self, model, scope, delegable, ceiling, policies, limits, parent=None, depth=0, ledger=None):
        self.model = model
        self.scope = dict(scope)
        self.delegable = frozenset(delegable)
        self.ceiling = frozenset(ceiling)
        self.policies = list(policies)
        self.parent = parent
        self.depth = depth
        self.ledger = ledger if ledger is not None else _Ledger(limits)
        self._canceled = False
        for name in self.delegable:
            if name not in self.scope:
                raise DelegationScopeError("delegable tool missing from frozen scope")

    def is_canceled(self):
        node = self
        while node is not None:
            if node._canceled:
                return True
            node = node.parent
        return False

    def cancel(self):
        self._canceled = True
        self.ledger.release_canceled()

    def usage(self):
        return tuple(self.ledger.used)

    def _check_limits_sync(self):
        if self.is_canceled():
            raise DelegationCancelledError("delegation node is canceled")

    def child(self, scope: list[str], additional_policy: Hook | None = None):
        if additional_policy is not None and not callable(getattr(additional_policy, "authorize", None)):
            raise DelegationInputError("child policy must provide authorize")
        if self.depth >= self.ledger.limits.max_depth:
            raise DelegationDepthError("delegation depth limit reached")
        for name in scope:
            if name not in self.delegable or name not in self.ceiling or name not in self.scope:
                raise DelegationScopeError("child tool exceeds delegable scope")
        reservation = self.ledger.reserve(self, 0)
        reservation._dispatch_now()
        policies = list(self.policies) + ([additional_policy] if additional_policy is not None else [])
        child_scope = {name: self.scope[name] for name in scope}
        return _CandidateNode(
            self.model, child_scope, list(scope), self.ceiling, policies, self.ledger.limits,
            parent=self, depth=self.depth + 1, ledger=self.ledger,
        )

    async def authorize(self, action: Action) -> None:
        if action.kind == "tool.invoke" and action.tool_name not in self.scope:
            raise DelegationScopeError("tool is outside frozen delegation scope")
        for hook in self.policies:
            owned = replace(action, arguments=copy.deepcopy(action.arguments))
            decision = validate_decision(await hook.authorize(owned))
            if not decision.allowed:
                raise DelegationPolicyDeniedError("policy denied delegation operation")

    def prepare_model(self, request) -> _PreparedCall:
        return self._prepare_model(request, "")

    def _prepare_model(self, request, session_id) -> _PreparedCall:
        self._check_limits_sync()
        reservation = self.ledger.reserve(self, 1)

        async def authorize():
            self._check_limits_sync()
            await self.authorize(Action(kind="model.generate", session_id=session_id))

        return _PreparedCall(reservation, authorize, lambda: self.model.generate(request))

    async def prepare_tool(self, name: str, arguments: dict[str, Any] | None, session_id: str = "") -> _PreparedCall:
        self._check_limits_sync()
        if arguments is not None and not isinstance(arguments, dict):
            raise DelegationInputError("tool arguments must be an object")
        owned = copy.deepcopy(arguments) if arguments is not None else {}
        tool = self.scope.get(name)

        async def authorize():
            if self.is_canceled():
                raise DelegationCancelledError("delegation node is canceled")
            await self.authorize(Action(kind="tool.invoke", session_id=session_id, tool_name=name, arguments=owned))

        await authorize()
        reservation = self.ledger.reserve(self, 2)

        async def invoke():
            import inspect
            result = tool.invoke(owned)
            return await result if inspect.isawaitable(result) else result

        return _PreparedCall(reservation, authorize, invoke)

    async def run(self, session: Session, prompt: str, session_id=None) -> Any:
        self._check_limits_sync()
        node = self
        sid = session_id if session_id is not None else session.id

        class BudgetModel:
            async def generate(self, request):
                call = node._prepare_model(request, sid)
                response = await call.dispatch()
                return response

        class BudgetTool:
            def __init__(self, inner):
                self.inner = inner
                self.name = inner.name
                self.description = getattr(inner, "description", inner.name)

            async def invoke(self, args):
                call = await node.prepare_tool(self.name, args, session_id=sid)
                return await call.dispatch()

        registry = Registry()
        for name in sorted(self.scope):
            registry.register(BudgetTool(self.scope[name]))
        scope = ToolScope(ToolScopeMode.NAMED, sorted(self.scope)) if self.scope else ToolScope(ToolScopeMode.NONE)

        class PolicyAdapter:
            async def authorize(self, action):
                try:
                    await node.authorize(action)
                    return Decision(True)
                except DelegationPolicyDeniedError:
                    return Decision(False, "delegation policy denied")

        agent = Agent(AgentOptions(
            model=BudgetModel(), tools=registry, policy=PolicyAdapter(),
            scope=scope, governed=True, allow_no_policy=False, max_steps=8,
        ))
        return await agent.run(session, prompt)


class _Handle:
    __slots__ = ("_manager", "_node", "id", "_token")

    def __init__(self, manager, node, handle_id):
        self._manager = manager
        self._node = node
        self.id = handle_id
        self._token = object()


class _Queued:
    def __init__(self, handle, prompt, task):
        self.handle = handle
        self.prompt = prompt
        self.task = task

        def transition(status, output, error):
            task.status = SubagentStatus(status)
            task.output = output
            task.error = error
            task.updated_at = _now()

        self.lifecycle = _TaskLifecycle(transition)
        self.done = self.lifecycle.done
        self.run_task: asyncio.Task | None = None
        self.runner_entered = False


def _now():
    return datetime.now(timezone.utc)


class CandidateDelegationManager:
    def __init__(self, root: _CandidateNode, *, workers=4, capacity=64, runner=None, before_claim=None):
        if root is None or root.depth != 0 or root.parent is not None:
            raise DelegationInputError("manager root must be a root node")
        if type(workers) is not int or not 1 <= workers <= 1024 or type(capacity) is not int or not 1 <= capacity <= 65536:
            raise DelegationInputError("invalid worker or queue capacity")
        if runner is not None and not callable(getattr(runner, "run", None)):
            raise DelegationInputError("runner must provide run")
        self.root = _Handle(self, root, "root")
        self._workers_count = workers
        self._queue = _TaskQueue(capacity)
        self._runner = runner
        self._before_claim = before_claim
        self._handles: dict[str, _Handle] = {}
        self._tasks: dict[str, _Queued] = {}
        self._workers: list[asyncio.Task] = []
        self._busy: set[asyncio.Task] = set()
        self._sequence = 0
        self._closed = False

    def _ensure_started(self):
        if not self._workers:
            self._workers = [asyncio.create_task(self._work(), name=f"candidate-delegation-{i}") for i in range(self._workers_count)]

    def _owns(self, handle):
        if not isinstance(handle, _Handle) or handle._manager is not self or handle._token is None:
            return False
        if handle is self.root:
            return True
        known = self._handles.get(handle.id)
        return known is handle and handle._node is known._node

    def launch_json(self, parent, data: str | bytes):
        prompt, scope = parse_launch(data)
        return self.launch(parent, prompt, scope)

    def launch(self, parent, prompt: str, scope: list[str], additional_policy: Hook | None = None):
        if not self._owns(parent):
            raise DelegationParentError("unknown or foreign parent handle")
        if self._closed:
            raise DelegationCancelledError("manager is closed")
        if self._queue.full():
            raise DelegationQueueFullError("delegation queue capacity reached")
        node = parent._node.child(scope, additional_policy)
        self._sequence += 1
        handle = _Handle(self, node, f"child-{self._sequence}")
        now = _now()
        task = SubagentTask(handle.id, parent.id, "candidate", SubagentMode.ISOLATED, SubagentStatus.QUEUED, created_at=now, updated_at=now)
        queued = _Queued(handle, prompt, task)
        self._handles[handle.id] = handle
        self._tasks[handle.id] = queued
        self._ensure_started()
        self._queue.put_nowait(queued)
        return handle

    def _finish(self, queued, status, output="", error=""):
        if status is SubagentStatus.CANCELED:
            queued.lifecycle.request_cancel()
            queued.lifecycle.fail("")
        elif status is SubagentStatus.COMPLETED:
            queued.lifecycle.complete(output)
        else:
            queued.lifecycle.fail(error)

    async def _default_runner(self, node, queued):
        result = await node.run(Session(queued.handle.id), queued.prompt)
        return SubagentResult(queued.handle.id, "candidate", result.output, result.usage)

    async def _work(self):
        while not self._closed:
            queued = await self._queue.get()
            if self._before_claim is not None:
                outcome = self._before_claim(queued)
                if hasattr(outcome, "__await__"):
                    await outcome
            if self._closed or queued.task.status != SubagentStatus.QUEUED or queued.handle._node.is_canceled():
                self._finish(queued, SubagentStatus.CANCELED)
                continue
            if not queued.lifecycle.start():
                continue
            queued.runner_entered = True
            node = queued.handle._node
            worker = asyncio.current_task()
            self._busy.add(worker)

            async def invoke():
                if self._runner is None:
                    return await self._default_runner(node, queued)
                return await self._runner.run(queued_prompt_request(queued))

            run_task = asyncio.create_task(invoke())
            queued.run_task = run_task
            try:
                result = await run_task
                output = result.output
            except asyncio.CancelledError:
                if not run_task.done():
                    run_task.cancel()
                    try:
                        result = await run_task
                    except (Exception, asyncio.CancelledError):
                        result = None
                if node.is_canceled() or self._closed or queued.task.status == SubagentStatus.CANCELED:
                    self._finish(queued, SubagentStatus.CANCELED)
                    continue
                self._finish(queued, SubagentStatus.FAILED, error="cancelled")
                raise
            except Exception as error:
                if node.is_canceled() or self._closed:
                    self._finish(queued, SubagentStatus.CANCELED)
                else:
                    self._finish(queued, SubagentStatus.FAILED, error=str(error))
            else:
                if node.is_canceled() or self._closed:
                    self._finish(queued, SubagentStatus.CANCELED)
                else:
                    self._finish(queued, SubagentStatus.COMPLETED, output=output)
            finally:
                self._busy.discard(worker)
            if self._closed:
                return

    def cancel(self, handle):
        if not self._owns(handle):
            raise DelegationParentError("unknown parent handle")
        handle._node.cancel()
        for queued in self._tasks.values():
            node = queued.handle._node
            if not node.is_canceled():
                continue
            if not queued.lifecycle.request_cancel():
                continue
            if queued.run_task is not None and not queued.run_task.done():
                queued.run_task.cancel()
        self._queue.discard(lambda queued: queued.lifecycle.terminal)

    async def wait(self, handle, timeout: float | None = None) -> SubagentTask:
        if not self._owns(handle) or handle is self.root:
            raise DelegationParentError("unknown or non-task handle")
        queued = self._tasks[handle.id]
        if not queued.done.is_set():
            await asyncio.wait_for(queued.done.wait(), timeout=timeout)
        task = queued.task
        return replace(task)

    async def close(self, timeout: float | None = None) -> bool:
        self._closed = True
        self.cancel(self.root)
        for worker in self._workers:
            if worker not in self._busy:
                worker.cancel()
        tasks = list(self._workers)
        if not tasks:
            return True
        try:
            done, _ = await asyncio.wait(tasks, timeout=timeout)
        except asyncio.CancelledError:
            return False
        return len(done) == len(tasks)


def new_root(model, tools: list[Tool], delegable: list[str], ceiling: list[str], policy: Hook, limits: CandidateLimits) -> _CandidateNode:
    if not isinstance(limits, CandidateLimits):
        raise DelegationInputError("limits must be CandidateLimits")
    if not callable(getattr(model, "generate", None)) or not callable(getattr(policy, "authorize", None)):
        raise DelegationInputError("root requires model.generate and policy.authorize")
    scope = {}
    for item in tools:
        name = getattr(item, "name", None)
        if not isinstance(name, str) or not name or name in scope or not callable(getattr(item, "invoke", None)):
            raise DelegationScopeError("invalid or duplicate tool")
        scope[name] = item
    return _CandidateNode(model, scope, delegable, ceiling, [policy], limits)


def queued_prompt_request(queued):
    return SubagentRequest(queued.handle.id, "candidate", queued.prompt, mode=SubagentMode.ISOLATED)
