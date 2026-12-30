from __future__ import annotations

import asyncio
from collections import deque


class _TaskLifecycle:
    def __init__(self, transition):
        self.status = "queued"
        self.cancel_requested = False
        self.done = asyncio.Event()
        self._transition = transition

    @property
    def terminal(self):
        return self.status in ("completed", "failed", "canceled")

    def start(self):
        if self.status != "queued":
            return False
        self.status = "running"
        self._transition(self.status, "", "")
        return True

    def request_cancel(self):
        if self.terminal or self.cancel_requested:
            return False
        self.cancel_requested = True
        if self.status == "queued":
            self._commit("canceled")
        return True

    def complete(self, output):
        self._commit("canceled" if self.cancel_requested else "completed", output)

    def fail(self, error):
        self._commit("canceled" if self.cancel_requested else "failed", error=error)

    def _commit(self, status, output="", error=""):
        if self.terminal:
            return
        self.status = status
        self._transition(status, output if status == "completed" else "", error if status == "failed" else "")
        self.done.set()


class _TaskQueue:
    def __init__(self, capacity):
        self._capacity = capacity
        self._items = deque()
        self._ready = asyncio.Event()

    def full(self):
        return len(self._items) >= self._capacity

    def put_nowait(self, item):
        if self.full():
            raise asyncio.QueueFull
        self._items.append(item)
        self._ready.set()

    async def get(self):
        while not self._items:
            self._ready.clear()
            await self._ready.wait()
        return self._items.popleft()

    def discard(self, predicate):
        self._items = deque(item for item in self._items if not predicate(item))
        if not self._items:
            self._ready.clear()
