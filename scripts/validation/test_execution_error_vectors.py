from copy import deepcopy
import json
from pathlib import Path
import re
import unittest

try:
    from scripts.validation.execution_error_classify import (
        ClassificationError,
        classify,
        effects,
        metric_labels,
        project,
    )
except ModuleNotFoundError:
    from execution_error_classify import (
        ClassificationError,
        classify,
        effects,
        metric_labels,
        project,
    )


ROOT = Path(__file__).resolve().parents[2]
CATALOG = ROOT / "spec/execution/errors.json"
VECTORS = ROOT / "spec/execution/error-vectors.json"
COVERAGE = {"cancellation", "cause", "privacy", "deadline", "effects", "metrics", "precedence", "unknown-remote"}
SECRET = re.compile(
    r"(?i)(?:api[_-]?key|password|secret|authorization)\s*[=:]\s*\S+|"
    r"Bearer\s+[A-Za-z0-9._-]+|-----BEGIN [A-Z ]*PRIVATE KEY-----|"
    r"[\w.-]+@[\w.-]+|https?://[^\s\"]+|[\w-]+\.internal\b"
)


class ExecutionErrorVectorTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
        cls.fixture = json.loads(VECTORS.read_text(encoding="utf-8"))
        cls.codes = {row["code"]: row for row in cls.catalog["codes"]}
        cls.boundaries = {row["boundary"]: row for row in cls.catalog["boundaries"]}

    def test_fixture_is_proposal_only(self):
        self.assertEqual(self.fixture["status"], "active")
        self.assertEqual(self.fixture["baseSpecVersion"], "0.3.0")
        self.assertEqual(self.fixture["kind"], "execution-error-vectors")
        self.assertIn("Execution classification vectors", self.fixture["scope"])

    def test_every_vector_classifies_as_expected(self):
        self.assertTrue(self.fixture["vectors"])
        for vector in self.fixture["vectors"]:
            with self.subTest(vector=vector["id"]):
                self.assertEqual(classify(self.catalog, vector["input"]), vector["expect"])
                expected = vector["expect"]
                self.assertIn(expected["code"], self.codes)
                self.assertEqual(self.codes[expected["code"]]["category"], expected["category"])
                self.assertIn(expected["operation"], self.codes[expected["code"]]["operations"])

    def test_referenced_boundaries_and_known_codes_exist(self):
        def walk(item):
            if "boundary" in item:
                self.assertIn(item["boundary"], self.boundaries)
            if "knownCode" in item:
                self.assertIn(item["knownCode"], self.codes)
            if "primary" in item:
                walk(item["primary"])
            for secondary in item.get("secondary", []):
                walk(secondary)

        for vector in self.fixture["vectors"]:
            with self.subTest(vector=vector["id"]):
                walk(vector["input"])

    def test_coverage_is_complete_and_finite(self):
        observed = set()
        for vector in self.fixture["vectors"]:
            tags = set(vector.get("coverage", []))
            self.assertTrue(tags <= COVERAGE, tags - COVERAGE)
            observed |= tags
        self.assertEqual(observed, COVERAGE)
        self.assertEqual(set(self.fixture["requiredCoverage"]), COVERAGE)

    def test_every_catalog_boundary_classifies(self):
        for row in self.catalog["boundaries"]:
            with self.subTest(boundary=row["boundary"]):
                if row["boundary"] in {"cancel", "deadline", "abort"}:
                    with self.assertRaises(ClassificationError):
                        classify(self.catalog, {"failure": "unclassified", "boundary": row["boundary"]})
                    continue
                got = classify(
                    self.catalog,
                    {"failure": "unclassified", "boundary": row["boundary"]},
                )
                self.assertEqual(got["code"], row["code"])
                self.assertEqual(got["operation"], row["operation"])

    def test_cancellation_mapping_is_conditional(self):
        vector = self._vector("cancel-not-accepted-by-execution")
        accepted = deepcopy(vector["input"])
        accepted["executionAcceptsCancellation"] = True
        self.assertEqual(classify(self.catalog, accepted)["code"], "AGENT_CANCELLED")
        self.assertEqual(classify(self.catalog, vector["input"])["code"], "TOOL_INVOCATION_FAILED")

    def test_deadline_mapping_is_conditional(self):
        vector = self._vector("nested-deadline-not-proven")
        owned = deepcopy(vector["input"])
        owned["deadlineOwnedByExecution"] = True
        self.assertEqual(classify(self.catalog, owned)["code"], "AGENT_DEADLINE_EXCEEDED")
        self.assertEqual(classify(self.catalog, vector["input"])["code"], "AGENT_MODEL_FAILED")

    def test_precedence_ignores_secondary_failure(self):
        vector = self._vector("precedence-primary-survives")
        reordered = deepcopy(vector["input"])
        reordered["secondary"] = [{"failure": "callback-own", "boundary": "sink-failure"}]
        self.assertEqual(classify(self.catalog, reordered), vector["expect"])

    def test_context_cannot_be_inferred_from_boundary(self):
        for item in (
            {"failure": "native-cancellation", "boundary": "cancel"},
            {"failure": "native-deadline", "boundary": "deadline"},
            {"failure": "generic-timeout", "boundary": "deadline"},
            {"failure": "known-framework-code", "knownCode": "MODEL_RESPONSE"},
            {"failure": "known-framework-code", "knownCode": "UNKNOWN"},
        ):
            with self.subTest(item=item), self.assertRaises(ClassificationError):
                classify(self.catalog, item)

    def test_arbitrary_code_does_not_establish_identity(self):
        got = classify(self.catalog, {"failure": "unclassified", "boundary": "tool-failure", "knownCode": "AGENT_CANCELLED"})
        self.assertEqual(got["code"], "TOOL_INVOCATION_FAILED")

    def test_projection_rejects_unbounded_classification(self):
        for code, category, operation in (
            ("UNKNOWN", "internal", "run.execute"),
            ("EXECUTION_INTERNAL", "message", "run.execute"),
            ("EXECUTION_INTERNAL", "internal", "unbounded"),
        ):
            with self.subTest(code=code, category=category, operation=operation), self.assertRaises(ClassificationError):
                project(self.catalog, dict(code=code, category=category, operation=operation))

    def test_unknown_boundary_is_rejected(self):
        with self.assertRaises(ClassificationError):
            classify(self.catalog, {"failure": "unclassified", "boundary": "not-a-boundary"})

    def test_privacy_projection_excludes_local_details(self):
        vector = self._vector("privacy-default-projection")
        result = classify(self.catalog, vector["input"])
        result.update(
            {
                "message": "provider echoed a secret",
                "cause": "context.DeadlineExceeded",
                "arguments": {"token": "placeholder"},
                "credentials": "placeholder",
                "providerBody": "placeholder",
                "remoteCode": "REMOTE-42",
            }
        )
        projected = project(self.catalog, result)
        self.assertEqual(set(projected), set(self.catalog["projection"]["defaultFields"]))
        serialized = json.dumps(projected)
        for field in self.catalog["projection"]["localOnly"]:
            self.assertNotIn(field, serialized)

    def test_fixture_has_no_secrets_or_private_endpoints(self):
        text = VECTORS.read_text(encoding="utf-8")
        self.assertIsNone(SECRET.search(text))

    def test_effects_are_evidence_based_and_never_inferred_from_code(self):
        observed = 0
        for vector in self.fixture["vectors"]:
            if "expectEffects" not in vector:
                continue
            observed += 1
            with self.subTest(vector=vector["id"]):
                self.assertEqual(effects(vector["input"]), vector["expectEffects"])
        self.assertGreater(observed, 0)
        for item in (
            {"failure": "native-cancellation", "boundary": "cancel", "executionAcceptsCancellation": True},
            {"failure": "native-deadline", "boundary": "deadline", "deadlineOwnedByExecution": True},
            {"failure": "known-framework-code", "knownCode": "AGENT_MAX_STEPS", "boundary": "step-limit"},
        ):
            with self.subTest(item=item):
                result = effects(item)
                self.assertEqual(result["effectCertainty"], "unknown")
                self.assertFalse(result["retryAuthorized"])

    def test_effect_evidence_conflict_is_rejected(self):
        with self.assertRaises(ClassificationError):
            effects({"effectVerified": True, "preEffectVerified": True})

    def test_metric_labels_are_bounded(self):
        observed = 0
        for vector in self.fixture["vectors"]:
            if "expectMetricLabels" not in vector:
                continue
            observed += 1
            with self.subTest(vector=vector["id"]):
                self.assertEqual(
                    metric_labels(self.catalog, vector["expectMetricLabels"]),
                    vector["expectMetricLabels"],
                )
        self.assertGreater(observed, 0)
        for extra in (
            {"runId": "r1"},
            {"message": "secret"},
            {"tool": "charge"},
            {"url": "https://x"},
            {"cause": "c"},
        ):
            with self.subTest(label=extra):
                with self.assertRaises(ClassificationError):
                    metric_labels(
                        self.catalog,
                        {"code": "AGENT_MAX_STEPS", "category": "resource", "operation": "run.execute", **extra},
                    )
        with self.assertRaises(ClassificationError):
            metric_labels(self.catalog, {"code": "AGENT_MAX_STEPS", "operation": "run.execute"})

    def _vector(self, identifier):
        for vector in self.fixture["vectors"]:
            if vector["id"] == identifier:
                return vector
        self.fail(f"missing vector {identifier}")


if __name__ == "__main__":
    unittest.main()
