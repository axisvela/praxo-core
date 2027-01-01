from __future__ import annotations

import copy
import unittest

from scripts.validation import spec05_types as types


def run_snapshot(**changes):
    base = {
        "runId": "run-root",
        "rootRunId": "run-root",
        "sessionId": "session-1",
        "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": True},
        "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": True},
    }
    base.update(changes)
    return base


class SnapshotValidationTests(unittest.TestCase):
    def test_valid_snapshot_round_trip_and_unknown_fields_rejected(self):
        snapshot = types.validate(run_snapshot())
        self.assertEqual(snapshot["runId"], "run-root")
        self.assertEqual(snapshot, types.validate(snapshot))
        for field in ("unknown", "tenantId", "traceId"):
            broken = run_snapshot(**{field: "x"})
            with self.subTest(field=field), self.assertRaises(types.Spec05Error) as caught:
                types.validate(broken)
            self.assertEqual(caught.exception.code, types.INVALID_CODE)

    def test_run_cannot_be_own_parent(self):
        with self.assertRaises(types.Spec05Error):
            types.validate(run_snapshot(parentRunId="run-root"))

    def test_ref_field_types_and_untrusted_verified_flag(self):
        valid = {
            "source": "host",
            "type": "scope",
            "id": "scope-1",
            "version": "1",
            "verified": True,
        }
        parsed = types.validate_ref(valid, ["scope"])
        self.assertTrue(parsed["verified"])
        constrained = types.validate_ref(valid, ["scope"], untrusted=True)
        self.assertFalse(constrained["verified"])
        self.assertEqual(types.project_ref(parsed), {"source": "host", "type": "scope", "id": "scope-1", "version": "1"})
        cases = [
            valid | {"type": "unknown"},
            valid | {"source": "UPPER"},
            valid | {"id": ""},
            valid | {"id": " " + "x"},
            valid | {"id": "x" * 257},
            valid | {"version": ""},
            valid | {"verified": "yes"},
            valid | {"extra": 1},
            "not-an-object",
        ]
        for bad in cases:
            with self.subTest(bad=bad), self.assertRaises(types.Spec05Error):
                types.validate_ref(bad, ["scope"])
        with self.assertRaises(types.Spec05Error):
            types.validate_ref(valid, ["process"])

    def test_null_ref_field_rejected_and_control_characters_rejected(self):
        with self.assertRaises(types.Spec05Error):
            types.validate(run_snapshot(scopeRef=None))
        for value in ("bad\x00id", "bad\nid", "bad\x7fid"):
            with self.subTest(value=value), self.assertRaises(types.Spec05Error):
                types.valid_id(value)
        with self.assertRaises(types.Spec05Error):
            types.validate(run_snapshot(sessionId="bad\x01session"))

    def test_domain_refs_and_causal_links_deduplicate_by_full_key(self):
        ref = {"source": "praxo-core", "type": "policyDecision", "id": "dec-1", "verified": True}
        link = {"type": "authorized-by", "target": ref}
        snapshot = types.validate(run_snapshot(domainRefs=[ref, ref], causalLinks=[link, link]))
        self.assertEqual(len(snapshot["domainRefs"]), 1)
        self.assertEqual(len(snapshot["causalLinks"]), 1)
        added = types.add_causal_link(snapshot, {"type": "evaluated-by", "target": {
            "source": "aegivela", "type": "policyEvaluation", "id": "eval-1", "verified": True,
        }}, untrusted=True)
        self.assertEqual(len(added["causalLinks"]), 2)
        self.assertFalse(added["causalLinks"][1]["target"]["verified"])
        for bad_link in (
            {"type": "authorized-by", "target": {"source": "praxo-core", "type": "approval", "id": "a"}},
            {"type": "unknown", "target": ref},
            {"type": "authorized-by", "target": ref, "extra": 1},
        ):
            with self.subTest(bad_link=bad_link), self.assertRaises(types.Spec05Error):
                types.add_causal_link(snapshot, bad_link)
        human = types.add_causal_link(snapshot, {"type": "human-decided-by", "target": {
            "source": "symbivela", "type": "humanDecision", "id": "human-1",
        }})
        self.assertEqual(human["causalLinks"][-1]["type"], "human-decided-by")

    def test_limits_are_enforced(self):
        ref = {"source": "praxo-core", "type": "operation", "id": "op"}
        snapshot = run_snapshot(domainRefs=[
            {"source": "praxo-core", "type": "operation", "id": f"op-{index}"} for index in range(32)
        ])
        types.validate(snapshot)
        too_many_refs = copy.deepcopy(snapshot)
        too_many_refs["domainRefs"].append(ref | {"id": "op-extra"})
        with self.assertRaises(types.Spec05Error):
            types.validate(too_many_refs)
        too_many_links = copy.deepcopy(snapshot)
        too_many_links.pop("domainRefs")
        too_many_links["causalLinks"] = [
            {"type": "authorized-by", "target": {"source": "praxo-core", "type": "policyDecision", "id": f"d-{i}"}}
            for i in range(17)
        ]
        with self.assertRaises(types.Spec05Error):
            types.validate(too_many_links)
        oversized = run_snapshot(domainRefs=[
            {"source": "praxo-core", "type": "snapshot", "id": f"{index:02d}" + "x" * 248}
            for index in range(32)
        ])
        with self.assertRaisesRegex(types.Spec05Error, "byte"):
            types.validate(oversized)

    def test_add_domain_ref_merges_verified_conservatively_and_rejects_overflow(self):
        ref = {"source": "ontovela", "type": "assertion", "id": "assert-1", "verified": True}
        snapshot = types.add_domain_ref(run_snapshot(), ref)
        self.assertTrue(snapshot["domainRefs"][0]["verified"])
        downgraded = types.add_domain_ref(snapshot, ref, untrusted=True)
        self.assertFalse(downgraded["domainRefs"][0]["verified"])
        duplicate = types.add_domain_ref(snapshot, ref)
        self.assertEqual(len(duplicate["domainRefs"]), 1)
        full = run_snapshot(domainRefs=[
            {"source": "praxo-core", "type": "operation", "id": f"op-{i}"} for i in range(32)
        ])
        with self.assertRaises(types.Spec05Error):
            types.add_domain_ref(full, {"source": "praxo-core", "type": "operation", "id": "new"})


