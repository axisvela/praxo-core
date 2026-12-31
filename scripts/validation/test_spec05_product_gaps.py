from __future__ import annotations

import unittest

from scripts.validation import spec05_mapping as mapping
from scripts.validation import spec05_types as types


class ProductMapperGapTests(unittest.TestCase):
    def test_eidovela_v3_full_context_and_autonomous_subject_optional(self):
        full = mapping.map_eidovela_context({
            "issuer": "https://idp.example",
            "namespace": "ns-1",
            "agentRef": "agent-ref-1",
            "agentId": "agent-1",
            "agentClass": "service",
            "registryClass": "registry-service",
            "identityType": "interactive",
            "subjectRef": {"id": "user-1"},
            "agentState": "active",
            "identityState": "active",
            "agentEpoch": 2,
            "identityEpoch": 3,
            "tokenable": True,
            "instance": {
                "instanceId": "inst-1",
                "agentId": "agent-1",
                "state": "active",
                "generation": 4,
                "tokenable": True,
            },
        }, "v3")
        self.assertEqual(full["agentRef"], "agent-ref-1")
        self.assertEqual(full["registryClass"], "registry-service")
        self.assertEqual(full["agentEpoch"], 2)
        self.assertEqual(full["identityEpoch"], 3)
        self.assertEqual(full["instance"]["generation"], 4)
        self.assertEqual(full["principalRef"]["id"], "https://idp.example:ns-1:user-1")

        autonomous = mapping.map_eidovela_context({
            "issuer": "https://idp.example",
            "namespace": "ns-1",
            "agentRef": "agent-ref-2",
            "agentId": "agent-2",
            "identityType": "autonomous",
            "agentEpoch": 1,
            "identityEpoch": 1,
        }, "v3")
        self.assertNotIn("principalRef", autonomous)
        self.assertEqual(autonomous["agentId"], "agent-2")

        with self.assertRaises(types.Spec05Error):
            mapping.map_eidovela_context({
                "issuer": "https://idp.example",
                "namespace": "ns-1",
                "identityType": "autonomous",
            }, "v3")
        with self.assertRaises(types.Spec05Error):
            mapping.map_eidovela_context({
                "issuer": "https://idp.example",
                "namespace": "ns-1",
                "identityType": "interactive",
            }, "v3")

    def test_aegivela_evaluation_and_trace_naming(self):
        evaluation = mapping.map_aegivela_record({
            "kind": "policyEvaluation",
            "evaluationId": "eval-1",
            "policyVersion": "v2",
        })
        self.assertEqual(evaluation["ref"], {
            "source": "aegivela", "type": "policyEvaluation", "id": "eval-1", "verified": False,
        })
        decision = mapping.map_aegivela_record({
            "kind": "policyDecision",
            "decisionId": "dec-1",
            "policyEvaluationId": "eval-1",
            "traceId": "not-w3c",
        })
        self.assertEqual(decision["ref"]["id"], "dec-1")
        self.assertEqual(decision["evaluationRef"]["id"], "eval-1")
        with self.assertRaises(types.Spec05Error):
            mapping.map_aegivela_record({
                "kind": "policyDecision", "id": "dec-1",
                "trace_id": "a", "traceId": "b",
            })

    def test_symbivela_source_aware_approval_and_human_context_digest(self):
        approval = mapping.map_symbivela_record({
            "kind": "approval",
            "approval_id": "appr-1",
            "source_system": "aegivela",
            "source_ref": "aeg-approval-7",
        })
        self.assertEqual(approval, {
            "source": "aegivela", "type": "approval", "id": "aeg-approval-7", "verified": False,
        })
        human = mapping.map_symbivela_record({
            "kind": "humanDecision",
            "decision_id": "hd-1",
            "context_digest": "sha256:abc",
        })
        self.assertEqual(human["ref"]["id"], "hd-1")
        self.assertEqual(human["contextDigest"], "sha256:abc")

    def test_rheovela_work_item_lease_and_ordering_boundaries(self):
        item = mapping.map_rheovela_record({
            "kind": "workItem",
            "work_item_id": "wi-1",
            "lease": {"token": "secret", "fencingToken": "f-9"},
        })
        self.assertEqual(item["ref"]["id"], "wi-1")
        self.assertNotIn("secret", str(item))
        self.assertNotIn("f-9", str(item))
        event = mapping.map_rheovela_record({
            "kind": "event",
            "id": "ev-1",
            "stream_id": "s-1",
            "lamport_clock": 12,
            "wall_time": "2026-01-01T00:00:00Z",
        })
        self.assertEqual(event["lamportClock"], 12)
        self.assertEqual(event["streamId"], "s-1")

    def test_harmovela_envelope_fields_and_delivery_ack_not_effect(self):
        result = mapping.map_harmovela_envelope({
            "id": "env-1",
            "source": "symbivela",
            "session_id": "s-1",
            "task_id": "t-1",
            "delivery": {"mode": "at_least_once", "sequence": 4, "ack": True},
            "source_trust": "signed",
            "evidence_chain": [{"source": "kelivela", "id": "rcpt-1"}],
        })
        self.assertEqual(result["task_id"], "t-1")
        self.assertEqual(result["sourceTrust"], "signed")
        self.assertNotIn("effectRef", result)
        with self.assertRaises(types.Spec05Error):
            mapping.map_harmovela_envelope({
                "id": "env-2", "source": "x",
                "delivery": {"mode": "invalid"},
            })

    def test_kelivela_stop_evidence_and_outcome_unknown(self):
        unknown = mapping.map_kelivela_record({
            "kind": "operation",
            "id": "op-1",
            "state": "outcome_unknown",
            "stopEvidence": "process_exit",
        })
        self.assertEqual(unknown["effectCertainty"], "unknown")
        self.assertTrue(unknown["outcomeUnknown"])
        self.assertFalse(unknown["retryAuthorized"])
        canceled = mapping.map_kelivela_record({
            "kind": "operation", "id": "op-2", "state": "canceled",
            "stopEvidence": "not_started",
        })
        self.assertEqual(canceled["effectCertainty"], "not-started")
        with self.assertRaises(types.Spec05Error):
            mapping.map_kelivela_record({
                "kind": "operation", "id": "op-3",
                "state": "outcome_unknown", "effectCertainty": "committed",
            })

    def test_ontovela_wire_aliases_and_no_default_observed(self):
        assertion = mapping.map_ontovela_assertion({
            "id": "assert-1",
            "source": "sensor-1",
            "state_kind": "observed",
            "source_verified": True,
            "source_class": "independent-observer",
            "evidence_ref": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"},
            "as_of": "2026-01-01T00:00:00Z",
            "as_known": "2026-01-01T00:01:00Z",
        })
        self.assertEqual(assertion["stateKind"], "observed")
        self.assertEqual(assertion["asOf"], "2026-01-01T00:00:00Z")
        with self.assertRaises(types.Spec05Error):
            mapping.map_ontovela_effect({
                "effect_id": "effect-1",
                "evidence_ref": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"},
            })
        with self.assertRaises(types.Spec05Error):
            mapping.map_ontovela_effect({
                "effect_id": "effect-1",
                "state_kind": "predicted",
                "stateKind": "observed",
                "evidence_ref": {"source": "kelivela", "type": "receipt", "id": "rcpt-1"},
            })
