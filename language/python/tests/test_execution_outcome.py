from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from praxo import (
    EFFECT_COMMITTED,
    EFFECT_NO_EFFECT,
    EFFECT_UNKNOWN,
    effects,
    metric_labels,
    metric_labels_from_error,
    outcome,
)
from praxo.classify import ErrorClass


class ExecutionOutcomeTests(unittest.TestCase):
    def test_effect_certainty_requires_explicit_evidence(self):
        self.assertEqual(effects().effect_certainty, EFFECT_UNKNOWN)
        self.assertFalse(effects(retry_safe=True).retry_authorized)
        self.assertEqual(
            effects(effect_verified=True).effect_certainty, EFFECT_COMMITTED
        )
        self.assertEqual(
            effects(pre_effect_verified=True).effect_certainty, EFFECT_NO_EFFECT
        )
        self.assertTrue(
            effects(effect_verified=True, retry_safe=True).retry_authorized
        )
        with self.assertRaises(ValueError):
            effects(effect_verified=True, pre_effect_verified=True)

    def test_outcome_state_reason_and_effect_are_independent(self):
        value = outcome(
            "failed",
            "AGENT_DEADLINE_EXCEEDED",
            effect_verified=True,
            retry_safe=True,
        )
        self.assertEqual(value.state, "failed")
        self.assertEqual(value.reason, "AGENT_DEADLINE_EXCEEDED")
        self.assertEqual(value.effect_certainty, EFFECT_COMMITTED)
        self.assertTrue(value.retry_authorized)
        with self.assertRaises(ValueError):
            outcome("invalid", "CODE")
        with self.assertRaises(ValueError):
            outcome("failed", None)
        with self.assertRaises(ValueError):
            outcome("completed", "OK")

    def test_metric_labels_are_bounded(self):
        labels = {
            "code": "AGENT_MAX_STEPS",
            "category": "resource",
            "operation": "run.execute",
        }
        self.assertEqual(metric_labels(labels), labels)
        self.assertEqual(
            metric_labels_from_error(
                ErrorClass("AGENT_MAX_STEPS", "resource", "run.execute")
            ),
            labels,
        )
        for extra in ("run_id", "session_id", "message", "tool_name", "url"):
            with self.subTest(extra=extra):
                with self.assertRaises(ValueError):
                    metric_labels(dict(labels, **{extra: "x"}))
        with self.assertRaises(ValueError):
            metric_labels({"code": "C", "category": "tool"})
        with self.assertRaises(ValueError):
            metric_labels({"code": "", "category": "tool", "operation": "tool.invoke"})


if __name__ == "__main__":
    unittest.main()
