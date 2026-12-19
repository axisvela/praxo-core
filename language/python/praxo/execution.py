from __future__ import annotations

import time
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass
from typing import Any, Iterator, Protocol, runtime_checkable

EFFECT_COMMITTED = "committed"
EFFECT_NO_EFFECT = "no-effect"
EFFECT_UNKNOWN = "unknown"
EFFECT_CERTAINTY_VALUES = (EFFECT_COMMITTED, EFFECT_NO_EFFECT, EFFECT_UNKNOWN)
EXECUTION_STATE_VALUES = ("succeeded", "failed", "cancelled")
METRIC_LABEL_FIELDS = ("code", "category", "operation")

_DEADLINE: ContextVar[float | None] = ContextVar("praxo_execution_deadline", default=None)
_DEADLINE_OWNED: ContextVar[bool] = ContextVar(
    "praxo_execution_deadline_owned", default=False
)


@contextmanager
def deadline_scope(timeout: float | None) -> Iterator[float | None]:
    if timeout is None:
        yield None
        return
    deadline = time.monotonic() + max(0.0, float(timeout))
    token = _DEADLINE.set(deadline)
    owned_token = _DEADLINE_OWNED.set(True)
    try:
        yield deadline
    finally:
        _DEADLINE.reset(token)
        _DEADLINE_OWNED.reset(owned_token)


def current_deadline() -> float | None:
    return _DEADLINE.get()


def remaining_time() -> float | None:
    deadline = _DEADLINE.get()
    if deadline is None:
        return None
    return max(0.0, deadline - time.monotonic())


def deadline_expired() -> bool:
    deadline = _DEADLINE.get()
    return deadline is not None and time.monotonic() >= deadline


def deadline_owned() -> bool:
    return _DEADLINE.get() is not None and _DEADLINE_OWNED.get() is True


@dataclass(frozen=True)
class OutcomeRecord:
    run_id: str
    session_id: str
    state: str
    reason: str
    effect_certainty: str
    retry_authorized: bool


@runtime_checkable
class OutcomeLedger(Protocol):
    async def record_outcome(self, record: OutcomeRecord) -> None: ...


class MemoryOutcomeLedger:
    def __init__(self) -> None:
        self.records: dict[str, OutcomeRecord] = {}
        self.order: list[str] = []

    async def record_outcome(self, record: OutcomeRecord) -> None:
        _validate_outcome_record(record)
        if record.run_id not in self.records:
            self.order.append(record.run_id)
        self.records[record.run_id] = record

    def load_outcome(self, run_id: str) -> OutcomeRecord | None:
        return self.records.get(run_id)

    def all_records(self) -> list[OutcomeRecord]:
        return [self.records[run_id] for run_id in self.order]


def _validate_outcome_record(record: OutcomeRecord) -> None:
    if not record.run_id:
        raise ValueError("execution: outcome run id required")
    if record.state not in EXECUTION_STATE_VALUES:
        raise ValueError(f"execution: invalid state: {record.state}")
    if not record.reason:
        raise ValueError("execution: reason code required")
    if record.effect_certainty not in EFFECT_CERTAINTY_VALUES:
        raise ValueError("execution: invalid effect certainty")
    if record.retry_authorized and record.effect_certainty == EFFECT_UNKNOWN:
        raise ValueError("execution: retry requires known effect certainty")


@dataclass(frozen=True)
class EffectAssessment:
    effect_certainty: str
    retry_authorized: bool


@dataclass(frozen=True)
class ExecutionOutcome:
    state: str
    reason: str | None
    effect_certainty: str
    retry_authorized: bool


def effects(
    *,
    effect_verified: bool = False,
    pre_effect_verified: bool = False,
    retry_safe: bool = False,
) -> EffectAssessment:
    if effect_verified is True and pre_effect_verified is True:
        raise ValueError("execution: contradictory effect evidence")
    certainty = (
        EFFECT_COMMITTED
        if effect_verified is True
        else EFFECT_NO_EFFECT
        if pre_effect_verified is True
        else EFFECT_UNKNOWN
    )
    return EffectAssessment(certainty, retry_safe is True and certainty != EFFECT_UNKNOWN)


def outcome(
    state: str,
    reason: str | None = None,
    *,
    effect_verified: bool = False,
    pre_effect_verified: bool = False,
    retry_safe: bool = False,
) -> ExecutionOutcome:
    if state not in EXECUTION_STATE_VALUES:
        raise ValueError(f"execution: invalid state: {state}")
    if reason is None or not reason:
        raise ValueError("execution: reason code required")
    assessment = effects(
        effect_verified=effect_verified,
        pre_effect_verified=pre_effect_verified,
        retry_safe=retry_safe,
    )
    return ExecutionOutcome(
        state,
        reason,
        assessment.effect_certainty,
        assessment.retry_authorized,
    )


def metric_labels(labels: dict[str, Any]) -> dict[str, str]:
    if not isinstance(labels, dict):
        raise ValueError("execution: metric labels must be a dict")
    for key in labels:
        if key not in METRIC_LABEL_FIELDS:
            raise ValueError(f"execution: unbounded metric label: {key}")
    result: dict[str, str] = {}
    for field in METRIC_LABEL_FIELDS:
        value = labels.get(field)
        if not isinstance(value, str) or not value:
            raise ValueError(f"execution: missing metric label: {field}")
        result[field] = value
    return result


def metric_labels_from_error(error: Any) -> dict[str, str]:
    return metric_labels(
        {
            "code": getattr(error, "code", None),
            "category": getattr(error, "category", None),
            "operation": getattr(error, "operation", None),
        }
    )
