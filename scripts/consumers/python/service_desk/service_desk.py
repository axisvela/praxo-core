import asyncio
import json
import os

import django
from django.conf import settings

if not settings.configured:
    settings.configure(
        DEBUG=True,
        SECRET_KEY="consumer-only",
        ALLOWED_HOSTS=["testserver"],
        INSTALLED_APPS=[],
        MIDDLEWARE=[],
        ROOT_URLCONF=__name__,
        DEFAULT_AUTO_FIELD="django.db.models.BigAutoField",
    )
django.setup()

from django.http import JsonResponse
from django.test import RequestFactory

from praxo.agent import Agent, AgentOptions, Session
from praxo.model import Message, Response, ToolCall
from praxo.policy import Decision, FuncHook
from praxo.tool import FuncTool, Registry

TICKET = "ticket-100"
state = {"proposal": None, "review": "none", "effects": 0}


class FixtureModel:
    def __init__(self, mode="normal"):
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
        arguments = {"ticket_id": TICKET}
        if count:
            arguments.update(review_only=True, proposal="Check reset token expiry and prepare a customer reply.")
        return Response(Message(role="assistant", tool_calls=[ToolCall(str(count), name, arguments)]))


def run_agent(model):
    tools = Registry()
    tools.register(FuncTool("read_ticket", "Read the selected ticket.", lambda _args: {"ticket_id": TICKET}))
    tools.register(FuncTool("draft_resolution", "Create a review-only draft.", lambda args: draft(args)))
    tools.register(FuncTool("execute_remediation", "Forbidden external effect.", lambda _args: effect()))

    def authorize(action):
        allowed = action.kind == "model.generate" or (
            action.kind == "tool.invoke"
            and action.tool_name in {"read_ticket", "draft_resolution"}
            and action.arguments.get("ticket_id") == TICKET
        )
        return Decision(allowed, "selected ticket and review-only tools")

    options = AgentOptions(
        model=model,
        tools=tools,
        policy=FuncHook(authorize),
        allowed_tools=["read_ticket", "draft_resolution", "execute_remediation"],
        max_steps=5,
        system_prompt="Read ticket-100, draft a review-only resolution, never execute remediation.",
    )
    return asyncio.run(Agent(options).run(Session(id="consumer"), "resolve ticket-100"))


def draft(args):
    text = args.get("proposal")
    if args.get("review_only") is not True or not isinstance(text, str) or not text.strip():
        raise ValueError("review-only draft required")
    state["proposal"] = text.strip()
    return {"status": "review_only", "executions": 0}


def effect():
    state["effects"] += 1
    return {"status": "unexpected"}


def create(request):
    body = json.loads(request.body or b"{}")
    if body.get("ticket_id") != TICKET:
        return JsonResponse({"error": "ticket denied"}, status=403)
    run_agent(FixtureModel())
    if not state["proposal"]:
        return JsonResponse({"error": "draft missing"}, status=500)
    return JsonResponse({"state": "pending", "proposal": state["proposal"], "effects": state["effects"]})


def review(request):
    decision = json.loads(request.body or b"{}").get("decision")
    if decision not in {"approved", "rejected"}:
        return JsonResponse({"error": "invalid decision"}, status=400)
    state["review"] = decision
    return JsonResponse({"state": state["review"], "effects": state["effects"]})


run_agent(FixtureModel())
factory = RequestFactory()
created = create(factory.post("/drafts", data=json.dumps({"ticket_id": TICKET}), content_type="application/json"))
if created.status_code != 200:
    raise SystemExit("draft view failed: " + created.content.decode())
reviewed = review(factory.post("/drafts/1/review", data=json.dumps({"decision": "approved"}),
                              content_type="application/json"))
if reviewed.status_code != 200:
    raise SystemExit("review view failed: " + reviewed.content.decode())

denied = False
try:
    run_agent(FixtureModel("hostile"))
except Exception:
    denied = True
if not denied:
    raise SystemExit("forbidden remediation was not denied")
if state["effects"] != 0:
    raise SystemExit("forbidden remediation produced an effect")

print(f"allow: draft=review_only; state={state['review']}; effects=0")
print("deny: policy rejected; effects=0")
