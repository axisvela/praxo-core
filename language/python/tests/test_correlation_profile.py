from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import correlation as cr
from praxo.correlation_conformance import (
    run_cor_directory,
    run_directory,
    run_fixture,
)


class CorrelationProfileTest(unittest.TestCase):
    def test_old_correlation_exports_remain(self) -> None:
        correlation = cr.ExecutionCorrelation(
            "run-1", "run-1", "", "session-1"
        )
        self.assertEqual(correlation.run_id, "run-1")
        self.assertIsNone(cr.current_correlation())

    def test_all_native_vectors_and_cor_scenarios_pass(self) -> None:
        directory = (
            Path(__file__).resolve().parents[3]
            / "spec"
            / "contract-0.5.0"
        )
        self.assertEqual(run_directory(directory), 56)
        self.assertEqual(run_cor_directory(directory), 24)

    def test_error_model_and_snapshot_validation(self) -> None:
        with self.assertRaises(cr.CorrelationError) as caught:
            cr.validate_snapshot({"runId": "run-1", "tenantId": "x"})
        self.assertEqual(
            caught.exception.code, "AGENT_CORRELATION_INVALID"
        )
        self.assertEqual(
            cr.error_code(caught.exception), "AGENT_CORRELATION_INVALID"
        )
        with self.assertRaises(cr.CorrelationError) as conflict:
            cr.resolve_context(
                {"runId": "run-1", "rootRunId": "run-1"},
                {"runId": "run-2", "rootRunId": "run-2"},
            )
        self.assertEqual(
            conflict.exception.code, "AGENT_CORRELATION_CONFLICT"
        )

    def test_transitions_projection_and_causal_validation(self) -> None:
        root = cr.start_run(
            None,
            "run-root",
            session_id="session-1",
            host={
                "scopeRef": {
                    "source": "host",
                    "type": "scope",
                    "id": "scope-1",
                    "verified": True,
                }
            },
        )
        self.assertEqual(root.runId, "run-root")
        child = cr.start_run(root, "run-child")
        self.assertEqual(child.parentRunId, "run-root")
        self.assertEqual(child.rootRunId, "run-root")
        action = cr.start_action(child, "action-1")
        attempt = cr.start_attempt(action, "attempt-1")
        self.assertEqual(attempt.attemptId, "attempt-1")
        linked = cr.add_causal_link(
            attempt,
            {
                "type": "authorized-by",
                "target": {
                    "source": "aegivela",
                    "type": "policyDecision",
                    "id": "dec-1",
                    "verified": True,
                },
            },
            True,
        )
        self.assertFalse(linked.causalLinks[0].target.verified)
        projected = cr.project(linked, include_scope_ref=True)
        self.assertEqual(projected.specVersion, "0.5.0")
        self.assertNotIn("verified", projected.scopeRef)
        retry = cr.authorize_retry({"effectCertainty": "unknown"})
        self.assertFalse(retry.allowRetry)
        resumed = cr.resume_run(
            root,
            "run-resumed",
            checkpoint_ref={
                "source": "store",
                "type": "checkpoint",
                "id": "ckpt-1",
            },
        )
        self.assertEqual(
            [link.type for link in resumed.causalLinks],
            ["resume-of", "resume-of"],
        )
        self.assertNotIn("scopeRef", resumed)

    def test_propagation_and_context_adoption(self) -> None:
        headers = cr.encode_observation(
            trace_id="0123456789abcdef0123456789abcdef",
            span_id="0123456789abcdef",
            flags="01",
            tracestate="vendor=value",
        )
        decoded = cr.decode_observation(
            {**headers, "baggage": "tenant=secret"}
        )
        self.assertTrue(decoded.sampled)
        self.assertEqual(decoded.tracestate, "vendor=value")
        self.assertNotIn("baggage", decoded)
        with self.assertRaises(cr.CorrelationError):
            cr.validate_traceparent(
                "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01"
            )
        snapshot = cr.start_run(None, "run-parent", session_id="s-1")
        worker = cr.encode_worker(snapshot)
        adopted = cr.adopt_worker_context(
            worker,
            "run-local",
            "s-local",
            {
                "source": "host",
                "type": "scope",
                "id": "scope-local",
                "verified": True,
            },
        )
        self.assertEqual(adopted.runId, "run-local")
        self.assertEqual(adopted.rootRunId, "run-local")
        self.assertTrue(adopted.scopeRef.verified)
        self.assertEqual(adopted.causalLinks[0].type, "links-run")
        meta = cr.encode_mcp_meta(snapshot)
        self.assertEqual(cr.decode_mcp_meta(meta).runId, "run-parent")
        with cr.use_snapshot(snapshot) as active:
            self.assertEqual(cr.current_snapshot().runId, active.runId)
        self.assertIsNone(cr.current_snapshot())

    def test_product_mappings_and_identity_separation(self) -> None:
        first = cr.map_eidovela_context(
            {
                "issuer": "https://idp-a.example",
                "namespace": "ns-a",
                "subjectRef": {"id": "agent-1"},
            },
            "v3",
        )
        second = cr.map_eidovela_context(
            {
                "issuer": "https://idp-b.example",
                "namespace": "ns-b",
                "subjectRef": {"id": "agent-1"},
            },
            "v3",
        )
        self.assertNotEqual(
            first.principalRef.id, second.principalRef.id
        )
        with self.assertRaises(cr.CorrelationError):
            cr.map_eidovela_context(
                {
                    "issuer": "idp",
                    "namespace": "ns",
                    "tenant_id": "legacy",
                    "subjectRef": "user-1",
                },
                "v3",
            )
        effect = cr.map_ontovela_effect(
            {
                "effectId": "effect-1",
                "stateKind": "simulated",
                "evidenceRef": {
                    "source": "kelivela",
                    "type": "receipt",
                    "id": "rcpt-1",
                    "verified": True,
                },
            }
        )
        self.assertEqual(effect.effectRef.type, "effect")
        self.assertFalse(effect.evidenceRef.verified)
        self.assertEqual(
            cr.map_kelivela_record(
                {"kind": "operation", "id": "op-1"}
            ).ref.type,
            "operation",
        )

    def test_new_id_is_uuidv4(self) -> None:
        value = cr.new_id()
        self.assertRegex(
            value,
            r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$",
        )
        self.assertNotEqual(value, cr.new_id())

    def test_runner_rejects_mutated_fixture(self) -> None:
        fixture = {
            "specVersion": "0.5.0",
            "cases": [
                {
                    "id": "case-1",
                    "op": "authorize_retry",
                    "input": {"effectCertainty": "committed"},
                    "expect": {
                        "ok": True,
                        "result": {
                            "allowRetry": False,
                            "reason": "committed-effect",
                        },
                    },
                }
            ],
        }
        self.assertEqual(run_fixture(fixture, "inline"), 1)
        fixture["cases"][0]["expect"]["result"]["allowRetry"] = True
        with self.assertRaises(AssertionError):
            run_fixture(fixture, "inline")


if __name__ == "__main__":
    unittest.main()