class TransitionTests(unittest.TestCase):
    def test_start_run_root_and_spawn_child(self):
        root = types.start_run(None, "run-root", session_id="session-1", host={
            "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": True},
            "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1"},
        })
        self.assertEqual(root["rootRunId"], "run-root")
        self.assertNotIn("parentRunId", root)
        child = types.start_run(root, "run-child", host={
            "processRef": {"source": "rheovela", "type": "process", "id": "work-1"},
        })
        self.assertEqual(child["rootRunId"], "run-root")
        self.assertEqual(child["parentRunId"], "run-root")
        self.assertEqual(child["sessionId"], "session-1")
        self.assertEqual(child["scopeRef"]["id"], "scope-1")
        self.assertEqual(child["processRef"]["id"], "work-1")
        with self.assertRaises(types.Spec05Error):
            types.start_run(root, "run-root")
        with self.assertRaises(types.Spec05Error):
            types.start_run(root, "run-child", host={"scopeRef": {"source": "host", "type": "trust", "id": "x"}})

    def test_action_attempt_and_fresh_attempt_required(self):
        root = types.start_run(None, "run-1")
        action = types.start_action(root, "action-1")
        self.assertEqual(action["actionId"], "action-1")
        self.assertNotIn("attemptId", action)
        attempt = types.start_attempt(action, "attempt-1")
        self.assertEqual(attempt["attemptId"], "attempt-1")
        with self.assertRaises(types.Spec05Error):
            types.start_attempt(attempt, "attempt-1")
        fresh = types.start_attempt(attempt, "attempt-2")
        self.assertEqual(fresh["attemptId"], "attempt-2")
        retry = types.start_attempt(types.start_action(attempt, "action-2"), "attempt-3")
        self.assertEqual(retry["actionId"], "action-2")
        with self.assertRaises(types.Spec05Error):
            types.start_attempt(root, "attempt-1")

    def test_retry_authorization_requires_effect_evidence(self):
        cases = [
            ({"effectCertainty": "committed"}, False, "committed-effect"),
            ({"effectCertainty": "not-started"}, True, "no-effect-evidence"),
            ({"effectCertainty": "proven-no-effect"}, True, "no-effect-evidence"),
            ({"effectCertainty": "unknown"}, False, "unknown-effect-no-idempotency"),
            ({"effectCertainty": "unknown", "idempotent": True}, False, "unknown-effect-no-idempotency"),
            ({"effectCertainty": "unknown", "idempotent": True, "hasIdempotencyKey": True}, True, "idempotency-key"),
            ({"effectCertainty": "unknown", "reconciled": True, "effectConfirmedAbsent": True}, True, "reconciled-absent"),
            ({"effectCertainty": "committed", "idempotent": True, "hasIdempotencyKey": True}, False, "committed-effect"),
        ]
        for data, expected_allow, reason in cases:
            with self.subTest(data=data):
                result = types.authorize_retry(data)
                self.assertEqual(result["allowRetry"], expected_allow)
                self.assertEqual(result["reason"], reason)
        for bad in ({}, {"effectCertainty": "maybe"}, {"effectCertainty": "not-started", "idempotent": "yes"}, []):
            with self.subTest(bad=bad), self.assertRaises(types.Spec05Error):
                types.authorize_retry(bad)

    def test_resume_mints_new_run_and_typed_links_without_fake_parent(self):
        previous = types.start_run(None, "run-old", session_id="session-1", host={
            "scopeRef": {"source": "host", "type": "scope", "id": "scope-old", "verified": True},
            "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1"},
        })
        checkpoint = {"source": "store", "type": "checkpoint", "id": "ckpt-1", "version": "3"}
        resumed = types.resume_run(previous, "run-new", checkpoint_ref=checkpoint)
        self.assertEqual(resumed["runId"], "run-new")
        self.assertEqual(resumed["rootRunId"], "run-new")
        self.assertNotIn("parentRunId", resumed)
        self.assertNotIn("scopeRef", resumed)
        self.assertEqual(resumed["sessionId"], "session-1")
        self.assertEqual(resumed["correlationRef"]["id"], "corr-1")
        self.assertEqual([link["type"] for link in resumed["causalLinks"]], ["resume-of", "resume-of"])
        self.assertEqual(resumed["causalLinks"][0]["target"]["type"], "run")
        self.assertEqual(resumed["causalLinks"][1]["target"]["id"], "ckpt-1")
        retried = types.resume_run(previous, "run-retry", relation="retry-of", host_scope_ref={
            "source": "host", "type": "scope", "id": "scope-new", "verified": True,
        })
        self.assertEqual(retried["causalLinks"][0]["type"], "retry-of")
        self.assertEqual(retried["scopeRef"]["id"], "scope-new")
        for kwargs in ({"new_run_id": "run-old"}, {"relation": "spawn-of"}):
            with self.subTest(kwargs=kwargs), self.assertRaises(types.Spec05Error):
                types.resume_run(previous, kwargs.get("new_run_id", "run-2"), relation=kwargs.get("relation", "resume-of"))


