import asyncio
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from langchain_core.language_models.chat_models import BaseChatModel
from langchain_core.messages import AIMessage, HumanMessage, SystemMessage, ToolMessage
from langchain_core.outputs import ChatGeneration, ChatResult
from pydantic import Field

from langchain_model import LangChainModel, from_ai_message, to_langchain_messages, to_langchain_tools
from praxo.agent import Agent, AgentOptions, Session
from praxo.model import ROLE_ASSISTANT, ROLE_SYSTEM, ROLE_TOOL, ROLE_USER, Message, Request
from praxo.policy import Decision, FuncHook
from praxo.tool import FuncTool, Registry


def run(coro):
    return asyncio.run(coro)


class FakeChatModel(BaseChatModel):
    responses: list
    seen: list = Field(default_factory=list)
    bound_tools: list = Field(default_factory=list)

    @property
    def _llm_type(self) -> str:
        return "fake-langchain-model"

    def bind_tools(self, tools, tool_choice=None, **kwargs):
        self.bound_tools = list(tools)
        return self

    def _generate(self, messages, stop=None, run_manager=None, **kwargs):
        self.seen.append(list(messages))
        return ChatResult(generations=[ChatGeneration(message=self.responses.pop(0))])


def build_agent(model, effects):
    tools = Registry()
    tools.register(FuncTool("lookup", "Read a ticket.", lambda args: effects.append(args) or {"ticket": args["id"]}))
    tools.register(FuncTool("close_ticket", "Forbidden effect.", lambda args: effects.append(args)))

    def policy(action):
        allowed = action.kind == "model.generate" or (
            action.kind == "tool.invoke" and action.tool_name == "lookup"
        )
        return Decision(allowed, "read-only LangChain example")

    return Agent(AgentOptions(
        model=model,
        tools=tools,
        policy=FuncHook(policy),
        allowed_tools=["lookup", "close_ticket"],
        max_steps=4,
        system_prompt="Use lookup, never close.",
    ))


class LangChainModelTests(unittest.TestCase):
    def test_agent_round_trip_with_real_message_classes(self):
        effects = []
        fake = FakeChatModel(responses=[
            AIMessage(content="", tool_calls=[{"name": "lookup", "args": {"id": "ticket-1"}, "id": "c1"}]),
            AIMessage(content="Ticket read; review draft ready."),
        ])
        result = run(build_agent(LangChainModel(fake), effects).run(Session(id="lc"), "read ticket-1"))
        self.assertIn("review draft", result.output)
        self.assertEqual(effects, [{"id": "ticket-1"}])
        self.assertEqual({tool["name"] for tool in fake.bound_tools}, {"lookup", "close_ticket"})
        first, second = fake.seen
        self.assertIsInstance(first[0], SystemMessage)
        self.assertIsInstance(first[1], HumanMessage)
        self.assertIsInstance(second[-1], ToolMessage)
        self.assertEqual(second[-1].tool_call_id, "c1")

    def test_policy_denies_forbidden_tool(self):
        effects = []
        fake = FakeChatModel(responses=[
            AIMessage(content="", tool_calls=[{"name": "close_ticket", "args": {"id": "ticket-1"}, "id": "c1"}]),
        ])
        with self.assertRaises(Exception):
            run(build_agent(LangChainModel(fake), effects).run(Session(id="lc"), "close ticket-1"))
        self.assertEqual(effects, [])

    def test_message_and_response_conversion(self):
        registry = Registry()
        registry.register(FuncTool("lookup", "Read.", lambda _args: {}))
        request = Request(messages=[
            Message(role=ROLE_SYSTEM, content="system"),
            Message(role=ROLE_USER, content="hello"),
            Message(role=ROLE_ASSISTANT, content="", tool_calls=[]),
            Message(role=ROLE_TOOL, content="result", tool_id="c9"),
        ], tools=registry.specs())
        converted = to_langchain_messages(request)
        self.assertIsInstance(converted[0], SystemMessage)
        self.assertIsInstance(converted[1], HumanMessage)
        self.assertIsInstance(converted[3], ToolMessage)
        self.assertEqual(converted[3].tool_call_id, "c9")
        self.assertEqual(to_langchain_tools(registry.specs())[0]["name"], "lookup")

        response = from_ai_message(AIMessage(
            content=[{"type": "text", "text": "done"}],
            tool_calls=[{"name": "lookup", "args": {"id": "ticket-2"}, "id": "c2"}],
            usage_metadata={"input_tokens": 3, "output_tokens": 4, "total_tokens": 7},
        ))
        self.assertEqual(response.message.role, ROLE_ASSISTANT)
        self.assertEqual(response.message.content, "done")
        self.assertEqual(response.message.tool_calls[0].arguments, {"id": "ticket-2"})
        self.assertEqual((response.usage.input_tokens, response.usage.output_tokens), (3, 4))

    def test_unsupported_role_fails_closed(self):
        with self.assertRaises(ValueError):
            to_langchain_messages(Request(messages=[Message(role="unknown", content="x")]))


if __name__ == "__main__":
    unittest.main()
