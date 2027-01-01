from __future__ import annotations

import asyncio
import itertools
from contextlib import asynccontextmanager, contextmanager
from contextvars import ContextVar
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, AsyncIterator, Iterator, Protocol, runtime_checkable

from .classify import classify_error
from .errors import ApprovalDeniedError, DeadlineExceededError, PolicyDeniedError

LIFECYCLE_RUN = "run"
LIFECYCLE_POLICY = "policy"
LIFECYCLE_MODEL_ACTION = "modelAction"
LIFECYCLE_MODEL_ATTEMPT = "modelAttempt"
LIFECYCLE_TOOL_ACTION = "toolAction"
LIFECYCLE_TOOL_ATTEMPT = "toolAttempt"
LIFECYCLE_KINDS = (
    LIFECYCLE_RUN,
    LIFECYCLE_POLICY,
    LIFECYCLE_MODEL_ACTION,
    LIFECYCLE_MODEL_ATTEMPT,
    LIFECYCLE_TOOL_ACTION,
    LIFECYCLE_TOOL_ATTEMPT,
)

LIFECYCLE_START = "start"
LIFECYCLE_END = "end"
LIFECYCLE_PHASES = (LIFECYCLE_START, LIFECYCLE_END)

LIFECYCLE_OUTCOME_COMPLETED = "completed"
LIFECYCLE_OUTCOME_POLICY_DENIED = "policy-denied"
LIFECYCLE_OUTCOME_FAILED = "failed"
LIFECYCLE_OUTCOME_CANCELLED = "cancelled"
LIFECYCLE_OUTCOME_TIMEOUT = "timeout"
LIFECYCLE_OUTCOME_UNKNOWN = "unknown"
LIFECYCLE_OUTCOMES = (
    LIFECYCLE_OUTCOME_COMPLETED,
    LIFECYCLE_OUTCOME_POLICY_DENIED,
    LIFECYCLE_OUTCOME_FAILED,
    LIFECYCLE_OUTCOME_CANCELLED,
    LIFECYCLE_OUTCOME_TIMEOUT,
    LIFECYCLE_OUTCOME_UNKNOWN,
)

LIFECYCLE_OBSERVATION_MODES = ("legacy-event-projection", "lifecycle-v1")
LIFECYCLE_V1 = "lifecycle-v1"
LIFECYCLE_OBSERVATION_SPAN_NAMES = {
    LIFECYCLE_RUN: "agent.run",
    LIFECYCLE_POLICY: "policy.evaluate",
    LIFECYCLE_MODEL_ACTION: "model.generate",
    LIFECYCLE_MODEL_ATTEMPT: "model.attempt",
    LIFECYCLE_TOOL_ACTION: "tool.invoke",
    LIFECYCLE_TOOL_ATTEMPT: "tool.attempt",
}
LIFECYCLE_OBSERVATION_METRICS = (
    "praxo.execution.runs",
    "praxo.execution.run.duration",
    "praxo.execution.attempts",
)
LIFECYCLE_PRIVACY_EXCLUDED = (
    "scopeRef",
    "tenantId",
    "grant",
    "approvalToken",
    "prompt",
    "arguments",
    "output",
    "result",
    "credentials",
    "providerBody",
    "errorMessage",
)


class LifecycleKind:
    RUN = LIFECYCLE_RUN
    POLICY = LIFECYCLE_POLICY
    MODEL_ACTION = LIFECYCLE_MODEL_ACTION
    MODEL_ATTEMPT = LIFECYCLE_MODEL_ATTEMPT
    TOOL_ACTION = LIFECYCLE_TOOL_ACTION
    TOOL_ATTEMPT = LIFECYCLE_TOOL_ATTEMPT


class LifecyclePhase:
    START = LIFECYCLE_START
    END = LIFECYCLE_END


class LifecycleOutcome:
    COMPLETED = LIFECYCLE_OUTCOME_COMPLETED
    POLICY_DENIED = LIFECYCLE_OUTCOME_POLICY_DENIED
    FAILED = LIFECYCLE_OUTCOME_FAILED
    CANCELLED = LIFECYCLE_OUTCOME_CANCELLED
    TIMEOUT = LIFECYCLE_OUTCOME_TIMEOUT
    UNKNOWN = LIFECYCLE_OUTCOME_UNKNOWN


