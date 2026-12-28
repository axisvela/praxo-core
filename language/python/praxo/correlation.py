from __future__ import annotations

import itertools
import time
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass
from typing import Iterator

_run_sequence = itertools.count(1)


@dataclass(frozen=True)
class ExecutionCorrelation:
    run_id: str
    root_run_id: str
    parent_run_id: str
    session_id: str


_CORRELATION: ContextVar[ExecutionCorrelation | None] = ContextVar(
    "praxo_execution_correlation", default=None
)


def current_correlation() -> ExecutionCorrelation | None:
    return _CORRELATION.get()


@contextmanager
def _correlation_scope(correlation: ExecutionCorrelation) -> Iterator[None]:
    token = _CORRELATION.set(correlation)
    try:
        yield
    finally:
        _CORRELATION.reset(token)


def _new_run_id() -> str:
    return f"run-{time.time_ns()}-{next(_run_sequence)}"


def _run_correlation(run_id: str, session_id: str) -> ExecutionCorrelation:
    parent = current_correlation()
    return ExecutionCorrelation(
        run_id=run_id,
        root_run_id=(
            parent.root_run_id
            if parent is not None and parent.root_run_id
            else run_id
        ),
        parent_run_id=parent.run_id if parent is not None else "",
        session_id=session_id,
    )


__all__ = ["ExecutionCorrelation", "current_correlation"]
