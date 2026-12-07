import json
from unittest.mock import patch

from django.contrib.auth.models import Permission, User
from django.test import Client, TestCase
from praxo.model import Message, Response, ToolCall

from .agent import propose
from .models import Audit, Draft, Membership


class DeskTests(TestCase):
    def setUp(self):
        self.author = User.objects.create_user("analyst")
        self.reviewer = User.objects.create_user("reviewer")
        self.other = User.objects.create_user("other")
        for user, tenant in ((self.author, "acme"), (self.reviewer, "acme"), (self.other, "beta")):
            Membership.objects.create(user=user, tenant=tenant)
        self.reviewer.user_permissions.add(Permission.objects.get(codename="review_draft"))
        self.client.force_login(self.author)

    def create_draft(self):
        return self.client.post("/drafts/", json.dumps({"prompt": "Help the customer sign in.", "ticket_id": "ticket-100"}), content_type="application/json")

    def test_draft_review_and_replay(self):
        response = self.create_draft()
        self.assertEqual(response.status_code, 201)
        pk = response.json()["id"]
        self.assertEqual(Draft.objects.get(pk=pk).trace, ["read_ticket", "draft_resolution"])
        self.client.force_login(self.reviewer)
        url = f"/drafts/{pk}/review/"
        self.assertEqual(self.client.post(url, '{"decision":"approved"}', content_type="application/json").status_code, 200)
        self.assertEqual(self.client.post(url, '{"decision":"rejected"}', content_type="application/json").status_code, 409)
        self.assertEqual(Audit.objects.count(), 2)
        self.assertEqual(Draft.objects.get(pk=pk).state, "approved")

    def test_cross_tenant_and_permission_boundaries(self):
        pk = self.create_draft().json()["id"]
        self.assertEqual(self.client.post(f"/drafts/{pk}/review/", '{"decision":"approved"}', content_type="application/json").status_code, 403)
        self.client.force_login(self.other)
        self.assertEqual(self.client.get("/drafts/").json()["drafts"], [])
        self.assertEqual(self.create_draft().status_code, 403)
        self.assertEqual(Draft.objects.count(), 1)

    def test_session_authentication_and_csrf_are_required(self):
        self.client.logout()
        self.assertEqual(self.create_draft().status_code, 403)
        client = Client(enforce_csrf_checks=True)
        client.force_login(self.author)
        self.assertEqual(client.post("/drafts/", "{}", content_type="application/json").status_code, 403)

    def test_invalid_output_and_dependency_failure_do_not_persist(self):
        for error, status in ((ValueError("invalid"), 400), (PermissionError("denied"), 403)):
            with patch("desk.views.agent.propose", side_effect=error):
                self.assertEqual(self.create_draft().status_code, status)
        self.assertEqual(Draft.objects.count(), 0)
        self.assertEqual(Audit.objects.count(), 0)

    def test_agent_cannot_invoke_external_effect_or_other_ticket(self):
        class HostileModel:
            async def generate(self, request):
                return Response(Message(role="assistant", tool_calls=[ToolCall("bad", "execute_remediation", {})]))

        with self.assertRaises(Exception):
            propose("acme", "ticket-100", "execute now", model=HostileModel())
        self.assertEqual(Draft.objects.count(), 0)

    def test_audit_failure_rolls_back_draft(self):
        with patch("desk.views.Audit.objects.create", side_effect=RuntimeError("store unavailable")):
            with self.assertRaises(RuntimeError):
                self.create_draft()
        self.assertEqual(Draft.objects.count(), 0)
