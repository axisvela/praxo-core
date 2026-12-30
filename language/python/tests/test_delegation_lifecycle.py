from __future__ import annotations

import asyncio
import unittest

from praxo import contract04
from praxo.delegation import (
    SubagentManager, SubagentRequest, SubagentResult, SubagentStatus,
)
from praxo.model import Message, Response
from praxo.policy import Decision, FuncHook


class Model:
    async def generate(self, request):
        return Response(Message(role="assistant", content="done"))


class Runner:
    def __init__(self, fail=False):
        self.started = asyncio.Event()
        self.cancel_seen = asyncio.Event()
        self.cancellations = 0
        self.release = asyncio.Event()
        self.effects = 0
        self.updates = 0
        self.fail = fail

    async def run(self, request):
        self.started.set()
        while not self.release.is_set():
            try:
                await self.release.wait()
            except asyncio.CancelledError:
                self.cancellations += 1
                self.cancel_seen.set()
        self.effects += 1
        if self.fail:
            raise RuntimeError("late failure")
        return SubagentResult(output="late success")

    async def update(self, task_id, prompt):
        self.updates += 1


class Fixture:
    def __init__(self, kind, runner, capacity=1):
        self.kind = kind
        if kind == "legacy":
            self.manager = SubagentManager(runner)
        else:
            self.root = contract04.new_root(Model(), [], [], [], FuncHook(lambda action: Decision(True)),
                                           contract04.Limits(4, 4, 0, 2))
            self.manager = contract04.DelegationManager(self.root, workers=1, capacity=capacity, runner=runner)

    async def launch(self):
        if self.kind == "legacy":
            return (await self.manager.launch(SubagentRequest("parent", "child", "go"))).id
        return self.manager.launch(self.manager.root, "go", [])

    async def cancel(self, task):
        if self.kind == "legacy":
            await self.manager.cancel(task)
        else:
            self.manager.cancel(task)

    async def wait(self, task, timeout=1):
        return await self.manager.wait(task, timeout)

    async def close(self):
        if self.kind != "legacy":
            await self.manager.close(1)


class DelegationLifecycleTests(unittest.IsolatedAsyncioTestCase):
    async def test_cancel_does_not_finish_until_the_runner_has_exited(self):
        for kind in ("legacy", "governed"):
            for fail in (False, True):
                with self.subTest(kind=kind, fail=fail):
                    runner = Runner(fail)
                    f = Fixture(kind, runner)
                    task = await f.launch()
                    await asyncio.wait_for(runner.started.wait(), 1)
                    try:
                        await f.cancel(task)
                        await asyncio.wait_for(runner.cancel_seen.wait(), 1)
                        second = asyncio.create_task(f.wait(task))
                        timed_out = False
                        try:
                            await f.wait(task, 0.01)
                        except TimeoutError:
                            timed_out = True
                        settled_early = second.done()
                        effects_before_exit = runner.effects
                        runner.release.set()
                        final = await second
                        self.assertTrue(timed_out)
                        self.assertFalse(settled_early)
                        self.assertEqual(effects_before_exit, 0)
                        self.assertIs(final.status, SubagentStatus.CANCELED)
                        self.assertEqual(final.output, "")
                        self.assertEqual(runner.effects, 1)
                        self.assertEqual(await f.wait(task), final)
                    finally:
                        runner.release.set()
                        await f.wait(task)
                        await f.close()

    async def test_terminal_results_do_not_change_after_late_cancellation(self):
        for kind in ("legacy", "governed"):
            for fail in (False, True):
                with self.subTest(kind=kind, fail=fail):
                    runner = Runner(fail)
                    runner.release.set()
                    f = Fixture(kind, runner)
                    try:
                        task = await f.launch()
                        before = await f.wait(task)
                        await f.cancel(task)
                        self.assertEqual(await f.wait(task), before)
                    finally:
                        await f.close()

    async def test_update_cannot_start_new_work_after_cancel_request(self):
        runner = Runner()
        f = Fixture("legacy", runner)
        task = await f.launch()
        await asyncio.wait_for(runner.started.wait(), 1)
        try:
            await f.cancel(task)
            with self.assertRaises(ValueError):
                await f.manager.update(task, "updated")
            self.assertEqual(runner.updates, 0)
        finally:
            runner.release.set()
            await f.wait(task)

    async def test_queued_cancel_releases_capacity_not_cumulative_budget(self):
        runner = Runner()
        f = Fixture("governed", runner)
        first = await f.launch()
        await asyncio.wait_for(runner.started.wait(), 1)
        try:
            second = await f.launch()
            await f.cancel(second)
            self.assertIs((await f.wait(second)).status, SubagentStatus.CANCELED)
            third = await f.launch()
            self.assertEqual(f.root.usage()[0], 3)
            runner.release.set()
            await f.wait(first)
            await f.wait(third)
            self.assertEqual(runner.effects, 2)
        finally:
            runner.release.set()
            await f.close()

    async def test_close_does_not_recancel_an_already_cancelled_running_task(self):
        runner = Runner()
        f = Fixture("governed", runner)
        task = await f.launch()
        await asyncio.wait_for(runner.started.wait(), 1)
        try:
            await f.cancel(task)
            await asyncio.wait_for(runner.cancel_seen.wait(), 1)
            await f.cancel(task)
            self.assertFalse(await f.manager.close(0.01))
            self.assertEqual(runner.cancellations, 1)
        finally:
            runner.release.set()
            self.assertIs((await f.wait(task)).status, SubagentStatus.CANCELED)
            self.assertTrue(await f.manager.close(1))


if __name__ == "__main__":
    unittest.main()
