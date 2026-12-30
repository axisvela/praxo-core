from __future__ import annotations

import asyncio
import itertools
from dataclasses import dataclass, field, replace
from datetime import datetime, timezone
from enum import Enum
from typing import Any, Protocol, runtime_checkable
from ._delegation_lifecycle import _TaskLifecycle


class SubagentMode(str, Enum):
    ISOLATED = "isolated"
    FORK = "fork"


class SubagentStatus(str, Enum):
    QUEUED = "queued"
    RUNNING = "running"
    COMPLETED = "completed"
    FAILED = "failed"
    CANCELED = "canceled"


@dataclass
class SubagentRequest:
    parent_session_id: str
    agent_id: str
    prompt: str
    context: dict[str, Any] = field(default_factory=dict)
    mode: SubagentMode = SubagentMode.ISOLATED
    history: list[Any] = field(default_factory=list)


@dataclass
class SubagentResult:
    task_id: str = ""
    agent_id: str = ""
    output: str = ""
    usage: Any = None


@dataclass
class SubagentTask:
    id: str
    parent_session_id: str
    agent_id: str
    mode: SubagentMode
    status: SubagentStatus
    output: str = ""
    error: str = ""
    created_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    updated_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))


@runtime_checkable
class SubagentRunner(Protocol):
    async def run(self, request: SubagentRequest) -> SubagentResult: ...


@runtime_checkable
class ControllableRunner(SubagentRunner, Protocol):
    async def update(self, task_id: str, prompt: str) -> None: ...


class SubagentUpdateUnsupported(RuntimeError):
    pass


class SubagentManager:
    def __init__(self, runner: SubagentRunner) -> None:
        self.runner = runner
        self._tasks: dict[str, SubagentTask] = {}
        self._jobs: dict[str, asyncio.Task[None]] = {}
        self._lifecycles: dict[str, _TaskLifecycle] = {}
        self._sequence = itertools.count(1)

    async def launch(self, request: SubagentRequest) -> SubagentTask:
        if self.runner is None:
            raise ValueError("agent: subagent runner is required")
        if not request.parent_session_id or not request.agent_id:
            raise ValueError(
                "agent: subagent parent session and agent id are required"
            )
        task_id = f"subagent-{next(self._sequence)}"
        now = datetime.now(timezone.utc)
        task = SubagentTask(
            id=task_id,
            parent_session_id=request.parent_session_id,
            agent_id=request.agent_id,
            mode=request.mode or SubagentMode.ISOLATED,
            status=SubagentStatus.QUEUED,
            created_at=now,
            updated_at=now,
        )
        self._tasks[task_id] = task

        def transition(status, output, error):
            task.status = SubagentStatus(status)
            task.output = output
            task.error = error
            task.updated_at = datetime.now(timezone.utc)

        self._lifecycles[task_id] = _TaskLifecycle(transition)
        self._jobs[task_id] = asyncio.create_task(self._run(task_id, request))
        return self._copy(task)

    def check(self, task_id: str) -> SubagentTask | None:
        task = self._tasks.get(task_id)
        return self._copy(task) if task is not None else None

    async def wait(
        self, task_id: str, timeout: float | None = None
    ) -> SubagentTask:
        task = self._tasks.get(task_id)
        if task is None:
            raise ValueError(f'agent: unknown subagent task "{task_id}"')
        lifecycle = self._lifecycles[task_id]
        if not lifecycle.terminal:
            event = lifecycle.done
            if timeout is None:
                await event.wait()
            else:
                await asyncio.wait_for(event.wait(), timeout=timeout)
        return self._copy(self._tasks[task_id])

    async def update(self, task_id: str, prompt: str) -> None:
        if not isinstance(self.runner, ControllableRunner):
            raise SubagentUpdateUnsupported(
                "agent: subagent update unsupported"
            )
        task = self._tasks.get(task_id)
        if task is None:
            raise ValueError(f'agent: unknown subagent task "{task_id}"')
        if task.status is not SubagentStatus.RUNNING or self._lifecycles[task_id].cancel_requested:
            raise ValueError(
                f'agent: subagent task "{task_id}" is not running'
            )
        await self.runner.update(task_id, prompt)

    async def cancel(self, task_id: str) -> None:
        task = self._tasks.get(task_id)
        if task is None:
            raise ValueError(f'agent: unknown subagent task "{task_id}"')
        lifecycle = self._lifecycles[task_id]
        if not lifecycle.request_cancel():
            return
        job = self._jobs.get(task_id)
        if job is not None and not job.done():
            job.cancel()

    async def _run(self, task_id: str, request: SubagentRequest) -> None:
        lifecycle = self._lifecycles[task_id]
        if not lifecycle.start():
            return
        try:
            result = await self.runner.run(request)
            lifecycle.complete(result.output)
        except asyncio.CancelledError:
            lifecycle.request_cancel()
            lifecycle.fail("")
        except Exception as error:  # noqa: BLE001 - status carries the failure
            lifecycle.fail(str(error))

    def _copy(self, task: SubagentTask) -> SubagentTask:
        return replace(task)