class ContextResolutionTests(unittest.TestCase):
    def setUp(self):
        self.ambient = types.start_run(None, "run-1", session_id="session-1", host={
            "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": True},
        })
        self.ambient["actionId"] = "action-1"

    def test_explicit_overrides_when_compatible_and_conflicts_fail_closed(self):
        explicit = {
            "runId": "run-1",
            "rootRunId": "run-1",
            "actionId": "action-1",
            "attemptId": "attempt-1",
            "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": True},
        }
        resolved = types.resolve_context(explicit, self.ambient)
        self.assertEqual(resolved["attemptId"], "attempt-1")
        self.assertEqual(resolved["sessionId"], "session-1")
        self.assertTrue(resolved["correlationRef"]["verified"])
        for field in ("runId", "rootRunId", "sessionId"):
            broken = copy.deepcopy(explicit)
            broken[field] = "different"
            with self.subTest(field=field), self.assertRaises(types.Spec05Error) as caught:
                types.resolve_context(broken, self.ambient)
            self.assertEqual(caught.exception.code, types.CONFLICT_CODE)
        conflicting_ref = copy.deepcopy(explicit)
        conflicting_ref["correlationRef"]["id"] = "corr-2"
        with self.assertRaises(types.Spec05Error) as caught:
            types.resolve_context(conflicting_ref, self.ambient)
        self.assertEqual(caught.exception.code, types.CONFLICT_CODE)
        with self.assertRaises(types.Spec05Error):
            types.resolve_context(None, None)

    def test_ambient_only_explicit_only_and_untrusted_explicit(self):
        self.assertEqual(types.resolve_context(None, self.ambient), types.validate(self.ambient))
        explicit = {"runId": "run-2", "rootRunId": "run-2", "scopeRef": {
            "source": "host", "type": "scope", "id": "scope-1", "verified": True,
        }}
        only = types.resolve_context(explicit, None, untrusted_explicit=True)
        self.assertFalse(only["scopeRef"]["verified"])
        compatible = {"runId": "run-1", "rootRunId": "run-1", "scopeRef": {
            "source": "host", "type": "scope", "id": "scope-1", "verified": True,
        }}
        merged = types.resolve_context(compatible, self.ambient)
        self.assertEqual(merged["runId"], "run-1")
        self.assertIn("correlationRef", merged)
        with self.assertRaises(types.Spec05Error):
            types.resolve_context(explicit, self.ambient)

    def test_projection_strips_private_and_verified_fields(self):
        snapshot = types.validate(run_snapshot(
            actionId="action-1",
            attemptId="attempt-1",
            parentRunId="run-parent",
            domainRefs=[{"source": "ontovela", "type": "assertion", "id": "a-1", "verified": True}],
            causalLinks=[{"type": "observes", "target": {
                "source": "ontovela", "type": "receipt", "id": "r-1", "verified": True,
            }}],
        ))
        projected = types.project(snapshot)
        self.assertEqual(projected["specVersion"], "0.5.0")
        self.assertNotIn("scopeRef", projected)
        self.assertNotIn("domainRefs", projected)
        self.assertNotIn("verified", projected["correlationRef"])
        self.assertNotIn("verified", projected["causalLinks"][0]["target"])
        self.assertEqual(projected["attemptId"], "attempt-1")
        with_scope = types.project(snapshot, include_scope_ref=True, include_domain_refs=True)
        self.assertEqual(with_scope["scopeRef"]["id"], "scope-1")
        self.assertNotIn("verified", with_scope["scopeRef"])
        self.assertEqual(with_scope["domainRefs"][0]["id"], "a-1")


if __name__ == "__main__":
    unittest.main()
