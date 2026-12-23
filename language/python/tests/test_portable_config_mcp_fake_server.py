from __future__ import annotations

import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.adapters.mcp import MCPClient, MCPServerConfig
from praxo.model import Message, Response
from praxo.portable_config import (
    Bindings,
    MCPServerBinding,
    PortableConfigError,
    load_with_report,
)

ROOT = Path(__file__).resolve().parents[3]
PROPOSAL = ROOT / "spec/proposals/portable-config"
SERVER = PROPOSAL / "fixtures/fake_mcp_server.py"
CONTRACT = PROPOSAL / "fixtures/mcp-fake-server-contract.json"
CONFIG = PROPOSAL / "valid/with-mcp-servers.json"


class ScriptModel:
    async def generate(self, request):
        return Response(message=Message(role="assistant", content="done"))


class AllowPolicy:
    async def authorize(self, action):
        from praxo.policy import Decision

        return Decision(True)


class RecordingTool:
    def __init__(self, name):
        self.name = name
        self.description = name

    async def invoke(self, arguments):
        return {"ok": True}


def shared_bindings(server_binding=None):
    def tool(name, binding):
        if name != "catalog.lookup":
            raise ValueError(f"unexpected tool {name}")
        return RecordingTool(name)

    return Bindings(
        model=lambda adapter, name: ScriptModel(),
        tool=tool,
        policy=lambda binding: AllowPolicy(),
        capabilities=frozenset({"final-tool-reauthorization"}),
        mcp_servers=(
            {}
            if server_binding is None
            else {"calendar.remote.v1": server_binding}
        ),
    )


class PortableConfigMCPServerContractTests(unittest.IsolatedAsyncioTestCase):
    async def test_shared_fake_server_handshake_list_call_and_binding(self):
        contract = json.loads(CONTRACT.read_text(encoding="utf-8"))
        client = MCPClient(
            MCPServerConfig(
                command=sys.executable,
                args=["-u", str(SERVER), "--mode", "contract"],
            ),
            timeout=5.0,
        )
        async with client:
            self.assertEqual(client.protocol_version, "2024-11-05")
            self.assertEqual(client.server_info["name"], contract["serverInfo"]["name"])
            tools = await client.list_tools()
            self.assertEqual([tool.name for tool in tools], contract["tools"])
            effects = 0
            for call in contract["calls"]:
                result = await client.call_tool(call["tool"], call["arguments"])
                self.assertEqual(result, call["result"])
                effects += 1
            self.assertEqual(effects, 2)
            binding = MCPServerBinding(
                id="calendar.calendar-read.v1",
                binding="calendar.remote.v1",
                capabilities=frozenset({"tools.list", "tools.call"}),
                value=client,
            )
            _, report = load_with_report(
                CONFIG.read_bytes(), bindings=shared_bindings(binding)
            )
            self.assertEqual(report.mcp_servers, ["calendar.calendar-read.v1"])
            self.assertEqual(report.skipped_mcp_servers, [])
        self.assertIsNotNone(client.transport.process)
        self.assertIsNotNone(client.transport.process.returncode)

    async def test_missing_required_binding_rejects_before_mcp_effect(self):
        with self.assertRaises(PortableConfigError) as raised:
            load_with_report(CONFIG.read_bytes(), bindings=shared_bindings())
        self.assertIn(
            ("binding", "CONFIG_BINDING_UNRESOLVED"),
            {(item.stage, item.code) for item in raised.exception.diagnostics},
        )

    async def test_capability_mismatch_rejects_required_binding(self):
        binding = MCPServerBinding(
            id="calendar.calendar-read.v1",
            binding="calendar.remote.v1",
            capabilities=frozenset({"tools.list"}),
        )
        with self.assertRaises(PortableConfigError) as raised:
            load_with_report(CONFIG.read_bytes(), bindings=shared_bindings(binding))
        self.assertIn(
            "CONFIG_BINDING_UNRESOLVED",
            {item.code for item in raised.exception.diagnostics},
        )


if __name__ == "__main__":
    unittest.main()
