from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from typing import Any, Protocol, runtime_checkable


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
