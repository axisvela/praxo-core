import json

from django.db import transaction
from django.http import JsonResponse
from django.views.decorators.http import require_http_methods, require_POST
from praxo.errors import PraxoError

from . import agent
from .models import Audit, Draft, Membership


def identity(request):
    if not request.user.is_authenticated:
        return None
    return Membership.objects.filter(user=request.user).first()


@require_http_methods(["GET", "POST"])
def drafts(request):
    member = identity(request)
    if member is None:
        return JsonResponse({"error": "membership required"}, status=403)
    if request.method == "GET":
        return JsonResponse({"drafts": list(Draft.objects.filter(tenant=member.tenant).values()), "executions": 0})
    try:
        body = json.loads(request.body)
        prompt, ticket_id = body.get("prompt"), body.get("ticket_id")
        if not isinstance(prompt, str) or not 1 <= len(prompt.strip()) <= 2000:
            raise ValueError("prompt required")
        state = agent.propose(member.tenant, ticket_id, prompt)
    except PermissionError:
        return JsonResponse({"error": "ticket denied"}, status=403)
    except (ValueError, TypeError, AttributeError):
        return JsonResponse({"error": "invalid request or model output"}, status=400)
    except PraxoError as error:
        return JsonResponse({"error": error.code}, status=502)
    with transaction.atomic():
        draft = Draft.objects.create(tenant=member.tenant, owner=request.user, ticket_id=ticket_id,
                                     proposal=state["proposal"], trace=state["trace"])
        Audit.objects.create(draft=draft, actor=request.user, action="created")
    return JsonResponse({"id": draft.pk, "state": draft.state, "trace": draft.trace, "executions": 0}, status=201)


@require_POST
def review(request, pk):
    member = identity(request)
    if member is None or not request.user.has_perm("desk.review_draft"):
        return JsonResponse({"error": "review permission required"}, status=403)
    try:
        decision = json.loads(request.body).get("decision")
    except (ValueError, AttributeError):
        decision = None
    if decision not in ("approved", "rejected"):
        return JsonResponse({"error": "invalid decision"}, status=400)
    with transaction.atomic():
        draft = Draft.objects.filter(pk=pk, tenant=member.tenant).exclude(owner=request.user).first()
        if draft is None:
            return JsonResponse({"error": "draft not found or self-review denied"}, status=404)
        changed = Draft.objects.filter(pk=draft.pk, state="pending").update(state=decision)
        if not changed:
            return JsonResponse({"error": "already reviewed"}, status=409)
        Audit.objects.create(draft=draft, actor=request.user, action=decision)
    return JsonResponse({"id": pk, "state": decision, "executions": 0})
