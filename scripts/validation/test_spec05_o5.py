from __future__ import annotations

import unittest

from scripts.validation import spec05_o5 as o5


class O5ProjectionTests(unittest.TestCase):
    def test_timeline_dedupes_deliveries_and_preserves_unknowns(self):
        events = [
            {"source": "harmovela", "event_id": "e-1", "occurred_at": "2026-01-01T00:00:00Z",
             "state_kind": "observed", "effect_certainty": "committed"},
            {"source": "harmovela", "event_id": "e-1", "occurred_at": "2026-01-01T00:00:00Z",
             "state_kind": "observed", "effect_certainty": "committed"},
            {"source": "kelivela", "event_id": "e-2", "state_kind": "reported"},
        ]
        timeline = o5.project_timeline(events)
        self.assertEqual(len(timeline["entries"]), 2)
        self.assertEqual(timeline["deliveryAttempts"], 3)
        self.assertEqual(timeline["unknownTimes"], 1)
        next(item for item in timeline["entries"] if item["eventRef"]["source"] == "harmovela")["duplicateDeliveries"]
        analytics = o5.project_analytics(events)
        self.assertEqual(analytics["uniqueEvents"], 2)
        self.assertEqual(analytics["duplicateDeliveries"], 1)
        self.assertEqual(analytics["unknownEffectCertainty"], 1)
        self.assertEqual(analytics["byEffectCertainty"], {"committed": 1, "unknown": 1})

    def test_world_evidence_attaches_without_inference(self):
        events = [
            {"source": "harmovela", "event_id": "e-1", "occurred_at": "2026-01-01T00:00:00Z"},
            {"source": "kelivela", "event_id": "e-2"},
        ]
        assertions = [
            {"source": "ontovela", "id": "a-1", "state_kind": "predicted",
             "event_ref": {"source": "harmovela", "id": "e-1"}},
        ]
        timeline = o5.project_timeline(events, assertions)
        first = timeline["entries"][0]
        self.assertEqual(len(first["evidence"]), 1)
        self.assertEqual(first["evidence"][0]["stateKind"], "predicted")
        analytics = o5.project_analytics(events, assertions)
        self.assertEqual(analytics["evidenceCounts"], {"predicted": 1})
        self.assertEqual(analytics["byStateKind"], {"unknown": 2})
