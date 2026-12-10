from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.tool import Registry

ROOT = Path(__file__).resolve().parents[3]
PROPOSAL = ROOT / "spec/proposals/portable-config"


def proposal(name: str) -> dict:
    return json.loads((PROPOSAL / name).read_text(encoding="utf-8"))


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


class DenyToolPolicy:
    async def authorize(self, action):
        return Decision(action.kind != "tool.invoke", "tool denied")


def content(text: str) -> Response:
    return Response(message=Message(role="assistant", content=text))


def tool_call(name: str) -> Response:
    return Response(
        message=Message(
            role="assistant",
            tool_calls=[ToolCall(id="c1", name=name, arguments={"value": "x"})],
        )
    )


def scope(config: dict) -> ToolScope:
    spec = config["agent"]["governance"]["toolScope"]
    if spec["mode"] == "none":
        return ToolScope(ToolScopeMode.NONE)
    if spec["mode"] == "named":
        return ToolScope(ToolScopeMode.NAMED, list(spec["names"]))
    return ToolScope(ToolScopeMode.ALL_REGISTERED)


def assemble(config, *, model, tools, policy, allow_no_policy=False):
    if config.get("apiVersion") != "praxo.config/v1" or not config.get("contractVersion"):
        raise ValueError("unsupported portable configuration")
    governance = config["agent"]["governance"]
    policy_spec = governance.get("policy")
    if policy_spec is None:
        raise ValueError("policy must be explicitly configured")
    options = AgentOptions(
        model=model,
        tools=tools,
        scope=scope(config),
        governed=True,
    )
    if policy_spec["mode"] == "none":
        if not allow_no_policy:
            raise ValueError("no-policy mode requires a host opt-in")
        options.allow_no_policy = True
    else:
        if policy is None:
            raise ValueError("required policy binding is not supplied")
        options.policy = policy
    limit = config["agent"].get("limits", {}).get("maxSteps")
    if limit is not None:
        if limit < 1:
            raise ValueError("maxSteps must be positive")
        options.max_steps = limit
    return Agent(options)


def registry(*names):
    tools = Registry()
    tracked = {}
    for name in names:
        tool = RecordingTool(name)
        tracked[name] = tool
        tools.register(tool)
    return tools, tracked


class PortableConfigReferenceTests(unittest.IsolatedAsyncioTestCase):
    async def test_named_allow_executes_declared_tool_once(self):
        tools, tracked = registry("catalog.lookup")
        agent = assemble(
            proposal("example.catalog-read.json"),
            model=ScriptModel([tool_call("catalog.lookup"), content("done")]),
            tools=tools,
            policy=AllowPolicy(),
        )
        result = await agent.run(Session(id="s"), "go")
        self.assertEqual(result.output, "done")
        self.assertEqual(len(tracked["catalog.lookup"].calls), 1)

    async def test_policy_denial_has_zero_tool_effects(self):
        tools, tracked = registry("catalog.lookup")
        agent = assemble(
            proposal("example.catalog-read.json"),
            model=ScriptModel([tool_call("catalog.lookup"), content("done")]),
            tools=tools,
            policy=DenyToolPolicy(),
        )
        with self.assertRaises(PolicyDeniedError):
            await agent.run(Session(id="s"), "go")
        self.assertEqual(tracked["catalog.lookup"].calls, [])

    async def test_all_registered_excludes_late_tool(self):
        tools, _ = registry("catalog.lookup")
        agent = assemble(
            proposal("valid/all-registered.json"),
            model=ScriptModel([tool_call("late"), content("done")]),
            tools=tools,
            policy=AllowPolicy(),
        )
        late = RecordingTool("late")
        tools.register(late)
        with self.assertRaisesRegex(ValueError, "tool late is not allowed"):
            await agent.run(Session(id="s"), "go")
        self.assertEqual(late.calls, [])

    def test_missing_policy_is_rejected(self):
        with self.assertRaises(ValueError):
            assemble(
                proposal("semantics/missing-policy.json"),
                model=ScriptModel([content("done")]),
                tools=Registry(),
                policy=AllowPolicy(),
            )

    async def test_no_policy_requires_host_opt_in(self):
        config = proposal("semantics/no-policy.json")
        with self.assertRaises(ValueError):
            assemble(
                config,
                model=ScriptModel([content("done")]),
                tools=Registry(),
                policy=None,
            )
        agent = assemble(
            config,
            model=ScriptModel([content("done")]),
            tools=Registry(),
            policy=None,
            allow_no_policy=True,
        )
        result = await agent.run(Session(id="s"), "go")
        self.assertEqual(result.output, "done")


if __name__ == "__main__":
    unittest.main()
