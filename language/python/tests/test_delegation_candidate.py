from __future__ import annotations

import asyncio
import unittest

from praxo.contract04 import (
    DelegationManager as CandidateDelegationManager, DelegationBudgetError, DelegationError as DelegationCandidateError,
    DelegationDepthError, DelegationInputError, DelegationParentError, DelegationScopeError,
    new_root, parse_limits,
)
from praxo.agent import Session
from praxo.delegation import SubagentResult, SubagentStatus
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision


class PolicyHook:
    def __init__(self, allow=True, error=False, deny_names=()):
        self.allow = allow
        self.error = error
        self.deny_names = set(deny_names)

    async def authorize(self, action):
        if self.error:
            raise RuntimeError("policy backend unavailable")
        if action.tool_name in self.deny_names:
            return Decision(False, "denied")
        return Decision(self.allow)


class EffectTool:
    def __init__(self, name="read", fail=False):
        self.name = name
        self.description = name
        self.effects = 0
        self.fail = fail

    async def invoke(self, arguments):
        self.effects += 1
        if self.fail:
            raise RuntimeError("effect outcome unknown")
        return "tool-ok"


class ScriptedModel:
    def __init__(self, tool="read", hold=None, fail=False):
        self.tool = tool
        self.hold = hold
        self.fail = fail
        self.calls = 0
        self.entered = asyncio.Event()

    async def generate(self, request):
        self.calls += 1
        self.entered.set()
        if self.hold is not None:
            await self.hold.wait()
        if self.fail:
            raise RuntimeError("model unavailable")
        for message in request.messages:
            if message.role == "tool":
                return Response(message=Message(role="assistant", content="done"))
        if self.tool:
            return Response(message=Message(role="assistant", tool_calls=[ToolCall(id="t1", name=self.tool, arguments={})]))
        return Response(message=Message(role="assistant", content="done"))


def limits(child=64, model=128, tool=64, depth=2):
    return parse_limits({"childRuns": child, "modelCalls": model, "toolCalls": tool, "maxDepth": depth})


