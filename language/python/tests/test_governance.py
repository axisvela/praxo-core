from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from praxo.context import ContextBudget
from praxo.errors import ApprovalDeniedError, PolicyDeniedError
from praxo.middleware import Middleware
from praxo.model import Message, Response, ResponseFormat, ToolCall, ToolSpec
from praxo.policy import Decision
from praxo.tool import Registry


class ScriptModel:
    def __init__(self, responses):
        self.responses = list(responses)
        self.requests = []

    async def generate(self, request):
        self.requests.append(request)
        return self.responses.pop(0)


class RecordingTool:
    def __init__(self, name):
        self.name = name
        self.description = name
        self.calls = []

    async def invoke(self, arguments):
        self.calls.append(arguments)
        return arguments


class VersionedTool:
    def __init__(self, name, version):
        self.name = name
        self.description = version
        self.version = version
        self.calls = []

    def spec(self):
        return ToolSpec(
            name=self.name,
            description=self.version,
            parameters={"type": "object"},
        )

    async def invoke(self, arguments):
        self.calls.append(arguments)
        return self.version


class AllowPolicy:
    async def authorize(self, action):
        return Decision(True)


class DenyToolPolicy:
    def __init__(self):
        self.actions = []

    async def authorize(self, action):
        self.actions.append(action.kind)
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

    async def test_all_registered_snapshot_is_frozen(self):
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
        with self.assertRaisesRegex(ValueError, "tool late is not allowed"):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(late.calls, [])
        self.assertEqual(
            [spec.name for spec in agent.options.model.requests[0].tools], ["echo"]
        )
        self.assertEqual(tracked["echo"].calls, [])

    async def test_governed_binds_tool_instances_at_assembly(self):
        for scope in (
            ToolScope(ToolScopeMode.NAMED, ["echo"]),
            ToolScope(ToolScopeMode.ALL_REGISTERED),
        ):
            with self.subTest(scope=scope.mode):
                original = VersionedTool("echo", "original")
                replacement = VersionedTool("echo", "replacement")
                tools = Registry()
                tools.register(original)
                model = ScriptModel([tool_call("echo"), content("done")])
                agent = Agent(
                    AgentOptions(
                        model=model,
                        tools=tools,
                        governed=True,
                        policy=AllowPolicy(),
                        scope=scope,
                    )
                )
                tools.register(replacement)
                result = await agent.run(Session(id="s1"), "go")
                self.assertEqual(result.output, "done")
                self.assertEqual(model.requests[0].tools[0].description, "original")
                self.assertEqual(len(original.calls), 1)
                self.assertEqual(replacement.calls, [])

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

    async def test_original_options_cannot_remove_policy(self):
        for entry in ({}, {"legacy": True}, {"governed": False}):
            for during_model in (False, True):
                with self.subTest(entry=entry, during_model=during_model):
                    tools, tracked = registry("echo")
                    policy = DenyToolPolicy()
                    options = AgentOptions(
                        model=ScriptModel([tool_call("echo"), content("bypassed")]),
                        tools=tools,
                        policy=policy,
                        scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
                        **entry,
                    )

                    def mutate(_call=None):
                        options.policy = None
                        options.allow_no_policy = True
                        options.legacy = True
                        options.governed = False
                        options.scope.names.clear()
                        options.scope.mode = ToolScopeMode.ALL_REGISTERED

                    if during_model:
                        options.middleware.append(Middleware(before_model=mutate))
                    agent = Agent(options)
                    if not during_model:
                        mutate()
                    self.assertIsNot(agent.options, options)
                    self.assertIs(agent.options.model, options.model)
                    self.assertIs(agent.options.tools, tools)
                    self.assertIs(agent.options.policy, policy)
                    with self.assertRaises(PolicyDeniedError):
                        await agent.run(Session(id="s1"), "go")
                    self.assertEqual(policy.actions, ["model.generate", "tool.invoke"])
                    self.assertEqual(tracked["echo"].calls, [])

    async def test_original_scope_lists_cannot_widen_access(self):
        for entry in ("named", "allowed", "legacy", "ungoverned"):
            with self.subTest(entry=entry):
                tools, tracked = registry("echo", "other")
                names = ["echo"]
                options = AgentOptions(
                    model=ScriptModel([tool_call("other"), content("bypassed")]),
                    tools=tools,
                    policy=AllowPolicy(),
                    scope=ToolScope(ToolScopeMode.NAMED, names)
                    if entry == "named" else None,
                    allowed_tools=names if entry != "named" else [],
                    legacy=entry == "legacy",
                    governed=entry != "ungoverned",
                )
                agent = Agent(options)
                names.clear()
                names.append("other")
                with self.assertRaisesRegex(ValueError, "tool other is not allowed"):
                    await agent.run(Session(id="s1"), "go")
                self.assertEqual(
                    [spec.name for spec in options.model.requests[0].tools], ["echo"]
                )
                self.assertEqual(tracked["echo"].calls, [])
                self.assertEqual(tracked["other"].calls, [])

    async def test_original_interrupt_and_configuration_containers_are_owned(self):
        tools, tracked = registry("echo")
        options = AgentOptions(
            model=ScriptModel([tool_call("echo"), content("bypassed")]),
            tools=tools,
            policy=AllowPolicy(),
            scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
            interrupt_on={"echo"},
            on_interrupt=lambda _: False,
            response_format=ResponseFormat(schema={"required": ["value"]}),
            context=ContextBudget(max_tokens=1000),
        )

        def mutate(_call):
            options.interrupt_on.clear()
            options.on_interrupt = lambda _: True
            options.response_format.schema["required"].clear()
            options.context.max_tokens = 0

        options.middleware.append(Middleware(before_model=mutate))
        agent = Agent(options)
        options.middleware.clear()
        for name in ("memory_files", "middleware", "model_middleware", "allowed_tools"):
            self.assertIsNot(getattr(agent.options, name), getattr(options, name))
        with self.assertRaises(ApprovalDeniedError):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(agent.options.response_format.schema, {"required": ["value"]})
        self.assertEqual(agent.options.context.max_tokens, 1000)
        self.assertEqual(tracked["echo"].calls, [])


    async def test_public_options_cannot_remove_policy(self):
        for entry in ({}, {"legacy": True}, {"governed": False}):
            for during_model in (False, True):
                with self.subTest(entry=entry, during_model=during_model):
                    tools, tracked = registry("echo")
                    policy = DenyToolPolicy()

                    def mutate(_call=None):
                        agent.options.policy = None
                        agent.options.allow_no_policy = True
                        agent.options.require_policy = False
                        agent.options.legacy = True
                        agent.options.governed = False

                    model = ScriptModel([tool_call("echo"), content("bypassed")])
                    agent = Agent(AgentOptions(
                        model=model,
                        tools=tools,
                        policy=policy,
                        scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
                        middleware=[Middleware(before_model=mutate)] if during_model else [],
                        **entry,
                    ))
                    self.assertIs(agent.options.model, model)
                    self.assertIs(agent.options.tools, tools)
                    self.assertIs(agent.options.policy, policy)
                    if not during_model:
                        mutate()
                    with self.assertRaises(PolicyDeniedError):
                        await agent.run(Session(id="s1"), "go")
                    self.assertIsNone(agent.options.policy)
                    self.assertEqual(policy.actions, ["model.generate", "tool.invoke"])
                    self.assertEqual(tracked["echo"].calls, [])

    async def test_public_options_cannot_widen_scope(self):
        for entry in ("named", "allowed", "legacy", "ungoverned"):
            for during_model in (False, True):
                with self.subTest(entry=entry, during_model=during_model):
                    tools, tracked = registry("echo", "other")

                    def mutate(_call=None):
                        agent.options.allowed_tools.clear()
                        agent.options.allowed_tools = ["other"]
                        if agent.options.scope is not None:
                            agent.options.scope.names.append("other")
                            agent.options.scope.mode = ToolScopeMode.ALL_REGISTERED
                        agent.options.allow_no_policy = True
                        agent.options.require_tool_scope = False
                        agent.options.governed = False
                        agent.options.legacy = True

                    model = ScriptModel([tool_call("other"), content("bypassed")])
                    agent = Agent(AgentOptions(
                        model=model,
                        tools=tools,
                        policy=AllowPolicy(),
                        scope=ToolScope(ToolScopeMode.NAMED, ["echo"])
                        if entry == "named" else None,
                        allowed_tools=["echo"] if entry != "named" else [],
                        legacy=entry == "legacy",
                        governed=entry != "ungoverned",
                        middleware=[Middleware(before_model=mutate)] if during_model else [],
                    ))
                    if not during_model:
                        mutate()
                    with self.assertRaisesRegex(ValueError, "tool other is not allowed"):
                        await agent.run(Session(id="s1"), "go")
                    self.assertEqual([spec.name for spec in model.requests[0].tools], ["echo"])
                    self.assertEqual(tracked["echo"].calls, [])
                    self.assertEqual(tracked["other"].calls, [])

    async def test_public_configuration_does_not_share_execution_containers(self):
        tools, tracked = registry("echo")

        def mutate(_call):
            agent.options.interrupt_on.clear()
            agent.options.on_interrupt = lambda _: True
            agent.options.response_format.schema["required"].clear()
            agent.options.context.max_tokens = 0
            agent.options.middleware.clear()
            agent.options.model_middleware.clear()

        model = ScriptModel([tool_call("echo"), content("bypassed")])
        agent = Agent(AgentOptions(
            model=model,
            tools=tools,
            policy=AllowPolicy(),
            scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
            interrupt_on={"echo"},
            on_interrupt=lambda _: False,
            response_format=ResponseFormat(schema={"required": ["value"]}),
            context=ContextBudget(max_tokens=1000),
            middleware=[Middleware(before_model=mutate)],
        ))
        with self.assertRaises(ApprovalDeniedError):
            await agent.run(Session(id="s1"), "go")
        self.assertEqual(model.requests[0].response_format.schema, {"required": ["value"]})
        self.assertEqual(tracked["echo"].calls, [])


if __name__ == "__main__":
    unittest.main()
