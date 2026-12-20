from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path

here = Path(__file__).resolve().parent
ROOT = here
while ROOT != ROOT.parent and not (ROOT / "spec" / "proposals" / "portable-config").is_dir():
    ROOT = ROOT.parent
sys.path.insert(0, str(ROOT / "language" / "python"))

from praxo.agent import Agent, AgentOptions, Session, ToolScope, ToolScopeMode
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision
from praxo.tool import Registry

PROPOSAL = ROOT / "spec" / "proposals" / "portable-config"


class ScriptModel:
    def __init__(self, target: str) -> None:
        self.target = target
        self.steps = 0

    async def generate(self, request):
        self.steps += 1
        if self.steps == 1:
            return Response(
                message=Message(
                    role="assistant",
                    tool_calls=[ToolCall(id="c1", name=self.target, arguments={})],
                )
            )
        return Response(message=Message(role="assistant", content="done"))


class RecordingTool:
    def __init__(self, name, invocations):
        self.name = name
        self.description = name
        self.invocations = invocations

    async def invoke(self, arguments):
        self.invocations.append(self.name)
        return {"ok": True}


class AllowPolicy:
    async def authorize(self, action):
        return Decision(True)


class DenyToolPolicy:
    async def authorize(self, action):
        return Decision(action.kind != "tool.invoke")


def assemble(config, *, model, tools, policy):
    governance = config["agent"]["governance"]
    spec = governance["toolScope"]
    if spec["mode"] == "none":
        scope = ToolScope(ToolScopeMode.NONE)
    elif spec["mode"] == "named":
        scope = ToolScope(ToolScopeMode.NAMED, list(spec["names"]))
    else:
        scope = ToolScope(ToolScopeMode.ALL_REGISTERED)
    options = AgentOptions(model=model, tools=tools, scope=scope, governed=True, policy=policy)
    limit = config["agent"].get("limits", {}).get("maxSteps")
    if limit is not None:
        options.max_steps = limit
    return Agent(options)


async def run(scenario: str) -> dict:
    transcript = {"scenario": scenario, "outcome": "", "output": "", "invocations": []}
    invocations = transcript["invocations"]
    registry = Registry()
    declared = RecordingTool("catalog.lookup", invocations)
    registry.register(declared)
    config_name = "example.catalog-read.json"
    target = "catalog.lookup"
    host = AllowPolicy()
    late = None
    if scenario == "named-allow":
        pass
    elif scenario == "policy-deny":
        host = DenyToolPolicy()
    elif scenario == "late-registration":
        config_name = "valid/all-registered.json"
        target = "late"
        late = RecordingTool("late", invocations)
    else:
        raise SystemExit(f"unknown scenario {scenario!r}")
    config = json.loads((PROPOSAL / config_name).read_text(encoding="utf-8"))
    agent = assemble(config, model=ScriptModel(target), tools=registry, policy=host)
    if late is not None:
        registry.register(late)
    try:
        result = await agent.run(Session(id="s"), "go")
    except Exception:
        transcript["outcome"] = "error"
        transcript["invocations"] = sorted(invocations)
        return transcript
    transcript["outcome"] = "ok"
    transcript["output"] = result.output
    transcript["invocations"] = sorted(invocations)
    return transcript


def main() -> None:
    scenario = sys.argv[1] if len(sys.argv) > 1 else "named-allow"
    print(json.dumps(asyncio.run(run(scenario)), sort_keys=True))


if __name__ == "__main__":
    main()
