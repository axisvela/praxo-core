import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

from praxo.agent import Agent, AgentOptions, Session
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Request, Response, ToolCall
from praxo.policy import Action, Decision, FuncHook
from praxo.tool import Registry

from client import Client, Config
from fake_server import TOKEN, serve


class RemoteWriteTool:
    name = "fs.write"
    description = "Write a file in the remote workspace."
    parameters = {
        "type": "object",
        "required": ["path", "content"],
        "properties": {"path": {"type": "string"}, "content": {"type": "string"}},
    }

    def __init__(self, session):
        self.session = session

    async def invoke(self, args):
        entry = self.session.write(args["path"], args["content"].encode("utf-8"))
        return {"path": entry.path, "status": "written"}


class RemoteRunTool:
    name = "fs.execute"
    description = "Execute a command in the remote workspace."
    parameters = {
        "type": "object",
        "required": ["command"],
        "properties": {
            "command": {"type": "array", "items": {"type": "string"}},
        },
    }

    def __init__(self, session):
        self.session = session

    async def invoke(self, args):
        operation = self.session.run(args["command"])
        return {
            "exitCode": operation.exit_code,
            "stdout": operation.stdout,
            "stderr": operation.stderr,
        }


class ScriptedModel:
    def __init__(self):
        self.step = 0

    async def generate(self, request: Request) -> Response:
        self.step += 1
        if self.step == 1:
            return Response(message=Message(
                role="assistant",
                tool_calls=[ToolCall(
                    id="write-1", name="fs.write",
                    arguments={"path": "note.txt", "content": "hello"},
                )],
            ))
        if self.step == 2:
            return Response(message=Message(
                role="assistant",
                tool_calls=[ToolCall(
                    id="exec-1", name="fs.execute",
                    arguments={"command": ["echo", "ok"]},
                )],
            ))
        return Response(message=Message(role="assistant", content="done"))


def allow_remote(action: Action) -> Decision:
    if action.kind == "model.generate":
        return Decision(allowed=True)
    if action.kind == "tool.invoke":
        return Decision(allowed=action.tool_name in {"fs.write", "fs.execute"})
    return Decision(allowed=False, reason="unsupported action")


class RemoteAgentTests(unittest.IsolatedAsyncioTestCase):
    def setUp(self):
        self.server = serve()
        host, port = self.server.server_address[:2]
        self.endpoint = f"http://{host}:{port}"
        self.client = Client(self.endpoint, TOKEN)
        self.session = self.client.open(Config(
            endpoint=self.endpoint,
            session_mode="create",
            ttl=60,
            cleanup="destroy",
            files="read-write",
            execute=True,
            network="deny",
            command_timeout=30,
            max_output_bytes=1 << 20,
        ), "agent-session")

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def build_agent(self, policy=allow_remote):
        registry = Registry()
        registry.register(RemoteWriteTool(self.session))
        registry.register(RemoteRunTool(self.session))
        return Agent(AgentOptions(
            model=ScriptedModel(),
            tools=registry,
            policy=FuncHook(policy),
            require_policy=True,
            require_tool_scope=True,
            allowed_tools=["fs.write", "fs.execute"],
            max_steps=5,
        ))

    async def test_agent_writes_and_executes_remotely(self):
        agent = self.build_agent()
        result = await agent.run(Session(id="remote-run"), "write and run")
        self.assertEqual(result.output, "done")
        data, _ = self.session.read("note.txt")
        self.assertEqual(data, b"hello")

    async def test_agent_denied_write_has_no_remote_effect(self):
        def deny_write(action: Action) -> Decision:
            if action.kind == "model.generate":
                return Decision(allowed=True)
            return Decision(allowed=False, reason="write denied")

        agent = self.build_agent(deny_write)
        with self.assertRaises(PolicyDeniedError):
            await agent.run(Session(id="remote-denied"), "write")
        with self.assertRaises(Exception) as raised:
            self.session.read("note.txt")
        self.assertEqual(getattr(raised.exception, "code", ""), "NOT_FOUND")


if __name__ == "__main__":
    unittest.main()
