from __future__ import annotations

import asyncio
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
        AgentOptions(legacy=True, 
            model=ToolModel("echo"),
            tools=tools,
            policy=FuncHook(lambda action: Decision(True)),
        )
    )
    result = await allowed.run(Session(id="installed-allow"), "go")
    assert result.output == "done"
    assert len(seen) == 1

    seen.clear()
    denied = Agent(
        AgentOptions(legacy=True, 
            model=ToolModel("echo"),
            tools=tools,
            policy=FuncHook(
                lambda action: Decision(
                    action.kind != "tool.invoke", "tool denied"
                )
            ),
        )
    )
    try:
        await denied.run(Session(id="installed-deny"), "go")
    except PolicyDeniedError:
        pass
    else:
        raise AssertionError("denied tool call was executed")
    assert seen == []
    assert ProcessHost is not None


async def main() -> None:
    assert praxo.__version__ == "0.14.0"
    assert praxo.SPEC_VERSION == "0.2.0"
    location = Path(praxo.__file__).resolve()
    assert "site-packages" in location.parts, location
    result = await Agent(AgentOptions(legacy=True, model=StaticModel())).run(
        Session(id="installed"), "hello"
    )
    assert result.output == "installed"
    assert result.steps == 1
    await check_allow_deny()
    print(f"installed package smoke passed: {location}")


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except AssertionError as error:
        print(f"installed package smoke failed: {error}", file=sys.stderr)
        raise SystemExit(1)