class DelegationCandidateRuntimeTests(unittest.IsolatedAsyncioTestCase):
    async def make(self, source, effect, hook, lim, **manager_kw):
        root = new_root(source, [effect], ["read"], ["read"], hook, lim)
        manager = CandidateDelegationManager(root, **manager_kw)
        self.addAsyncCleanup(manager.close, 2)
        return root, manager

    async def test_concurrent_admission_and_depth_are_atomic(self):
        gate = asyncio.Event()
        root, manager = await self.make(
            ScriptedModel(None), EffectTool(), PolicyHook(), limits(child=32, depth=1),
            workers=8, capacity=64, before_claim=lambda queued: gate.wait(),
        )
        self.addAsyncCleanup(gate.set)
        outcomes = await asyncio.gather(*(self._try_launch(manager, manager.root) for _ in range(64)))
        admitted = [value for value in outcomes if not isinstance(value, Exception)]
        denied = [value for value in outcomes if isinstance(value, DelegationBudgetError)]
        self.assertEqual((len(admitted), len(denied)), (32, 32))
        for handle in admitted:
            with self.assertRaises(DelegationDepthError):
                manager.launch(handle, "nested", [])
        self.assertEqual(root.usage(), (32, 0, 0))

    @staticmethod
    async def _try_launch(manager, parent):
        try:
            return manager.launch(parent, "run", ["read"])
        except DelegationCandidateError as error:
            return error

    async def test_real_agent_siblings_share_model_budget(self):
        source, effect = ScriptedModel(None), EffectTool()
        root, manager = await self.make(source, effect, PolicyHook(), limits(child=32, model=1, tool=1), workers=8, capacity=32)
        handles = [manager.launch(manager.root, "read", ["read"]) for _ in range(32)]
        tasks = [await manager.wait(handle, timeout=10) for handle in handles]
        completed = [task for task in tasks if task.status is SubagentStatus.COMPLETED]
        failed = [task for task in tasks if task.status is SubagentStatus.FAILED]
        self.assertEqual((len(completed), len(failed)), (1, 31))
        self.assertEqual((source.calls, effect.effects), (1, 0))
        self.assertEqual(root.usage(), (32, 1, 0))

    async def test_concurrent_native_tool_budget_single_effect(self):
        source, effect = ScriptedModel(), EffectTool()
        root, manager = await self.make(source, effect, PolicyHook(), limits(child=64, model=128, tool=1, depth=1), workers=16, capacity=64)
        handles = [manager.launch(manager.root, "read", ["read"]) for _ in range(64)]
        await asyncio.gather(*(manager.wait(handle, timeout=10) for handle in handles))
        self.assertEqual(effect.effects, 1)
        self.assertEqual(root.usage(), (64, 65, 1))

    async def test_parent_and_child_policies_cannot_be_replaced(self):
        for denied_at in ("none", "root", "child", "error", "grandchild"):
            with self.subTest(denied_at=denied_at):
                parent_hook = PolicyHook(allow=False, error=denied_at == "error") if denied_at in ("root", "error") else PolicyHook()
                child_hook = PolicyHook(False) if denied_at == "child" else None
                grand_hook = PolicyHook(False) if denied_at == "grandchild" else None
                source, effect = ScriptedModel(), EffectTool()
                root = new_root(source, [effect], ["read"], ["read"], parent_hook, limits(child=2, model=8, tool=1))
                child_node = root.child(["read"], child_hook)
                grandchild_node = child_node.child(["read"], grand_hook)
                expected_effects = 1 if denied_at == "none" else 0
                try:
                    await grandchild_node.run(Session("grandchild"), "read")
                    succeeded = True
                except (PolicyDeniedError, RuntimeError, DelegationCandidateError):
                    succeeded = False
                self.assertEqual(effect.effects, expected_effects)
                self.assertEqual(root.usage()[2], expected_effects)
                self.assertEqual(succeeded, denied_at == "none")

    async def test_policy_mutation_does_not_leak_and_integer_stays_exact(self):
        exact = 9007199254740993

        class MutatingHook:
            async def authorize(self, action):
                action.arguments["nested"]["value"] = "mutated"
                action.arguments["number"] = 0
                return Decision(True)

        class InspectingHook:
            async def authorize(self, action):
                return Decision(action.arguments["nested"]["value"] == "original" and action.arguments["number"] == exact)

        from praxo.policy import Action
        source = ScriptedModel(None)
        root = new_root(source, [EffectTool()], ["read"], ["read"], MutatingHook(), limits())
        child = root.child(["read"], InspectingHook())
        await child.authorize(Action("tool.invoke", "s", "read", {"nested": {"value": "original"}, "number": exact}))

    async def test_frozen_scope_and_empty_scope(self):
        source, effect = ScriptedModel(), EffectTool()
        root, manager = await self.make(source, effect, PolicyHook(), limits(child=4, model=8, tool=4, depth=2))
        with self.assertRaises(DelegationScopeError):
            manager.launch(manager.root, "write", ["write"])
        scope = ["read"]
        child = manager.launch(manager.root, "read", scope)
        scope[0] = "write"
        self.assertEqual(set(child._node.scope), {"read"})
        await manager.wait(child, timeout=5)
        self.assertEqual(effect.effects, 1)

        empty_scope_root = new_root(ScriptedModel(None), [EffectTool()], ["read"], ["read"], PolicyHook(), limits(child=2, model=2))
        empty_child = empty_scope_root.child([])
        result = await empty_child.run(Session("empty"), "read")
        self.assertEqual(result.output, "done")
        self.assertEqual(empty_scope_root.usage()[2], 0)

    async def test_queued_cancellation_never_enters_runner_and_is_not_refunded(self):
        source, effect = ScriptedModel(None), EffectTool()
        first_started, release_gate = asyncio.Event(), asyncio.Event()
        entered = []

        class Runner:
            async def run(self, request):
                entered.append(request.parent_session_id)
                return SubagentResult(request.parent_session_id, "candidate", "ok")

        root = new_root(source, [effect], ["read"], ["read"], PolicyHook(), limits(child=1, model=1, tool=1, depth=1))

        async def before_claim(queued):
            first_started.set()
            await release_gate.wait()

        manager = CandidateDelegationManager(root, workers=1, capacity=4, runner=Runner(), before_claim=before_claim)
        self.addAsyncCleanup(manager.close, 2)
        handle = manager.launch(manager.root, "run", [])
        await asyncio.wait_for(first_started.wait(), timeout=2)
        manager.cancel(handle)
        task = await manager.wait(handle, timeout=2)
        self.assertIs(task.status, SubagentStatus.CANCELED)
        release_gate.set()
        with self.assertRaises(DelegationBudgetError):
            manager.launch(manager.root, "again", [])
        await asyncio.sleep(0.02)
        self.assertEqual(entered, [])
        self.assertEqual(source.calls, 0)
        self.assertEqual(root.usage(), (1, 0, 0))

    async def test_inflight_cancellation_propagates_without_refunding_started_model(self):
        hold = asyncio.Event()
        source, effect = ScriptedModel(None, hold=hold), EffectTool()
        root, manager = await self.make(source, effect, PolicyHook(), limits(child=3, model=3, depth=2), workers=2, capacity=8)
        child = manager.launch(manager.root, "hold", [])
        await asyncio.wait_for(source.entered.wait(), timeout=2)
        manager.cancel(child)
        task = await manager.wait(child, timeout=5)
        self.assertIs(task.status, SubagentStatus.CANCELED)
        self.assertEqual(task.output, "")
        self.assertEqual(source.calls, 1)
        self.assertEqual(root.usage(), (1, 1, 0))
        # Canceling root's child does not poison the manager's ability to run a new root-owned task.
        child2 = manager.launch(manager.root, "again", [])
        hold.set()
        task2 = await manager.wait(child2, timeout=5)
        self.assertIs(task2.status, SubagentStatus.COMPLETED)
        self.assertEqual(root.usage(), (2, 2, 0))

    async def test_failed_started_model_and_tool_calls_are_not_refunded(self):
        bad_model, effect = ScriptedModel(None, fail=True), EffectTool()
        root, manager = await self.make(bad_model, effect, PolicyHook(), limits(child=4, model=1, tool=1))
        handle = manager.launch(manager.root, "fail", [])
        task = await manager.wait(handle, timeout=5)
        self.assertIs(task.status, SubagentStatus.FAILED)
        self.assertEqual(root.usage(), (1, 1, 0))

        source, bad_tool = ScriptedModel("read"), EffectTool(fail=True)
        root2, manager2 = await self.make(source, bad_tool, PolicyHook(), limits(child=4, model=4, tool=1))
        handle = manager2.launch(manager2.root, "fail", ["read"])
        await manager2.wait(handle, timeout=5)
        self.assertEqual(bad_tool.effects, 1)
        self.assertEqual(root2.usage()[2], 1)

    async def test_close_does_not_pretend_uncooperative_runner_stopped(self):
        entered, release = asyncio.Event(), asyncio.Event()

        class UncooperativeRunner:
            async def run(self, request):
                entered.set()
                try:
                    await release.wait()
                except asyncio.CancelledError:
                    await release.wait()
                from praxo.delegation import SubagentResult
                return SubagentResult(request.parent_session_id, "candidate", "late")
        root = new_root(ScriptedModel(None), [], [], [], PolicyHook(), limits(child=2, model=2, depth=1))
        manager = CandidateDelegationManager(root, workers=1, capacity=4, runner=UncooperativeRunner())
        running = manager.launch(manager.root, "running", [])
        await asyncio.wait_for(entered.wait(), timeout=2)
        queued = manager.launch(manager.root, "queued", [])
        closed = await manager.close(timeout=0.05)
        self.assertFalse(closed)
        queued_task = await manager.wait(queued, timeout=1)
        self.assertIs(queued_task.status, SubagentStatus.CANCELED)
        self.assertEqual(root.usage(), (2, 0, 0))
        release.set()
        running_task = await manager.wait(running, timeout=2)
        self.assertIs(running_task.status, SubagentStatus.CANCELED)
        self.assertEqual(running_task.output, "")
        self.assertTrue(await manager.close(timeout=1))

    async def test_forged_handles_and_resets_rejected_before_admission(self):
        root, manager = await self.make(ScriptedModel(None), EffectTool(), PolicyHook(), limits(child=1, model=1, depth=1))
        for forged in (None, "root", object()):
            with self.assertRaises(DelegationParentError):
                manager.launch(forged, "x", [])
        for payload in ('{"prompt":"x","tools":[],"depth":0}', '{"prompt":"x","tools":[],"allowNoPolicy":true}', '{"prompt":"x","tools":[],"limits":{"toolCalls":99}}'):
            with self.assertRaises(DelegationCandidateError):
                manager.launch_json(manager.root, payload)
        self.assertEqual(root.usage(), (0, 0, 0))


if __name__ == "__main__":
    unittest.main()
