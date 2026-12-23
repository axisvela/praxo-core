from __future__ import annotations

import asyncio
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo.adapters.mcp import MCPClient, MCPServerConfig
from praxo.adapters.mcp_http import StreamableHTTPConfig, StreamableHTTPTransport
from praxo.errors import MCPTimeoutError, MCPToolError

ROOT = Path(__file__).resolve().parents[3]
FIXTURES = ROOT / "spec/proposals/portable-config/fixtures"
STDIO_SERVER = FIXTURES / "fake_mcp_server.py"
HTTP_SERVER = FIXTURES / "fake_mcp_http_server.py"
CONTRACT = FIXTURES / "mcp-fake-server-contract.json"


class SharedTransportContractTests(unittest.IsolatedAsyncioTestCase):
    async def test_stdio_timeout_sends_cancellation_and_cleans_process(self):
        contract = json.loads(CONTRACT.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "stdio.jsonl"
            config = MCPServerConfig(
                command=sys.executable,
                args=["-u", str(STDIO_SERVER), "--mode", "slow"],
                env={"PRAXO_FAKE_MCP_LOG": str(log)},
            )
            client = MCPClient(config, timeout=5.0)
            async with client:
                self.assertTrue(client.connected)
                with self.assertRaises(MCPTimeoutError):
                    await client.call_tool("slow", {}, timeout=0.05)
                for _ in range(100):
                    if log.exists() and "notifications/cancelled" in log.read_text(
                        encoding="utf-8"
                    ):
                        break
                    await asyncio.sleep(0.01)
            self.assertIsNotNone(client.transport.process)
            self.assertIsNotNone(client.transport.process.returncode)
            entries = [
                json.loads(line)
                for line in log.read_text(encoding="utf-8").splitlines()
                if line.strip()
            ]
            methods = [entry["method"] for entry in entries]
            self.assertEqual(methods[:2], ["initialize", "notifications/initialized"])
            self.assertIn("tools/call", methods)
            cancelled = [
                entry
                for entry in entries
                if entry["method"] == "notifications/cancelled"
            ]
            self.assertEqual(len(cancelled), 1)
            self.assertEqual(cancelled[0]["params"]["reason"], "timeout")
            self.assertIn(contract["tools"][0], ["add", "echo", "fail", "multi"])

    async def test_shared_http_server_handshake_list_call_binding_and_close(self):
        contract = json.loads(CONTRACT.read_text(encoding="utf-8"))
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "http.jsonl"
            env = dict(os.environ)
            env["PRAXO_FAKE_MCP_LOG"] = str(log)
            process = await asyncio.create_subprocess_exec(
                sys.executable,
                "-u",
                str(HTTP_SERVER),
                "--port",
                "0",
                "--exit-on-delete",
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
                env=env,
            )
            try:
                line = await asyncio.wait_for(
                    process.stdout.readline(), timeout=5.0
                )
                url = json.loads(line.decode("utf-8"))["url"]
                transport = StreamableHTTPTransport(
                    StreamableHTTPConfig(url, timeout=5.0)
                )
                client = MCPClient(
                    transport=transport,
                    timeout=5.0,
                    protocol_version="2025-03-26",
                )
                async with client:
                    self.assertEqual(client.protocol_version, "2025-03-26")
                    self.assertEqual(transport.session_id, "sess-http-1")
                    tools = await client.list_tools()
                    self.assertEqual([tool.name for tool in tools], contract["tools"])
                    for call in contract["calls"]:
                        self.assertEqual(
                            await client.call_tool(call["tool"], call["arguments"]),
                            call["result"],
                        )
                    with self.assertRaises(MCPToolError):
                        await client.call_tool(contract["errorTool"], {})
                returncode = await asyncio.wait_for(process.wait(), timeout=5.0)
                self.assertEqual(returncode, 0)
                entries = [
                    json.loads(item)
                    for item in log.read_text(encoding="utf-8").splitlines()
                    if item.strip()
                ]
                methods = [entry["method"] for entry in entries]
                self.assertIn("initialize", methods)
                self.assertIn("tools/list", methods)
                self.assertIn("tools/call", methods)
                self.assertIn("DELETE", methods)
            finally:
                if process.returncode is None:
                    process.terminate()
                    await process.wait()


if __name__ == "__main__":
    unittest.main()
