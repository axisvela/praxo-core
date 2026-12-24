from __future__ import annotations

import asyncio
import inspect
from dataclasses import dataclass
from typing import Any, Callable

from ._portable_validation import Diagnostic


class PartialResourceError(Exception):
    def __init__(self, resource: Any):
        super().__init__("candidate resource preparation failed")
        self.resource = resource


@dataclass(frozen=True)
class Outcome:
    value: Any = None
    error: BaseException | None = None


_pending: set[asyncio.Task] = set()


def _track(task: asyncio.Task) -> asyncio.Task:
    _pending.add(task)
    task.add_done_callback(_pending.discard)
    return task


async def invoke(operation: Callable, *args):
    if inspect.iscoroutinefunction(operation):
        result = operation(*args)
    else:
        result = await asyncio.shield(asyncio.create_task(asyncio.to_thread(operation, *args)))
    if inspect.isawaitable(result):
        return await result
    return result


def start(operation: Callable) -> asyncio.Task:
    async def capture():
        try:
            return Outcome(await operation())
        except (Exception, asyncio.CancelledError) as error:
            value = error.resource if isinstance(error, PartialResourceError) else None
            return Outcome(value, error)

    return _track(asyncio.create_task(capture()))


def cleanup_diagnostic(error: BaseException, path=()) -> Diagnostic:
    incomplete = isinstance(error, (TimeoutError, asyncio.CancelledError))
    return Diagnostic(
        "binding", "CONFIG_CLEANUP_INCOMPLETE" if incomplete else "CONFIG_CLEANUP_FAILED",
        tuple(path), "candidate resource cleanup did not complete successfully",
    )


class Lease:
    def __init__(self, operation: Callable, close: Callable | None = None):
        self.close = close
        self.release_requested = False
        self.opened = start(lambda: invoke(operation))
        self.close_task: asyncio.Task | None = None
        self.done = None
        self.opened.add_done_callback(self._on_opened)

    def _future(self):
        if self.done is None:
            self.done = asyncio.get_running_loop().create_future()
        return self.done

    def _on_opened(self, _task):
        if self.release_requested and self.close_task is None and not self._future().done():
            _track(asyncio.create_task(self._perform_close()))

    async def _close(self):
        resource = self.opened.result().value
        if resource is None:
            return
        if self.close is not None:
            await invoke(self.close, resource)
        else:
            method = getattr(resource, "close", None)
            if not callable(method):
                raise ValueError("candidate transport has no close operation")
            await invoke(method)

    async def _perform_close(self):
        if self._future().done():
            return
        if self.close_task is not None:
            outcome = await self._future()
            if outcome.error is not None:
                raise outcome.error
            return
        self.close_task = asyncio.current_task()
        try:
            await self._close()
            outcome = Outcome()
        except (Exception, asyncio.CancelledError) as error:
            outcome = Outcome(None, error)
        if not self._future().done():
            self._future().set_result(outcome)
        if outcome.error is not None:
            raise outcome.error

    async def release(self):
        self.release_requested = True
        self._future()
        await self.opened
        await self._perform_close()


class Resources:
    def __init__(self, cleanup_timeout: float):
        self.cleanup_timeout = cleanup_timeout
        self.entries: list[tuple[tuple, Callable]] = []
        self.task: asyncio.Task | None = None

    def own(self, path, operation: Callable):
        if self.task is not None:
            raise RuntimeError("candidate cleanup has already started")
        self.entries.append((tuple(path), operation))

    async def _cleanup(self):
        diagnostics = []
        for path, close in reversed(self.entries):
            task = start(lambda close=close: invoke(close))
            await asyncio.sleep(0)
            done, _ = await asyncio.wait([task], timeout=self.cleanup_timeout)
            if task not in done:
                diagnostics.append(cleanup_diagnostic(TimeoutError(), path))
            elif task.result().error is not None:
                diagnostics.append(cleanup_diagnostic(task.result().error, path))
        return tuple(diagnostics)

    async def release(self, timeout: float | None = None) -> list[Diagnostic]:
        if not self.entries:
            return []
        if self.task is None:
            self.task = start(self._cleanup)
        if timeout is None:
            outcome = await asyncio.shield(self.task)
        else:
            done, _ = await asyncio.wait([self.task], timeout=max(0.0, timeout))
            if self.task not in done:
                return [cleanup_diagnostic(TimeoutError())]
            outcome = self.task.result()
        if outcome.error is not None:
            return [cleanup_diagnostic(outcome.error)]
        return list(outcome.value)
