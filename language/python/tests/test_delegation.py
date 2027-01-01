from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import praxo
import praxo.delegation as delegation
from praxo import contract04
from praxo.delegation import (
    ControllableRunner,
    SubagentMode,
    SubagentRequest,
    SubagentResult,
    SubagentRunner,
    SubagentStatus,
    SubagentTask,
    SubagentUpdateUnsupported,
)
from praxo.model import Message, Response
from praxo.policy import Decision, FuncHook


class Runner:
    def __init__(self) -> None:
        self.requests: list[SubagentRequest] = []

    async def run(self, request: SubagentRequest) -> SubagentResult:
        self.requests.append(request)
        return SubagentResult(output="done")


class FailingRunner:
    async def run(self, request: SubagentRequest) -> SubagentResult:
        raise RuntimeError("boom")


class ControllableRunnerStub:
    async def run(self, request: SubagentRequest) -> SubagentResult:
        return SubagentResult(output="done")

    async def update(self, task_id: str, prompt: str) -> None:
        return None


class Model:
    async def generate(self, request):
        return Response(message=Message(role="assistant", content="done"))


def request() -> SubagentRequest:
    return SubagentRequest(
        parent_session_id="parent",
        agent_id="child",
        prompt="do work",
        mode=SubagentMode.FORK,
    )


def root():
    return contract04.new_root(
        Model(),
        [],
        [],
        [],
        FuncHook(lambda action: Decision(True)),
        contract04.Limits(4, 4, 0, 2),
    )


class DelegationContractTests(unittest.IsolatedAsyncioTestCase):
    def test_shared_dtos_and_runner_protocols(self) -> None:
        req = request()
        self.assertEqual(req.parent_session_id, "parent")
        self.assertEqual(req.agent_id, "child")
        self.assertEqual(req.prompt, "do work")
        self.assertEqual(req.mode, SubagentMode.FORK)
        self.assertEqual(req.context, {})
        self.assertEqual(req.history, [])

        result = SubagentResult("child-1", "child", "done")
        self.assertEqual(result.task_id, "child-1")
        self.assertEqual(result.agent_id, "child")
        self.assertEqual(result.output, "done")

        task = SubagentTask(
            "child-1",
            "parent",
            "child",
            SubagentMode.FORK,
            SubagentStatus.RUNNING,
        )
        self.assertIs(task.status, SubagentStatus.RUNNING)
        self.assertEqual(task.output, "")
        self.assertEqual(task.error, "")

        self.assertIsInstance(Runner(), SubagentRunner)
        self.assertIsInstance(ControllableRunnerStub(), SubagentRunner)
        self.assertIsInstance(ControllableRunnerStub(), ControllableRunner)
        self.assertNotIsInstance(Runner(), ControllableRunner)

    def test_update_unsupported_error_contract(self) -> None:
        error = SubagentUpdateUnsupported("agent: subagent update unsupported")
        self.assertIsInstance(error, RuntimeError)
        self.assertEqual(str(error), "agent: subagent update unsupported")

    def test_legacy_manager_symbol_is_removed(self) -> None:
        self.assertNotIn("SubagentManager", praxo.__all__)
        self.assertFalse(hasattr(praxo, "SubagentManager"))
        self.assertFalse(hasattr(delegation, "SubagentManager"))

    async def test_governed_manager_runs_runner_and_reports_completion(self) -> None:
        runner = Runner()
        manager = contract04.DelegationManager(
            root(), workers=1, capacity=4, runner=runner
        )
        try:
            handle = manager.launch(manager.root, "do work", [])
            self.assertEqual(handle.id, "child-1")
            final = await manager.wait(handle, timeout=2)
            self.assertIs(final.status, SubagentStatus.COMPLETED)
            self.assertEqual(final.output, "done")
            self.assertEqual(len(runner.requests), 1)
            self.assertEqual(runner.requests[0].prompt, "do work")
        finally:
            await manager.close(1)

    async def test_governed_manager_reports_runner_failure(self) -> None:
        manager = contract04.DelegationManager(
            root(), workers=1, capacity=4, runner=FailingRunner()
        )
        try:
            handle = manager.launch(manager.root, "do work", [])
            final = await manager.wait(handle, timeout=2)
            self.assertIs(final.status, SubagentStatus.FAILED)
            self.assertIn("boom", final.error)
        finally:
            await manager.close(1)

    async def test_governed_manager_rejects_unknown_handle(self) -> None:
        manager = contract04.DelegationManager(root(), workers=1, capacity=4)
        try:
            with self.assertRaises(contract04.DelegationParentError):
                await manager.wait("missing", timeout=0.1)
        finally:
            await manager.close(1)
