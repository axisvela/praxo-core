from __future__ import annotations

import json
import unittest

from praxo._candidate_host import CONSUMER_OWNER, build_host
from praxo._delegation_candidate import DelegationCandidateError, parse_limits
from praxo._portable_candidate import CandidateBindings
from praxo.agent import Session
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import Bindings


class ReadModel:
    def __init__(self):
        self.calls = 0

    async def generate(self, request):
        self.calls += 1
        for message in request.messages:
            if message.role == "tool":
                return Response(message=Message(role="assistant", content="done"))
        return Response(message=Message(role="assistant", tool_calls=[
            ToolCall(id="h1", name="read", arguments={}),
        ]))


class CountTool:
    def __init__(self, name):
        self.name = name
        self.description = name
        self.effects = 0

    async def invoke(self, arguments):
        self.effects += 1
        return "ok"


class ReadOnlyPolicy:
    async def authorize(self, action):
        if action.kind == "tool.invoke" and action.tool_name != "read":
            return Decision(False, "read only")
        return Decision(True)


def config_bytes() -> bytes:
    return json.dumps({
        "apiVersion": "praxo.config/v1",
        "contractVersion": "0.4.0",
        "agent": {
            "model": {"adapter": "fixture", "model": "fixture"},
            "governance": {
                "policy": {"mode": "required", "binding": "policy.read.v1"},
                "toolScope": {"mode": "named", "names": ["read"]},
            },
            "tools": [{"name": "read", "binding": "tool.read.v1"}],
            "requirements": ["final-tool-reauthorization"],
        },
    }).encode()


class PraxoCoreCandidateHostTests(unittest.IsolatedAsyncioTestCase):
    async def test_first_party_host_owns_config_and_governed_delegation(self):
        source = ReadModel()
        read_tool, write_tool = CountTool("read"), CountTool("write")

        def strict_tool_factory(name, binding):
            if name != "read" or binding != "tool.read.v1":
                raise ValueError("not bound")
            return read_tool

        base = Bindings(
            model=lambda adapter, name: source,
            tool=strict_tool_factory,
            policy=lambda binding: ReadOnlyPolicy(),
            capabilities=frozenset({"final-tool-reauthorization"}),
        )
        limits = parse_limits({"childRuns": 2, "modelCalls": 20, "toolCalls": 2, "maxDepth": 2})
        host = await build_host(
            config_bytes(), bindings=CandidateBindings(base), limits=limits,
            delegable=["read"], ceiling=["read"], workers=2, capacity=8,
        )
        try:
            self.assertEqual(CONSUMER_OWNER, "praxo-core")
            self.assertEqual(host.consumer_owner, "praxo-core")
            self.assertEqual(len(host.revision), 64)
            self.assertEqual((await host.agent.run(Session("main"), "read")).output, "done")
            self.assertEqual(read_tool.effects, 1)

            child = await host.launch_child(host.root_handle, json.dumps({"prompt": "read", "tools": ["read"]}).encode())
            self.assertEqual(await host.wait_child(child), "done")
            self.assertEqual(read_tool.effects, 2)

            for bad in (
                {"prompt": "widen", "tools": ["write"]},
                {"prompt": "reset", "tools": [], "allowNoPolicy": True},
                {"prompt": "depth", "tools": [], "depth": 0},
            ):
                with self.assertRaises(DelegationCandidateError):
                    await host.launch_child(host.root_handle, json.dumps(bad).encode())

            second = await host.launch_child(host.root_handle, json.dumps({"prompt": "second", "tools": ["read"]}).encode())
            self.assertEqual(await host.wait_child(second), "done")
            with self.assertRaises(DelegationCandidateError):
                await host.launch_child(host.root_handle, json.dumps({"prompt": "third", "tools": ["read"]}).encode())
            self.assertEqual(read_tool.effects, 3)
            self.assertEqual(write_tool.effects, 0)
        finally:
            self.assertTrue(await host.close(timeout=5))


if __name__ == "__main__":
    unittest.main()
