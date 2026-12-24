from __future__ import annotations

import json
from pathlib import Path

from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.portable_config import Bindings, ExtensionPlan


ROOT = Path(__file__).resolve().parents[3]
PROPOSAL = ROOT / "spec/proposals/portable-config"
SPEC04 = ROOT / "spec/proposals/0.4.0"


class Model:
    def __init__(self, tool=None):
        self.tool = tool
        self.calls = 0

    async def generate(self, request):
        self.calls += 1
        if self.tool and not any(message.role == "tool" for message in request.messages):
            return Response(message=Message(role="assistant", tool_calls=[
                ToolCall(id="candidate-call", name=self.tool, arguments={"text": "hello"}),
            ]))
        return Response(message=Message(role="assistant", content="done"))


class Policy:
    def __init__(self, allowed=True):
        self.allowed = allowed

    async def authorize(self, action):
        return Decision(action.kind != "tool.invoke" or self.allowed)


class Tool:
    def __init__(self, name="catalog.lookup"):
        self.name = name
        self.description = name
        self.calls = []

    async def invoke(self, arguments):
        self.calls.append(arguments)
        return "hello"


class Installer:
    def __init__(self):
        self.events = []
        self.fail_plan = self.fail_verify = self.fail_activate = ""

    def plan(self, identifier, config):
        self.events.append("plan:"+identifier)
        if identifier == self.fail_plan:
            raise ValueError("plan failed")
        return ExtensionPlan(identifier, "1.0.0", "sha256:fixture")

    def verify(self, plan):
        self.events.append("verify:"+plan.id)
        if plan.id == self.fail_verify:
            raise ValueError("verification failed")

    def install(self, plan):
        self.events.append("install:"+plan.id)
        return plan.id

    def activate(self, installed):
        self.events.append("activate:"+installed)
        if installed == self.fail_activate:
            raise ValueError("activation failed")

    def cleanup(self, installed):
        self.events.append("cleanup:"+installed)


def make_bindings(model=None, tool=None, policy=None, capabilities=None, installer=None):
    source = model or Model()
    instance = tool or Tool()
    hook = policy or Policy()
    factories = []

    def resolve_model(adapter, name):
        factories.append("model")
        return source

    def resolve_tool(name, binding):
        factories.append("tool")
        if name != instance.name:
            raise ValueError("missing tool")
        return instance

    base = Bindings(
        model=resolve_model, tool=resolve_tool, policy=lambda binding: hook,
        capabilities=frozenset({"final-tool-reauthorization"} if capabilities is None else capabilities),
        extension_installer=installer,
    )
    return base, source, instance, factories


def definition(*, extensions=False, servers=1):
    document = json.loads((PROPOSAL / "valid/with-mcp-servers.json").read_text(encoding="utf-8"))
    document["contractVersion"] = "0.4.0"
    if servers == 2:
        document["mcpServers"].append({
            "id": "calendar.secondary.v1", "transport": "host-bound",
            "binding": "calendar.other.v1", "capabilities": ["tools.list"],
        })
    if extensions:
        extended = json.loads((PROPOSAL / "valid/with-extensions.json").read_text(encoding="utf-8"))
        document["extensions"] = extended["extensions"]
        for item in document["extensions"]:
            item["required"] = True
    return json.dumps(document).encode()