@dataclass(frozen=True)
class LifecycleError:
    code: str
    category: str
    operation: str


@dataclass(frozen=True)
class LifecycleEvent:
    kind: str
    phase: str
    run_id: str = ""
    root_run_id: str = ""
    parent_run_id: str = ""
    action_id: str = ""
    attempt_id: str = ""
    session_id: str = ""
    at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    outcome: str = ""
    error: LifecycleError | None = None


@runtime_checkable
class LifecycleObserver(Protocol):
    def observe_lifecycle(self, event: LifecycleEvent) -> Any: ...


class LifecycleObserverFunc:
    def __init__(self, fn: Any) -> None:
        self.fn = fn

    def observe_lifecycle(self, event: LifecycleEvent) -> Any:
        return self.fn(event)


@dataclass(frozen=True)
class TraceContext:
    trace_id: str
    span_id: str
    flags: str = "01"
    tracestate: str = ""

    @property
    def sampled(self) -> bool:
        return bool(int(self.flags, 16) & 1)


_TRACE_CONTEXT: ContextVar[TraceContext | None] = ContextVar(
    "praxo_trace_context", default=None
)


def current_trace_context() -> TraceContext | None:
    return _TRACE_CONTEXT.get()


@contextmanager
def use_trace_context(
    context: TraceContext | None,
) -> Iterator[TraceContext | None]:
    token = _TRACE_CONTEXT.set(context)
    try:
        yield context
    finally:
        _TRACE_CONTEXT.reset(token)


@dataclass
class _LifecycleScope:
    run_id: str
    root_run_id: str
    parent_run_id: str
    session_id: str
    action_sequence: Iterator[int] = field(default_factory=lambda: itertools.count(1))
    attempt_sequence: Iterator[int] = field(
        default_factory=lambda: itertools.count(1)
    )


@dataclass(frozen=True)
class _LifecycleIDs:
    action_id: str = ""
    attempt_id: str = ""


_LIFECYCLE_SCOPE: ContextVar[_LifecycleScope | None] = ContextVar(
    "praxo_lifecycle_scope", default=None
)
_LIFECYCLE_IDS: ContextVar[_LifecycleIDs] = ContextVar(
    "praxo_lifecycle_ids", default=_LifecycleIDs()
)


def _make_lifecycle_scope(
    run_id: str, root_run_id: str, parent_run_id: str, session_id: str
) -> _LifecycleScope:
    return _LifecycleScope(
        run_id=run_id,
        root_run_id=root_run_id,
        parent_run_id=parent_run_id,
        session_id=session_id,
    )


@contextmanager
def _lifecycle_scope(scope: _LifecycleScope) -> Iterator[None]:
    token = _LIFECYCLE_SCOPE.set(scope)
    try:
        yield
    finally:
        _LIFECYCLE_SCOPE.reset(token)


@contextmanager
def _lifecycle_action_ids(action_id: str) -> Iterator[None]:
    token = _LIFECYCLE_IDS.set(_LifecycleIDs(action_id=action_id))
    try:
        yield
    finally:
        _LIFECYCLE_IDS.reset(token)


def _lifecycle_operation(kind: str) -> str:
    if kind == LIFECYCLE_POLICY:
        return "policy.authorize"
    if kind in (LIFECYCLE_MODEL_ACTION, LIFECYCLE_MODEL_ATTEMPT):
        return "model.generate"
    if kind in (LIFECYCLE_TOOL_ACTION, LIFECYCLE_TOOL_ATTEMPT):
        return "tool.invoke"
    return "run.execute"


def _lifecycle_outcome(error: BaseException | None) -> str:
    if error is None:
        return LIFECYCLE_OUTCOME_COMPLETED
    if isinstance(error, (PolicyDeniedError, ApprovalDeniedError)):
        return LIFECYCLE_OUTCOME_POLICY_DENIED
    if isinstance(error, asyncio.CancelledError):
        return LIFECYCLE_OUTCOME_CANCELLED
    if isinstance(error, (DeadlineExceededError, TimeoutError)):
        return LIFECYCLE_OUTCOME_TIMEOUT
    return LIFECYCLE_OUTCOME_FAILED


