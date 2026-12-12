from __future__ import annotations

import asyncio
import importlib.metadata
import sys
from pathlib import Path

import praxo
from praxo import (
    Agent,
    AgentOptions,
    Decision,
    FuncHook,
    FuncTool,
    Message,
    ProcessHost,
    Registry,
    Response,
    Session,
    ToolCall,
    ToolScope,
    ToolScopeMode,
)
from praxo.errors import PolicyDeniedError


class StaticModel:
    async def generate(self, request):
        del request
        return Response(message=Message(role="assistant", content="installed"))


class ToolModel:
    def __init__(self, name: str) -> None:
        self.name = name
        self.steps = 0

    async def generate(self, request):
        del request
        if self.steps == 0:
            self.steps += 1
            return Response(
                message=Message(
                    role="assistant",
                    content="",
                    tool_calls=[
                        ToolCall(id="installed-call", name=self.name, arguments={})
                    ],
                )
            )
        return Response(message=Message(role="assistant", content="done"))


async def check_allow_deny() -> None:
    seen: list[dict] = []
    tools = Registry()
    tools.register(FuncTool("echo", "echo", lambda args: seen.append(args) or "ok"))

    allowed = Agent(
        AgentOptions(
            model=ToolModel("echo"),
            tools=tools,
            scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
            policy=FuncHook(lambda action: Decision(True)),
        )
    )
    result = await allowed.run(Session(id="installed-allow"), "go")
    assert result.output == "done"
    assert len(seen) == 1

    seen.clear()
    authorizations: list[str] = []

    def deny_tool(action):
        authorizations.append(action.kind)
        return Decision(action.kind != "tool.invoke", "tool denied")

    denied_model = ToolModel("echo")
    denied = Agent(
        AgentOptions(
            model=denied_model,
            tools=tools,
            scope=ToolScope(ToolScopeMode.NAMED, ["echo"]),
            policy=FuncHook(deny_tool),
        )
    )
    try:
        await denied.run(Session(id="installed-deny"), "go")
    except PolicyDeniedError:
        pass
    else:
        raise AssertionError("denied tool call was executed")
    assert seen == []
    assert denied_model.steps == 1 and authorizations == ["model.generate", "tool.invoke"], (
        "tool authorization was not exercised"
    )
    assert ProcessHost is not None


async def check_governance() -> None:
    policy = FuncHook(lambda action: Decision(True))
    for options in (
        AgentOptions(model=StaticModel(), scope=ToolScope(ToolScopeMode.NONE)),
        AgentOptions(model=StaticModel(), policy=policy),
    ):
        try:
            Agent(options)
        except ValueError:
            pass
        else:
            raise AssertionError("missing governance configuration was accepted")

    seen: list[dict] = []
    tools = Registry()
    tools.register(FuncTool("echo", "echo", lambda args: seen.append(args)))

    class HiddenModel(ToolModel):
        async def generate(self, request):
            assert request.tools == [], "None scope advertised tools"
            return await super().generate(request)

    agent = Agent(AgentOptions(
        model=HiddenModel("echo"), tools=tools, policy=policy,
        scope=ToolScope(ToolScopeMode.NONE),
    ))
    try:
        await agent.run(Session(id="none"), "go")
    except ValueError as error:
        assert "not allowed" in str(error), error
    else:
        raise AssertionError("None scope permitted a tool call")
    assert seen == [], "None scope produced effects"


async def main() -> None:
    assert praxo.__version__ == "0.17.0"
    assert praxo.SPEC_VERSION == "0.3.0"
    assert importlib.metadata.version("praxo-core") == praxo.__version__
    assert importlib.metadata.metadata("praxo-core")["License-Expression"] == "MIT"
    assert any(item.name == "LICENSE" and item.locate().is_file()
               for item in importlib.metadata.files("praxo-core") or []), "installed license file missing"
    location = Path(praxo.__file__).resolve()
    assert "site-packages" in location.parts, location
    assert location.is_relative_to(Path(sys.prefix).resolve()), location
    result = await Agent(AgentOptions(
        model=StaticModel(), policy=FuncHook(lambda action: Decision(True)),
        scope=ToolScope(ToolScopeMode.NONE),
    )).run(
        Session(id="installed"), "hello"
    )
    assert result.output == "installed"
    assert result.steps == 1
    await check_governance()
    await check_allow_deny()
    print(f"installed package smoke passed: {location}")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except AssertionError as error:
        print(f"installed package smoke failed: {error}", file=sys.stderr)
        raise SystemExit(1)
