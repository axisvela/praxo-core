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

    def create_draft(self, key=None, ticket="ticket-100", prompt="Help the customer sign in."):
        extra = {"HTTP_IDEMPOTENCY_KEY": key} if key is not None else {}
        return self.client.post("/drafts/", json.dumps({"prompt": prompt, "ticket_id": ticket}),
                                content_type="application/json", **extra)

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

    def test_idempotent_draft_and_review(self):
        first = self.create_draft(key="create-1")
        second = self.create_draft(key="create-1", prompt="Different prompt with the same key.")
        self.assertEqual(first.status_code, 201)
        self.assertEqual(first.json()["id"], second.json()["id"])
        self.assertFalse(first.json()["replayed"])
        self.assertTrue(second.json()["replayed"])
        self.assertEqual(Draft.objects.count(), 1)
        self.assertEqual(Audit.objects.count(), 1)

        pk = first.json()["id"]
        self.client.force_login(self.reviewer)
        url = f"/drafts/{pk}/review/"
        approved = self.client.post(url, '{"decision":"approved"}', content_type="application/json")
        replay = self.client.post(url, '{"decision":"approved"}', content_type="application/json")
        self.assertFalse(approved.json()["replayed"])
        self.assertTrue(replay.json()["replayed"])
        self.assertEqual(Audit.objects.count(), 2)
        self.assertEqual(self.client.post(url, '{"decision":"rejected"}',
                                          content_type="application/json").status_code, 409)

    def test_idempotency_key_is_tenant_scoped_and_validated(self):
        acme = self.create_draft(key="shared-key")
        self.client.force_login(self.other)
        beta = self.create_draft(key="shared-key", ticket="ticket-200", prompt="Help beta.")
        self.assertNotEqual(acme.json()["id"], beta.json()["id"])
        self.assertEqual(Draft.objects.count(), 2)
        self.client.force_login(self.author)
        self.assertEqual(self.create_draft(key="x" * 121).status_code, 400)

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