async def _observe_lifecycle(
    observer: LifecycleObserver | None,
    kind: str,
    phase: str,
    error: BaseException | None = None,
) -> None:
    if observer is None:
        return
    scope = _LIFECYCLE_SCOPE.get()
    ids = _LIFECYCLE_IDS.get()
    event = LifecycleEvent(
        kind=kind,
        phase=phase,
        run_id=scope.run_id if scope is not None else "",
        root_run_id=scope.root_run_id if scope is not None else "",
        parent_run_id=scope.parent_run_id if scope is not None else "",
        session_id=scope.session_id if scope is not None else "",
        action_id=ids.action_id,
        attempt_id=ids.attempt_id,
        at=datetime.now(timezone.utc),
    )
    if error is not None:
        error_class = classify_error(error, _lifecycle_operation(kind))
        event = LifecycleEvent(
            **{
                **event.__dict__,
                "outcome": _lifecycle_outcome(error),
                "error": LifecycleError(
                    code=error_class.code,
                    category=error_class.category,
                    operation=error_class.operation,
                ),
            }
        )
    elif phase == LIFECYCLE_END:
        event = LifecycleEvent(**{**event.__dict__, "outcome": "completed"})
    try:
        result = observer.observe_lifecycle(event)
        if hasattr(result, "__await__"):
            await result
    except Exception:
        return


@asynccontextmanager
async def _lifecycle_action(
    observer: LifecycleObserver | None, kind: str, action_id: str
) -> AsyncIterator[None]:
    if observer is None:
        yield
        return
    token = _LIFECYCLE_IDS.set(_LifecycleIDs(action_id=action_id))
    await _observe_lifecycle(observer, kind, LIFECYCLE_START)
    error: BaseException | None = None
    try:
        yield
    except BaseException as exc:
        error = exc
        raise
    finally:
        await _observe_lifecycle(observer, kind, LIFECYCLE_END, error)
        _LIFECYCLE_IDS.reset(token)


@asynccontextmanager
async def _lifecycle_attempt(
    observer: LifecycleObserver | None, kind: str, attempt_kind: str
) -> AsyncIterator[None]:
    if observer is None:
        yield
        return
    scope = _LIFECYCLE_SCOPE.get()
    ids = _LIFECYCLE_IDS.get()
    attempt_id = ids.attempt_id
    if scope is not None and ids.action_id:
        attempt_id = (
            f"{ids.action_id}:{attempt_kind}:{next(scope.attempt_sequence)}"
        )
    token = _LIFECYCLE_IDS.set(
        _LifecycleIDs(action_id=ids.action_id, attempt_id=attempt_id)
    )
    await _observe_lifecycle(observer, kind, LIFECYCLE_START)
    error: BaseException | None = None
    try:
        yield
    except BaseException as exc:
        error = exc
        raise
    finally:
        await _observe_lifecycle(observer, kind, LIFECYCLE_END, error)
        _LIFECYCLE_IDS.reset(token)


__all__ = [
    "LIFECYCLE_END",
    "LIFECYCLE_KINDS",
    "LIFECYCLE_MODEL_ACTION",
    "LIFECYCLE_MODEL_ATTEMPT",
    "LIFECYCLE_OBSERVATION_METRICS",
    "LIFECYCLE_OBSERVATION_MODES",
    "LIFECYCLE_OBSERVATION_SPAN_NAMES",
    "LIFECYCLE_OUTCOMES",
    "LIFECYCLE_OUTCOME_CANCELLED",
    "LIFECYCLE_OUTCOME_COMPLETED",
    "LIFECYCLE_OUTCOME_FAILED",
    "LIFECYCLE_OUTCOME_POLICY_DENIED",
    "LIFECYCLE_OUTCOME_TIMEOUT",
    "LIFECYCLE_OUTCOME_UNKNOWN",
    "LIFECYCLE_PHASES",
    "LIFECYCLE_POLICY",
    "LIFECYCLE_PRIVACY_EXCLUDED",
    "LIFECYCLE_RUN",
    "LIFECYCLE_START",
    "LIFECYCLE_TOOL_ACTION",
    "LIFECYCLE_TOOL_ATTEMPT",
    "LIFECYCLE_V1",
    "LifecycleError",
    "LifecycleEvent",
    "LifecycleKind",
    "LifecycleObserver",
    "LifecycleObserverFunc",
    "LifecycleOutcome",
    "LifecyclePhase",
    "TraceContext",
    "current_trace_context",
    "use_trace_context",
]
