from __future__ import annotations

import json
import unittest

from praxo import contract04
from praxo.agent import Session
from praxo.errors import PolicyDeniedError
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision


class Model:
    async def generate(self, request):
        if any(message.role == "tool" for message in request.messages):
            return Response(message=Message(role="assistant", content="done"))
        return Response(message=Message(role="assistant", tool_calls=[
            ToolCall(id="read-1", name="read", arguments={}),
        ]))


class Tool:
    name = "read"
    description = "read"

    def __init__(self):
        self.effects = 0

    async def invoke(self, arguments):
        self.effects += 1
        return "ok"


class Policy:
    def __init__(self, allowed=True):
        self.allowed = allowed

    async def authorize(self, action):
        return Decision(self.allowed)


def document():
    return {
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
    }


def bindings(read, allowed=True):
    def resolve_tool(name, binding):
        if name != "read" or binding != "tool.read.v1":
            raise ValueError("unbound tool")
        return read

    return contract04.Bindings(contract04.HostBindings(
        model=lambda adapter, name: Model(),
        tool=resolve_tool,
        policy=lambda binding: Policy(allowed),
        capabilities=frozenset({"final-tool-reauthorization"}),
    ))


class PublicContract04Tests(unittest.IsolatedAsyncioTestCase):
    async def test_public_host_allow_deny_scope_and_budget(self):
        for allowed in (True, False):
            with self.subTest(allowed=allowed):
                read = Tool()
                host = await contract04.build_host(
                    json.dumps(document()), bindings=bindings(read, allowed),
                    limits=contract04.Limits(1, 4, 1, 1),
                    delegable=["read"], ceiling=["read"],
                    workers=1, capacity=4,
                )
                self.assertIsInstance(host, contract04.Host)
                try:
                    self.assertEqual(len(host.revision), 64)
                    if allowed:
                        result = await host.agent.run(Session("public"), "read")
                        self.assertEqual(result.output, "done")
                    else:
                        with self.assertRaises(PolicyDeniedError):
                            await host.agent.run(Session("public-deny"), "read")
                        self.assertEqual(read.effects, 0)
                    child = await host.launch_child(
                        host.root_handle, json.dumps({"prompt": "read", "tools": ["read"]}),
                    )
                    if allowed:
                        self.assertEqual(await host.wait_child(child), "done")
                    else:
                        with self.assertRaisesRegex(RuntimeError, "delegation policy denied"):
                            await host.wait_child(child)
                    self.assertEqual(read.effects, 2 if allowed else 0)
                    for invalid in (
                        {"prompt": "widen", "tools": ["write"]},
                        {"prompt": "reset", "tools": [], "limits": {}},
                        {"prompt": "exhausted", "tools": ["read"]},
                    ):
                        with self.assertRaises(contract04.DelegationError):
                            await host.launch_child(host.root_handle, json.dumps(invalid))
                finally:
                    self.assertTrue(await host.close())

    async def test_public_assembly_and_root(self):
        read = Tool()
        agent, report = await contract04.load(
            json.dumps(document()), bindings=bindings(read),
        )
        self.assertIsInstance(report, contract04.AssemblyReport)
        self.assertEqual((await agent.run(Session("assembly"), "read")).output, "done")
        self.assertEqual(await report.release(), [])
        limits = contract04.parse_limits(
            {"childRuns": 1, "modelCalls": 4, "toolCalls": 1, "maxDepth": 1},
        )
        root = contract04.new_root(Model(), [read], ["read"], ["read"], Policy(), limits)
        self.assertIsInstance(root, contract04.Node)
        manager = contract04.DelegationManager(root, workers=1, capacity=4)
        self.assertTrue(await manager.close())
        with self.assertRaises(contract04.PortableConfigError):
            await contract04.load("{}", bindings=bindings(read))
        self.assertEqual(contract04.SPEC_VERSION, "0.4.0")
        for name in contract04.__all__:
            self.assertTrue(hasattr(contract04, name), name)
