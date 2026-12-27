from __future__ import annotations

import asyncio
import json
import sys
import unittest
from pathlib import Path

from praxo.contract04 import Bindings as CandidateBindings, MCPBindingAbsent, MCPPlan, load as load_candidate
from praxo.adapters.mcp import MCPClient, MCPServerConfig
from praxo.adapters.mcp_http import StreamableHTTPConfig, StreamableHTTPTransport
from praxo.agent import Session
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import Bindings, ExtensionPlan, MCPServerBinding, PortableConfigError
from tests.candidate_support import PROPOSAL

FIXTURES = PROPOSAL / "fixtures"
STDIO_SERVER = FIXTURES / "fake_mcp_server.py"
HTTP_SERVER = FIXTURES / "fake_mcp_http_server.py"


class EchoModel:
    def __init__(self):
        self.calls = 0

    async def generate(self, request):
        self.calls += 1
        for message in request.messages:
            if message.role == "tool":
                return Response(message=Message(role="assistant", content=message.content))
        return Response(message=Message(role="assistant", tool_calls=[
            ToolCall(id="call-echo", name="echo", arguments={"text": "hello"}),
        ]))


class GatePolicy:
    def __init__(self, allow):
        self.allow = allow

    async def authorize(self, action):
        return Decision(action.kind != "tool.invoke" or self.allow)


class RemoteEchoTool:
    name = "echo"
    description = "echo through candidate-bound MCP"

    def __init__(self, client_box):
        self.client_box = client_box

    async def invoke(self, arguments):
        return await self.client_box["client"].call_tool("echo", arguments, timeout=5.0)


class FailingExtensionInstaller:
    def plan(self, identifier, config):
        return ExtensionPlan(identifier, "1.0.0", "sha256:fixture")

    def verify(self, plan):
        return True

    def install(self, plan):
        return plan.id

    def activate(self, installed):
        raise RuntimeError("extension activation failed")

    def cleanup(self, installed):
        return None


def candidate_definition(*, extension=False):
    return json.dumps({
        "apiVersion": "praxo.config/v1",
        "contractVersion": "0.4.0",
        "agent": {
            "model": {"adapter": "fixture", "model": "fixture"},
            "governance": {
                "policy": {"mode": "required", "binding": "policy.fixture.v1"},
                "toolScope": {"mode": "named", "names": ["echo"]},
            },
            "tools": [{"name": "echo", "binding": "tool.echo.v1"}],
            "requirements": ["final-tool-reauthorization"],
        },
        "mcpServers": [{
            "id": "catalog.v1", "transport": "host-bound",
            "binding": "mcp.echo.v1", "capabilities": ["tools.list", "tools.call"],
        }],
        **({"extensions": [{"id": "example.failure.v1", "required": True}]} if extension else {}),
    }).encode()


class CandidateMCPLifecycleTests(unittest.IsolatedAsyncioTestCase):
    async def start_server(self, mode):
        box = {"process": None}
        if mode == "stdio":
            return box, lambda: MCPServerConfig(command=sys.executable, args=["-u", str(STDIO_SERVER), "--mode", "contract"])

        process = await asyncio.create_subprocess_exec(
            sys.executable, "-u", str(HTTP_SERVER), "--port", "0", "--exit-on-delete",
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL,
        )
        box["process"] = process

        async def cleanup_if_needed():
            if process.returncode is None:
                process.kill()
                await asyncio.wait_for(process.wait(), timeout=5)

        self.addAsyncCleanup(cleanup_if_needed)
        line = await asyncio.wait_for(process.stdout.readline(), timeout=5)
        endpoint = json.loads(line.decode("utf-8"))["url"]
        return box, lambda: StreamableHTTPTransport(StreamableHTTPConfig(endpoint, timeout=5.0))

    async def run_mode(self, mode, allow):
        box, make_transport = await self.start_server(mode)
        clients = []
        box["client"] = None

        async def open_transport():
            client = MCPClient(transport=make_transport(), timeout=5.0) if mode == "http" else MCPClient(make_transport(), timeout=5.0)
            try:
                await client.connect()
            except BaseException:
                await client.close()
                raise
            clients.append(client)
            box["client"] = client
            return client

        def planner(identifier, binding):
            if identifier != "catalog.v1" or binding != "mcp.echo.v1":
                raise MCPBindingAbsent()
            return MCPPlan(MCPServerBinding(identifier, binding, frozenset({"tools.list", "tools.call"})), open_transport)

        model = EchoModel()
        def resolve_tool(name, binding):
            if name != "echo" or binding != "tool.echo.v1":
                raise ValueError("tool not bound")
            return RemoteEchoTool(box)

        base = Bindings(
            model=lambda adapter, name: model,
            tool=resolve_tool,
            policy=lambda binding: GatePolicy(allow),
            capabilities=frozenset({"final-tool-reauthorization"}),
        )
        created, report = await load_candidate(candidate_definition(), bindings=CandidateBindings(base, planner))
        try:
            if allow:
                result = await created.run(Session(f"{mode}-allow"), "echo hello")
                self.assertIn("hello", result.output)
            else:
                with self.assertRaises(PolicyDeniedError):
                    await created.run(Session(f"{mode}-deny"), "echo hello")
        finally:
            results = await asyncio.gather(*(report.release(timeout=5) for _ in range(8)))
        self.assertTrue(all(result == [] for result in results))
        self.assertEqual(len(clients), 1)
        self.assertFalse(clients[0].connected)
        if mode == "stdio":
            process = clients[0].transport.process
            self.assertIsNotNone(process.returncode)
        else:
            process = box["process"]
            await asyncio.wait_for(process.wait(), timeout=5)
            self.assertEqual(process.returncode, 0)

    async def test_stdio_and_http_allow_deny_and_bounded_release(self):
        for mode in ("stdio", "http"):
            for allow in (True, False):
                with self.subTest(mode=mode, allow=allow):
                    await self.run_mode(mode, allow)

    async def test_later_extension_failure_closes_real_transports(self):
        for mode in ("stdio", "http"):
            with self.subTest(mode=mode):
                box, make_transport = await self.start_server(mode)
                clients = []

                async def open_transport():
                    client = MCPClient(transport=make_transport(), timeout=5.0) if mode == "http" else MCPClient(make_transport(), timeout=5.0)
                    await client.connect()
                    clients.append(client)
                    return client

                planner = lambda identifier, binding: MCPPlan(
                    MCPServerBinding(identifier, binding, frozenset({"tools.list", "tools.call"})), open_transport
                )
                base = Bindings(
                    model=lambda adapter, name: EchoModel(),
                    tool=lambda name, binding: RemoteEchoTool(box),
                    policy=lambda binding: GatePolicy(True),
                    capabilities=frozenset({"final-tool-reauthorization"}),
                    extension_installer=FailingExtensionInstaller(),
                )
                with self.assertRaises(PortableConfigError) as raised:
                    await load_candidate(candidate_definition(extension=True), bindings=CandidateBindings(base, planner))
                self.assertEqual(raised.exception.diagnostics[0].code, "CONFIG_EXTENSION_UNRESOLVED")
                self.assertEqual(len(clients), 1)
                self.assertFalse(clients[0].connected)
                if mode == "stdio":
                    self.assertIsNotNone(clients[0].transport.process.returncode)
                else:
                    await asyncio.wait_for(box["process"].wait(), timeout=5)
                    self.assertEqual(box["process"].returncode, 0)


if __name__ == "__main__":
    unittest.main()
