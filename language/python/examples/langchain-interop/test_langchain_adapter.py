import asyncio
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from langchain_adapter import LangChainChatAdapter, from_chat_response, to_chat_payload, tools_for_chat
from praxo.agent import Agent, AgentOptions, Session
from praxo.model import ROLE_ASSISTANT, ROLE_TOOL, ROLE_USER, Message, Request
from praxo.policy import Decision, FuncHook
from praxo.tool import FuncTool, Registry


def run(coro):
    return asyncio.run(coro)


class AIMessage:
    def __init__(self, content="", tool_calls=None):
        self.content = content
        self.tool_calls = tool_calls or []


class FakeToolCall:
    def __init__(self, name, args, call_id):
        self.name = name
        self.args = args
        self.id = call_id


def build_agent(chat, effects):
    tools = Registry()
    tools.register(FuncTool("lookup", "Read a ticket.", lambda args: effects.append(args) or {"ticket": args["id"]}))
    tools.register(FuncTool("close_ticket", "Forbidden effect.", lambda args: effects.append(args)))

    def policy(action):
        allowed = action.kind == "model.generate" or (
            action.kind == "tool.invoke" and action.tool_name == "lookup"
        )
        return Decision(allowed, "read-only interop example")

    options = AgentOptions(
        model=LangChainChatAdapter(chat),
        tools=tools,
        policy=FuncHook(policy),
        allowed_tools=["lookup", "close_ticket"],
        max_steps=4,
        system_prompt="Use lookup, never close.",
    )
    return Agent(options)


class LangChainInteropTests(unittest.TestCase):
    def test_agent_runs_tool_then_answers(self):
        effects = []
        calls = {"count": 0}

        def chat(payload):
            calls["count"] += 1
            if calls["count"] == 1:
                self.assertEqual({tool["name"] for tool in payload["tools"]}, {"lookup", "close_ticket"})
                return AIMessage(tool_calls=[{"id": "c1", "name": "lookup", "args": {"id": "ticket-1"}}])
            self.assertEqual(payload["messages"][-1]["role"], ROLE_TOOL)
            return AIMessage(content="Ticket read; review draft ready.")

        result = run(build_agent(chat, effects).run(Session(id="interop"), "read ticket-1"))
        self.assertIn("review draft", result.output)
        self.assertEqual(effects, [{"id": "ticket-1"}])

    def test_policy_still_denies_forbidden_tool(self):
        effects = []

        def chat(payload):
            return AIMessage(tool_calls=[{"id": "c1", "name": "close_ticket", "args": {"id": "ticket-1"}}])

        with self.assertRaises(Exception):
            run(build_agent(chat, effects).run(Session(id="interop"), "close ticket-1"))
        self.assertEqual(effects, [])

    def test_request_and_response_shapes(self):
        registry = Registry()
        registry.register(FuncTool("lookup", "Read.", lambda _args: {}))
        request = Request(
            messages=[Message(role=ROLE_USER, content="hi")],
            tools=registry.specs(),
            tool_choice="auto",
        )
        payload = to_chat_payload(request)
        self.assertEqual(payload["messages"][0], {
            "role": ROLE_USER,
            "content": "hi",
            "tool_calls": [],
            "tool_call_id": None,
        })
        self.assertEqual(payload["tools"], [{"name": "lookup", "description": "Read.", "parameters": {}}])
        self.assertEqual(tools_for_chat(registry), payload["tools"])

        response = from_chat_response(AIMessage(
            content=[{"text": "done"}],
            tool_calls=[FakeToolCall("lookup", '{"id": "ticket-2"}', "c2")],
        ))
        self.assertEqual(response.message.role, ROLE_ASSISTANT)
        self.assertEqual(response.message.content, "done")
        self.assertEqual(response.message.tool_calls[0].arguments, {"id": "ticket-2"})

    def test_async_chat_is_supported(self):
        async def chat(_payload):
            return {"content": "async answer", "tool_calls": []}

        response = run(LangChainChatAdapter(chat).generate(Request()))
        self.assertEqual(response.message.content, "async answer")


if __name__ == "__main__":
    unittest.main()
