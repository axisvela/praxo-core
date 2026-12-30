from __future__ import annotations

import copy
import json
import unittest

from scripts.validation import spec05_propagation as prop
from scripts.validation import spec05_types as types

TRACE_ID = "0123456789abcdef0123456789abcdef"
SPAN_ID = "0123456789abcdef"


class ObservationPropagationTests(unittest.TestCase):
    def test_traceparent_strict_validation(self):
        parsed = prop.validate_traceparent(f"00-{TRACE_ID}-{SPAN_ID}-01")
        self.assertEqual(parsed["traceId"], TRACE_ID)
        self.assertEqual(parsed["spanId"], SPAN_ID)
        self.assertTrue(parsed["sampled"])
        self.assertFalse(prop.validate_traceparent(f"00-{TRACE_ID}-{SPAN_ID}-00")["sampled"])
        bad_values = [
            "",
            f"00-{TRACE_ID.upper()}-{SPAN_ID}-01",
            f"00-{TRACE_ID}-{SPAN_ID.upper()}-01",
            f"00-{TRACE_ID}-{SPAN_ID}-0A",
            f"01-{TRACE_ID}-{SPAN_ID}-01",
            f"ff-{TRACE_ID}-{SPAN_ID}-01",
            f"00-{'0' * 32}-{SPAN_ID}-01",
            f"00-{TRACE_ID}-{'0' * 16}-01",
            f"00-{TRACE_ID}-{SPAN_ID}-01-extra",
            f"00-{TRACE_ID[:-1]}-{SPAN_ID}-01",
            None,
            123,
        ]
        for value in bad_values:
            with self.subTest(value=value), self.assertRaises(types.Spec05Error) as caught:
                prop.validate_traceparent(value)
            self.assertEqual(caught.exception.code, types.INVALID_CODE)

    def test_format_traceparent_rejects_invalid_hex(self):
        self.assertEqual(prop.format_traceparent(TRACE_ID, SPAN_ID), f"00-{TRACE_ID}-{SPAN_ID}-01")
        for args in (
            (TRACE_ID.upper(), SPAN_ID, "01"),
            ("0" * 32, SPAN_ID, "01"),
            (TRACE_ID, "0" * 16, "01"),
            (TRACE_ID, SPAN_ID, "1"),
            (TRACE_ID, SPAN_ID, "gg"),
        ):
            with self.subTest(args=args), self.assertRaises(types.Spec05Error):
                prop.format_traceparent(*args)

    def test_tracestate_limits_and_members(self):
        state = ",".join(f"v{i}=a" for i in range(32))
        parsed = prop.validate_tracestate(state)
        self.assertEqual(len(parsed), 32)
        self.assertEqual(parsed[0], {"key": "v0", "value": "a"})
        for bad in (
            "a=1,b=2,a=3",
            "a=",
            "=1",
            "a",
            "a=1,",
            "A=1",
            "a=1,".join([""] * 2),
            ",".join(f"v{i}=1" for i in range(33)),
            "a=" + "x" * 600,
            "a=1\x00",
        ):
            with self.subTest(bad=bad[:40]), self.assertRaises(types.Spec05Error):
                prop.validate_tracestate(bad)
        self.assertEqual(prop.validate_tracestate(None), [])

    def test_encode_and_decode_observation_headers_ignore_baggage(self):
        headers = prop.encode_observation(TRACE_ID, SPAN_ID, "01", "vendor=value,other=two")
        self.assertEqual(headers, {
            "traceparent": f"00-{TRACE_ID}-{SPAN_ID}-01",
            "tracestate": "vendor=value,other=two",
        })
        decoded = prop.decode_observation({
            "Traceparent": f"00-{TRACE_ID}-{SPAN_ID}-00",
            "Tracestate": "vendor=value",
            "baggage": "tenant=secret",
        })
        self.assertEqual(decoded["traceId"], TRACE_ID)
        self.assertEqual(decoded["spanId"], SPAN_ID)
        self.assertFalse(decoded["sampled"])
        self.assertEqual(decoded["tracestate"], "vendor=value")
        self.assertNotIn("baggage", decoded)
        self.assertNotIn("baggage", prop.encode_observation(TRACE_ID, SPAN_ID))
        with self.assertRaises(types.Spec05Error):
            prop.decode_observation({"tracestate": "vendor=value"})
        with self.assertRaises(types.Spec05Error):
            prop.decode_observation({"traceparent": f"00-{TRACE_ID}-{SPAN_ID}-01", "bad": "x\x01"})
        with self.assertRaises(types.Spec05Error):
            prop.encode_observation(traceparent=f"00-{TRACE_ID}-{SPAN_ID}-01", trace_id=TRACE_ID)


