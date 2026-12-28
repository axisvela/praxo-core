from __future__ import annotations

import sys
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import contract04
from praxo.agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from praxo.errors import PolicyDeniedError, PolicyError
from praxo.hitl import INTERRUPT_EDIT, InterruptDecision
from praxo.middleware import Middleware
from praxo.model import Message, Request, Response, ToolCall
from praxo.policy import Decision, FuncHook
from praxo.tool import Registry


def malformed():
    invalid_error = RuntimeError("not a decision")
    invalid_error.allowed = True
    return [
        None, False, True, 1, "false", {}, [],
        *[Decision(value) for value in ("false", "true", 0, 1, None, {})],
        Decision(True, {}), invalid_error,
    ]


class Model:
    def __init__(self):
        self.calls = 0

    async def generate(self, request):
        self.calls += 1
        calls = [] if any(item.role == "tool" for item in request.messages) else [
            ToolCall("call", "echo", {"text": "original"})
        ]
        return Response(Message(role="assistant", content="done", tool_calls=calls))


class Tool:
    name = "echo"
    description = "echo"

    def __init__(self):
        self.effects = 0

    async def invoke(self, args):
        self.effects += 1
        return "ok"


def fixture(policy, **overrides):
    tool, model = Tool(), Model()
    tools = Registry()
    tools.register(tool)
    agent = Agent(AgentOptions(
        model=model, tools=tools, policy=policy,
        scope=ToolScope(ToolScopeMode.NAMED, ["echo"]), **overrides,
    ))
    return agent, tool, model


class PolicyDecisionTests(unittest.IsolatedAsyncioTestCase):
    async def test_malformed_decisions_prevent_model_and_tool_dispatch(self):
        for legacy in (False, True):
            for decision in malformed():
                for kind in ("model.generate", "tool.invoke"):
                    with self.subTest(legacy=legacy, decision=repr(decision), kind=kind):
                        hook = FuncHook(lambda action: decision if action.kind == kind else Decision(True))
                        agent, tool, model = fixture(hook, legacy=legacy)
                        with self.assertRaises(PolicyError):
                            await agent.run(Session("strict"), "go")
                        self.assertEqual(tool.effects, 0)
                        self.assertEqual(model.calls, 0 if kind == "model.generate" else 1)

    async def test_valid_results_and_exceptions_remain_distinct(self):
        agent, tool, _ = fixture(FuncHook(lambda action: Decision(False, "no")))
        with self.assertRaises(PolicyDeniedError):
            await agent.run(Session("denied"), "go")
        self.assertEqual(tool.effects, 0)
        failure = RuntimeError("policy unavailable")

        def fail(action):
            raise failure

        agent, tool, model = fixture(FuncHook(fail))
        with self.assertRaises(RuntimeError) as caught:
            await agent.run(Session("error"), "go")
        self.assertIs(caught.exception, failure)
        self.assertEqual(model.calls, 0)
        agent, tool, _ = fixture(FuncHook(lambda action: Decision(True)))
        self.assertEqual((await agent.run(Session("allowed"), "go")).output, "done")
        self.assertEqual(tool.effects, 1)

    async def test_structural_boolean_decision_remains_supported(self):
        agent, tool, _ = fixture(FuncHook(lambda action: SimpleNamespace(allowed=True)))
        await agent.run(Session("structural"), "go")
        self.assertEqual(tool.effects, 1)

    async def test_final_authorization_rejects_malformed_edit_decision(self):
        for edit in ("middleware", "hitl"):
            def mutate(item):
                item.call.arguments["text"] = "changed"

            async def interrupt(item):
                return InterruptDecision(action=INTERRUPT_EDIT, arguments={"text": "changed"})

            options = {"middleware": [Middleware(before_tool=mutate)]} if edit == "middleware" else {
                "interrupt_on": ["echo"], "on_interrupt_decision": interrupt,
            }
            agent, tool, _ = fixture(FuncHook(lambda action:
                Decision("false") if action.arguments.get("text") == "changed" else Decision(True)
            ), **options)
            with self.assertRaises(PolicyError):
                await agent.run(Session(edit), "go")
            self.assertEqual(tool.effects, 0)

    async def test_delegation_rejects_malformed_reservation_and_dispatch(self):
        for decision in malformed():
            for final in (False, True):
                with self.subTest(decision=repr(decision), final=final):
                    tool = Tool()
                    result = Decision(True)
                    root = contract04.new_root(Model(), [tool], ["echo"], ["echo"],
                        FuncHook(lambda action: result), contract04.Limits(1, 2, 1, 1))
                    pending = await root.prepare_tool("echo", {}) if final else None
                    result = decision
                    with self.assertRaises(PolicyError):
                        if final:
                            await pending.dispatch()
                        else:
                            await root.prepare_tool("echo", {})
                    self.assertEqual(tool.effects, 0)
                    result = Decision(True)
                    await (await root.prepare_tool("echo", {})).dispatch()
                    self.assertEqual(tool.effects, 1)

    async def test_direct_delegation_model_dispatch_validates_policy(self):
        for decision in malformed():
            with self.subTest(decision=repr(decision)):
                model = Model()
                result = decision
                root = contract04.new_root(model, [], [], [],
                    FuncHook(lambda action: result), contract04.Limits(1, 1, 0, 1))
                with self.assertRaises(PolicyError):
                    await root.prepare_model(Request(messages=[])).dispatch()
                self.assertEqual(model.calls, 0)
                result = Decision(True)
                await root.prepare_model(Request(messages=[])).dispatch()
                self.assertEqual(model.calls, 1)

    async def test_delegation_model_denial_and_session_binding(self):
        model = Model()
        root = contract04.new_root(model, [], [], [],
            FuncHook(lambda action: Decision(False)), contract04.Limits(1, 1, 0, 1))
        with self.assertRaises(contract04.DelegationPolicyDeniedError):
            await root.prepare_model(Request(messages=[])).dispatch()
        self.assertEqual(model.calls, 0)
        actions = []

        def policy(action):
            actions.append(action)
            return Decision(True)

        tool = Tool()
        root = contract04.new_root(Model(), [tool], ["echo"], ["echo"],
            FuncHook(policy), contract04.Limits(1, 2, 1, 1))
        result = await root.run(Session("session-bound"), "go")
        self.assertEqual(result.output, "done")
        self.assertTrue(actions)
        self.assertTrue(all(action.session_id == "session-bound" for action in actions))


if __name__ == "__main__":
    unittest.main()
