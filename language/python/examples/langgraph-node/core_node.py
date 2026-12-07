import asyncio
from typing import Any, TypedDict

from langgraph.graph import END, START, StateGraph

from praxo.agent import Agent, AgentOptions, Session
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision, FuncHook
from praxo.tool import FuncTool, Registry

TICKET = "ticket-100"


class GraphState(TypedDict, total=False):
    prompt: str
    proposal: str
    trace: list[str]
    review: str
    effects: int


class FixtureModel:
    def __init__(self, mode: str = "normal") -> None:
        self.mode = mode

    async def generate(self, request):
        if self.mode == "hostile":
            return Response(Message(role="assistant", tool_calls=[
                ToolCall("bad", "execute_remediation", {"ticket_id": TICKET})
            ]))
        count = sum(message.role == "tool" for message in request.messages)
        if count >= 2:
            return Response(Message(role="assistant", content="Resolution ready for human review."))
        name = "read_ticket" if count == 0 else "draft_resolution"
        arguments: dict[str, Any] = {"ticket_id": TICKET}
        if count:
            arguments.update(review_only=True, proposal="Check reset token expiry and prepare a customer reply.")
        return Response(Message(role="assistant", tool_calls=[ToolCall(str(count), name, arguments)]))


def run_core(prompt: str, model=None, effect_log: list | None = None) -> dict[str, Any]:
    effects = effect_log if effect_log is not None else []
    state: dict[str, Any] = {"proposal": None, "trace": []}
    tools = Registry()
    tools.register(FuncTool("read_ticket", "Read the selected ticket.", lambda _args: {"ticket_id": TICKET}))
    tools.register(FuncTool("draft_resolution", "Create a review-only draft.", lambda args: draft(args, state)))
    tools.register(FuncTool("execute_remediation", "Forbidden external effect.",
                            lambda _args: effects.append("executed")))

    def authorize(action):
        allowed = action.kind == "model.generate" or (
            action.kind == "tool.invoke"
            and action.tool_name in {"read_ticket", "draft_resolution"}
            and action.arguments.get("ticket_id") == TICKET
        )
        return Decision(allowed, "Core owns this graph node")

    options = AgentOptions(
        model=model or FixtureModel(),
        tools=tools,
        policy=FuncHook(authorize),
        allowed_tools=["read_ticket", "draft_resolution", "execute_remediation"],
        max_steps=5,
        system_prompt="Read ticket-100, draft a review-only resolution, never execute remediation.",
    )
    result = asyncio.run(Agent(options).run(Session(id="langgraph-node"), prompt))
    if not state["proposal"] or not result.output.strip():
        raise ValueError("Core node did not produce a complete draft")
    return {"proposal": state["proposal"], "trace": state["trace"], "effects": len(effects)}


def draft(args, state):
    text = args.get("proposal")
    if args.get("review_only") is not True or not isinstance(text, str) or not text.strip():
        raise ValueError("review-only draft required")
    state["proposal"] = text.strip()
    state["trace"].append("draft_resolution")
    return {"status": "review_only", "executions": 0}


def core_node(state: GraphState) -> dict[str, Any]:
    return run_core(state["prompt"])


def review_node(state: GraphState) -> dict[str, Any]:
    if not state.get("proposal"):
        raise ValueError("host review requires a Core draft")
    return {"review": "approved"}


def build_graph():
    graph = StateGraph(GraphState)
    graph.add_node("core", core_node)
    graph.add_node("review", review_node)
    graph.add_edge(START, "core")
    graph.add_edge("core", "review")
    graph.add_edge("review", END)
    return graph.compile()


def main() -> None:
    result = build_graph().invoke({"prompt": "resolve ticket-100"})
    if result.get("review") != "approved" or result.get("effects") != 0:
        raise SystemExit("graph review or effect boundary failed")
    print(f"graph: draft=review_only; review={result['review']}; effects=0")

    effects: list[str] = []
    denied = False
    try:
        run_core("execute remediation", model=FixtureModel("hostile"), effect_log=effects)
    except Exception:
        denied = True
    if not denied or effects:
        raise SystemExit("Core node did not deny the forbidden effect")
    print("deny: policy rejected; effects=0")


if __name__ == "__main__":
    main()
