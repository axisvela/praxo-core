from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.tool import Registry


class ScriptModel:
    def __init__(self, responses):
        self.responses = list(responses)

    async def generate(self, request):
        return self.responses.pop(0)


class RecordingTool:
    def __init__(self, name):
        self.name = name
        self.description = name
        self.calls = []

    async def invoke(self, arguments):
        self.calls.append(arguments)
        return arguments


class AllowPolicy:
    async def authorize(self, action):
        return Decision(True)


def content(text: str) -> Response:
    return Response(message=Message(role="assistant", content=text))


def tool_call(name: str) -> Response:
    return Response(
        message=Message(
            role="assistant",
            tool_calls=[ToolCall(id="c1", name=name, arguments={"value": "x"})],
        )
    )


def registry(*names):
    tools = Registry()
    tracked = {}
    for name in names:
        tool = RecordingTool(name)
        tracked[name] = tool
        tools.register(tool)
    return tools, tracked


class GovernanceTest(unittest.IsolatedAsyncioTestCase):
    def test_governed_requires_policy(self):
        with self.assertRaises(ValueError):
            Agent(
                AgentOptions(
                    model=ScriptModel([content("ok")]),
                    governed=True,
                    scope=ToolScope(ToolScopeMode.NONE),
                )
            )

    def test_governed_requires_scope(self):
        with self.assertRaises(ValueError):
            Agent(
                AgentOptions(
                    model=ScriptModel([content("ok")]),
                    governed=True,
                    policy=AllowPolicy(),
                )
            )

    async def test_policy_opt_out_is_independent(self):
        with self.assertRaises(ValueError):
            Agent(
                AgentOptions(
                    model=ScriptModel([content("ok")]),
                    governed=True,
                    allow_no_policy=True,
                )
            )
        agent = Agent(
            AgentOptions(
                model=ScriptModel([content("ok")]),
                governed=True,
                allow_no_policy=True,
                scope=ToolScope(ToolScopeMode.NONE),
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "ok")

    async def test_none_scope_exposes_no_tools(self):
        tools, tracked = registry("echo")
        agent = Agent(
            AgentOptions(
                model=ScriptModel([tool_call("echo")]),
                tools=tools,
                governed=True,
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NONE),
            )
        )
        with self.assertRaises(Exception):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(tracked["echo"].calls, [])

    async def test_named_scope_filters_tools(self):
        tools, tracked = registry("echo", "other")
        agent = Agent(
            AgentOptions(
                model=ScriptModel([tool_call("echo"), content("final")]),
                tools=tools,
                governed=True,
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
            )
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "final")
        self.assertEqual(len(tracked["echo"].calls), 1)
        self.assertEqual(tracked["other"].calls, [])

    def test_named_scope_rejects_unregistered(self):
        tools, _ = registry("echo")
        with self.assertRaises(ValueError):
            Agent(
                AgentOptions(
                    model=ScriptModel([content("ok")]),
                    tools=tools,
                    governed=True,
                    policy=AllowPolicy(),
                    scope=ToolScope(ToolScopeMode.NAMED, ["missing"]),
                )
            )

    def test_all_registered_snapshot_is_frozen(self):
        tools, tracked = registry("echo")
        agent = Agent(
            AgentOptions(
                model=ScriptModel([tool_call("late")]),
                tools=tools,
                governed=True,
                policy=AllowPolicy(),
                scope=ToolScope(ToolScopeMode.ALL_REGISTERED),
            )
        )
        late = RecordingTool("late")
        tools.register(late)
        self.assertEqual(agent.governed_tools, {"echo"})
        self.assertNotIn("late", agent.governed_tools)
        self.assertEqual(tracked["echo"].calls, [])

    def test_legacy_and_scope_conflict(self):
        tools, _ = registry("echo")
        with self.assertRaises(ValueError):
            Agent(
                AgentOptions(
                    model=ScriptModel([content("ok")]),
                    tools=tools,
                    governed=True,
                    policy=AllowPolicy(),
                    allowed_tools=["echo"],
                    scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
                )
            )

    def test_policy_conflict(self):
        with self.assertRaises(ValueError):
            Agent(
                AgentOptions(
                    model=ScriptModel([content("ok")]),
                    governed=True,
                    require_policy=True,
                    allow_no_policy=True,
                    scope=ToolScope(ToolScopeMode.NONE),
                )
            )

    def test_default_is_governed(self):
        with self.assertRaises(ValueError):
            Agent(AgentOptions(model=ScriptModel([content("ok")])))

    async def test_legacy_option_restores_permissive(self):
        agent = Agent(
            AgentOptions(model=ScriptModel([content("ok")]), legacy=True)
        )
        result = await agent.run(Session(id="s1"), "go")
        self.assertEqual(result.output, "ok")


if __name__ == "__main__":
    unittest.main()
