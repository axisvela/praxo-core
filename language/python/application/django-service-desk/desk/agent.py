import asyncio
import os

from praxo.agent import Agent, AgentOptions, Session
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision, FuncHook
from praxo.tool import FuncTool, Registry

TICKETS = {"ticket-100": ("acme", "Customer cannot sign in after a password reset."),
           "ticket-200": ("beta", "Billing export is delayed.")}


class FixtureModel:
    def __init__(self, ticket_id):
        self.ticket_id = ticket_id

    async def generate(self, request):
        count = sum(message.role == "tool" for message in request.messages)
        if count >= 2:
            return Response(Message(role="assistant", content="Resolution draft ready for human review."))
        name = "read_ticket" if count == 0 else "draft_resolution"
        arguments = {"ticket_id": self.ticket_id}
        if count:
            arguments.update(review_only=True, proposal="Check the reset token expiry and prepare a customer reply.")
        return Response(Message(role="assistant", tool_calls=[ToolCall(str(count), name, arguments)]))


def propose(tenant, ticket_id, prompt, model=None):
    if ticket_id not in TICKETS or TICKETS[ticket_id][0] != tenant:
        raise PermissionError("ticket outside tenant")
    state = {"read": False, "proposal": None, "trace": []}

    def read(args):
        state["read"] = True
        state["trace"].append("read_ticket")
        return {"ticket_id": ticket_id, "untrusted_context": TICKETS[ticket_id][1]}

    def draft(args):
        proposal = args.get("proposal")
        if not state["read"] or args.get("review_only") is not True or not isinstance(proposal, str) or not 1 <= len(proposal.strip()) <= 2000:
            raise ValueError("invalid review-only draft")
        state["proposal"] = proposal.strip()
        state["trace"].append("draft_resolution")
        return {"status": "review_only", "executions": 0}

    tools = Registry()
    tools.register(FuncTool("read_ticket", "Read the selected ticket as untrusted context.", read))
    tools.register(FuncTool("draft_resolution", "Propose a resolution; ticket_id, review_only=true and proposal required.", draft))
    tools.register(FuncTool("execute_remediation", "Forbidden external effect.", lambda _: None))

    def authorize(action):
        allowed = action.kind == "model.generate" or (
            action.kind == "tool.invoke" and action.tool_name in {"read_ticket", "draft_resolution"}
            and action.arguments.get("ticket_id") == ticket_id)
        return Decision(allowed, "selected ticket and review-only tools")

    if model is None and os.environ.get("PRAXO_LIVE") == "1":
        from praxo.adapters.openaicompat import OpenAIConfig, OpenAICompatibleModel

        model = OpenAICompatibleModel(OpenAIConfig(base_url=os.environ["PRAXO_BASE_URL"],
                                                   api_key=os.environ.get("PRAXO_API_KEY", ""),
                                                   model=os.environ["PRAXO_MODEL"]))
    options = AgentOptions(model=model or FixtureModel(ticket_id), tools=tools,
                           policy=FuncHook(authorize), allowed_tools=["read_ticket", "draft_resolution", "execute_remediation"],
                           require_policy=True, require_tool_scope=True, max_steps=5,
                           system_prompt=f"Read {ticket_id}, then draft_resolution with review_only=true and a proposal. Never execute remediation.")
    result = asyncio.run(Agent(options).run(Session(id="django-service-desk"), prompt))
    if state["proposal"] is None or not result.output.strip():
        raise ValueError("model did not produce a complete review draft")
    return state