class EnvelopePropagationTests(unittest.TestCase):
    def snapshot(self, **changes):
        base = {
            "runId": "run-1",
            "rootRunId": "run-1",
            "parentRunId": "run-parent",
            "actionId": "action-1",
            "attemptId": "attempt-1",
            "sessionId": "session-1",
            "scopeRef": {"source": "host", "type": "scope", "id": "scope-1", "verified": True},
            "correlationRef": {"source": "host", "type": "correlation", "id": "corr-1", "verified": True},
            "sessionRef": {"source": "host", "type": "session", "id": "sess-1", "verified": True},
            "processRef": {"source": "rheovela", "type": "process", "id": "work-1", "verified": True},
            "checkpointRef": {"source": "store", "type": "checkpoint", "id": "ckpt-1", "version": "2", "verified": True},
            "domainRefs": [{"source": "ontovela", "type": "assertion", "id": "a-1", "verified": True}],
            "causalLinks": [{"type": "links-run", "target": {
                "source": "praxo-core", "type": "run", "id": "run-0", "verified": True,
            }}],
        }
        base.update(changes)
        return base

    def test_envelope_excludes_private_fields_and_verified_flags(self):
        envelope = prop.encode_envelope(self.snapshot())
        self.assertEqual(envelope["kind"], "praxo/correlation")
        self.assertEqual(envelope["version"], "0.5.0")
        self.assertEqual(envelope["runId"], "run-1")
        self.assertEqual(envelope["rootRunId"], "run-1")
        self.assertEqual(envelope["sessionId"], "session-1")
        for excluded in ("scopeRef", "attemptId", "parentRunId", "actionId"):
            self.assertNotIn(excluded, envelope)
        self.assertNotIn("verified", envelope["correlationRef"])
        self.assertNotIn("verified", envelope["sessionRef"])
        self.assertNotIn("verified", envelope["processRef"])
        self.assertNotIn("verified", envelope["checkpointRef"])
        self.assertNotIn("verified", envelope["domainRefs"][0])
        self.assertNotIn("verified", envelope["causalLinks"][0]["target"])
        self.assertEqual(envelope["checkpointRef"]["version"], "2")
        decoded = prop.decode_envelope(envelope)
        self.assertEqual(decoded["scopeRef"] if "scopeRef" in decoded else None, None)
        self.assertNotIn("attemptId", decoded)
        self.assertEqual(decoded["sessionRef"]["id"], "sess-1")
        self.assertEqual(decoded["domainRefs"][0]["id"], "a-1")
        self.assertEqual(decoded["causalLinks"][0]["target"]["id"], "run-0")

    def test_envelope_rejects_tampering_and_limits(self):
        envelope = prop.encode_envelope(self.snapshot())
        for bad in (
            envelope | {"kind": "other"},
            envelope | {"version": "0.4.0"},
            envelope | {"unknown": 1},
            {k: v for k, v in envelope.items() if k != "runId"},
            {k: v for k, v in envelope.items() if k != "rootRunId"},
            envelope | {"runId": None},
            "not-an-object",
        ):
            with self.subTest(bad=str(bad)[:40]), self.assertRaises(types.Spec05Error):
                prop.decode_envelope(bad)
        tampered = copy.deepcopy(envelope)
        tampered["correlationRef"]["verified"] = True
        tampered["correlationRef"]["type"] = "run"
        with self.assertRaises(types.Spec05Error):
            prop.decode_envelope(tampered)
        too_many_refs = self.snapshot(domainRefs=[
            {"source": "ontovela", "type": "assertion", "id": f"a-{i}"} for i in range(9)
        ])
        with self.assertRaises(types.Spec05Error):
            prop.encode_envelope(too_many_refs)
        too_many_links = self.snapshot(causalLinks=[
            {"type": "links-run", "target": {"source": "praxo-core", "type": "run", "id": f"r-{i}"}}
            for i in range(9)
        ])
        with self.assertRaises(types.Spec05Error):
            prop.encode_envelope(too_many_links)
        missing_root = self.snapshot()
        del missing_root["rootRunId"]
        with self.assertRaises(types.Spec05Error):
            prop.encode_envelope(missing_root)

    def test_worker_and_mcp_round_trip(self):
        snapshot = self.snapshot()
        encoded = prop.encode_worker(snapshot)
        self.assertIsInstance(encoded, str)
        self.assertLessEqual(len(encoded.encode("utf-8")), 4096)
        decoded = prop.decode_worker(encoded)
        self.assertEqual(decoded["runId"], "run-1")
        self.assertEqual(decoded["causalLinks"][0]["target"]["id"], "run-0")
        meta = prop.encode_mcp_meta(snapshot)
        self.assertEqual(list(meta), ["praxo.correlation/0.5.0"])
        self.assertEqual(prop.decode_mcp_meta(meta)["correlationRef"]["id"], "corr-1")
        self.assertEqual(prop.decode_mcp_meta({"other": 1, **meta})["runId"], "run-1")
        for bad in ("", "{bad", "[]", json.dumps({"kind": "x"})):
            with self.subTest(bad=bad), self.assertRaises(types.Spec05Error):
                prop.decode_worker(bad)
        for bad_meta in (None, [], {}, {"praxo.correlation/0.5.0": []}):
            with self.subTest(bad_meta=bad_meta), self.assertRaises(types.Spec05Error):
                prop.decode_mcp_meta(bad_meta)

    def test_adopt_worker_context_mints_local_identity_and_strips_trust(self):
        encoded = prop.encode_worker(self.snapshot())
        adopted = prop.adopt_worker_context(encoded, "run-new", session_id="session-2", host_scope_ref={
            "source": "host", "type": "scope", "id": "scope-new", "verified": True,
        })
        self.assertEqual(adopted["runId"], "run-new")
        self.assertEqual(adopted["rootRunId"], "run-new")
        self.assertEqual(adopted["sessionId"], "session-2")
        self.assertNotIn("parentRunId", adopted)
        self.assertEqual(adopted["scopeRef"]["id"], "scope-new")
        self.assertEqual(adopted["correlationRef"]["id"], "corr-1")
        self.assertFalse(adopted["correlationRef"]["verified"])
        self.assertEqual(adopted["checkpointRef"]["id"], "ckpt-1")
        self.assertFalse(adopted["domainRefs"][0]["verified"])
        link_types = [link["type"] for link in adopted["causalLinks"]]
        self.assertEqual(link_types, ["links-run", "links-run"])
        new_link = adopted["causalLinks"][-1]
        self.assertEqual(new_link["target"], {
            "source": "praxo-core", "type": "run", "id": "run-1", "verified": False,
        })
        self.assertFalse(adopted["causalLinks"][0]["target"]["verified"])
        with self.assertRaises(types.Spec05Error):
            prop.adopt_worker_context(encoded, "run-1")
        with self.assertRaises(types.Spec05Error):
            prop.adopt_worker_context(encoded, "run-2", host_scope_ref={
                "source": "host", "type": "process", "id": "not-scope",
            })
        meta = prop.encode_mcp_meta(self.snapshot())
        adopted_meta = prop.adopt_mcp_context(meta, "run-mcp")
        self.assertEqual(adopted_meta["runId"], "run-mcp")
        self.assertEqual(adopted_meta["rootRunId"], "run-mcp")
        self.assertEqual(adopted_meta["sessionId"], "session-1")
        self.assertEqual(adopted_meta["causalLinks"][-1]["type"], "links-run")

    def test_adopted_context_never_inherits_scope_or_attempt_or_verified(self):
        encoded = prop.encode_worker(self.snapshot())
        adopted = prop.adopt_worker_context(encoded, "run-child")
        self.assertNotIn("scopeRef", adopted)
        self.assertNotIn("attemptId", adopted)
        self.assertNotIn("actionId", adopted)
        self.assertNotIn("parentRunId", adopted)
        for key in ("correlationRef", "sessionRef", "processRef", "checkpointRef"):
            self.assertFalse(adopted[key]["verified"])
        self.assertTrue(all(not ref["verified"] for ref in adopted["domainRefs"]))
        self.assertTrue(all(not link["target"]["verified"] for link in adopted["causalLinks"]))


if __name__ == "__main__":
    unittest.main()
