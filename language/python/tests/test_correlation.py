from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import (
    Agent,
    AgentOptions,
    Decision,
    FuncHook,
    Session,
    ToolScope,
    ToolScopeMode,
    current_correlation,
)
from praxo.middleware import Middleware
from praxo.model import Message, Response, ToolCall
from praxo.tool import Registry


class RecordingModel:
    def __init__(self, child=None, tool_call=False):
        self.child = child
        self.tool_call = tool_call
        self.seen = []
        self.after_child = []

    async def generate(self, request):
        self.seen.append(current_correlation())
        if self.child is not None:
            await self.child.run(Session(id="child-session"), "child")
            self.after_child.append(current_correlation())
        if self.tool_call and not any(message.role == "tool" for message in request.messages):
            return Response(message=Message(role="assistant", tool_calls=[
                ToolCall(id="c1", name="echo", arguments={"text": "hi"}),
            ]))
        return Response(message=Message(role="assistant", content="done"))


class RecordingTool:
    name = "echo"
    description = "echo"

    def __init__(self):
        self.seen = []
        self.effects = 0

    async def invoke(self, arguments):
        self.effects += 1
        self.seen.append(current_correlation())
        return arguments


class CorrelationTests(unittest.IsolatedAsyncioTestCase):
    async def test_run_correlation_is_visible_and_parent_child_is_isolated(self):
        self.assertIsNone(current_correlation())
        child_model = RecordingModel()
        child = Agent(AgentOptions(
            model=child_model,
            policy=FuncHook(lambda action: Decision(True)),
            scope=ToolScope(ToolScopeMode.NONE),
        ))
        parent_model = RecordingModel(child=child)
        parent_policy = []
        parent_middleware = []
        parent = Agent(AgentOptions(
            model=parent_model,
            policy=FuncHook(lambda action: parent_policy.append(current_correlation()) or Decision(True)),
            middleware=[Middleware(before_run=lambda state: parent_middleware.append(current_correlation()))],
            scope=ToolScope(ToolScopeMode.NONE),
        ))
        result = await parent.run(Session(id="parent-session"), "go")
        self.assertIsNone(current_correlation())
        self.assertIsNotNone(result.run_id)
        parent_correlation = parent_model.seen[0]
        self.assertEqual(parent_correlation.run_id, result.run_id)
        self.assertEqual(parent_correlation.root_run_id, result.run_id)
        self.assertEqual(parent_correlation.parent_run_id, "")
        self.assertEqual(parent_correlation.session_id, "parent-session")
        self.assertTrue(all(item == parent_correlation for item in parent_policy))
        self.assertEqual(parent_middleware, [parent_correlation])
        self.assertEqual(parent_model.after_child, [parent_correlation])
        child_correlation = child_model.seen[0]
        self.assertNotEqual(child_correlation.run_id, parent_correlation.run_id)
        self.assertEqual(child_correlation.root_run_id, parent_correlation.run_id)
        self.assertEqual(child_correlation.parent_run_id, parent_correlation.run_id)
        self.assertEqual(child_correlation.session_id, "child-session")

    async def test_correlation_is_visible_to_tool_and_final_authorization(self):
        tool = RecordingTool()
        registry = Registry()
        registry.register(tool)
        actions = []
        model = RecordingModel(tool_call=True)
        agent = Agent(AgentOptions(
            model=model,
            tools=registry,
            policy=FuncHook(lambda action: actions.append((action.kind, current_correlation())) or Decision(True)),
            scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
        ))
        result = await agent.run(Session(id="s1"), "go")
        self.assertIsNotNone(model.seen[0])
        self.assertTrue(tool.seen and all(item == model.seen[0] for item in tool.seen))
        self.assertTrue(actions)
        self.assertTrue(all(item[1] == model.seen[0] for item in actions))
        self.assertEqual(tool.effects, 1)
        self.assertEqual(result.run_id, model.seen[0].run_id)

    async def test_concurrent_runs_keep_distinct_correlations(self):
        import asyncio

        started = [asyncio.Event(), asyncio.Event()]
        release = asyncio.Event()

        class BlockingModel:
            def __init__(self, index):
                self.index = index
                self.seen = []

            async def generate(self, request):
                self.seen.append(current_correlation())
                started[self.index].set()
                if self.index == 0:
                    await release.wait()
                return Response(message=Message(role="assistant", content="done"))

        models = [BlockingModel(0), BlockingModel(1)]
        agents = [
            Agent(AgentOptions(
                model=model,
                policy=FuncHook(lambda action: Decision(True)),
                scope=ToolScope(ToolScopeMode.NONE),
            ))
            for model in models
        ]
        first = asyncio.create_task(agents[0].run(Session(id="a"), "go"))
        await started[0].wait()
        second = asyncio.create_task(agents[1].run(Session(id="b"), "go"))
        await started[1].wait()
        release.set()
        first_result, second_result = await asyncio.gather(first, second)
        self.assertNotEqual(first_result.run_id, second_result.run_id)
        self.assertNotEqual(models[0].seen[0].run_id, models[1].seen[0].run_id)
        self.assertEqual(models[0].seen[0].session_id, "a")
        self.assertEqual(models[1].seen[0].session_id, "b")


if __name__ == "__main__":
    unittest.main()
