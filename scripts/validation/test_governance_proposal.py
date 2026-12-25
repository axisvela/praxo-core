from __future__ import annotations

import json
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
ACTIVE = ROOT / "spec/contract-0.4.0"
FIXTURE = ACTIVE / "governance.json"
CANDIDATE = ROOT / "spec/testdata/governance-candidate.json"


class GovernanceActiveFixtureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = json.loads(FIXTURE.read_text(encoding="utf-8"))
        cls.candidate = json.loads(CANDIDATE.read_text(encoding="utf-8"))

    def test_fixture_is_active_and_targets_0_4_0(self):
        self.assertEqual(self.data["status"], "active")
        self.assertEqual(self.data["baseSpecVersion"], "0.3.0")
        self.assertEqual(self.data["targetSpecVersion"], "0.4.0")
        self.assertNotEqual(self.candidate["group"], self.data["proposal"])

    def test_common_and_seam_vectors_are_split(self):
        self.assertEqual(
            self.data["seams"]["on-tool-call"]["applicability"], ["go"]
        )
        ids = [vector["id"] for vector in self.data["vectors"]]
        self.assertEqual(len(ids), len(set(ids)))
        common = [v for v in self.data["vectors"] if v["scope"] == "common"]
        seams = [v for v in self.data["vectors"] if v["scope"] == "seam"]
        self.assertEqual(len(common), 11)
        self.assertTrue(any("approvalCallbackPatch" in v for v in common))
        self.assertTrue(all("requiresSeam" not in v for v in common))
        self.assertEqual(
            [v["requiresSeam"] for v in seams], ["on-tool-call"]
        )
        for vector in self.data["vectors"]:
            expect = vector["expect"]
            outcomes = expect.get("acceptedOutcomes", [expect])
            for outcome in outcomes:
                if outcome.get("error"):
                    self.assertIn("errorCode", outcome)
                self.assertLessEqual(outcome.get("toolInvocations", 0), 1)
        mutation = next(
            v for v in self.data["vectors"] if v.get("approvalCallbackPatch")
        )
        self.assertEqual(
            [o["name"] for o in mutation["expect"]["acceptedOutcomes"]],
            ["fail-closed", "approved-original-once"],
        )

    def test_negative_cases_keep_reference_and_component_coverage_separate(self):
        cases = {item["id"]: item for item in self.data["negativeCases"]}
        self.assertEqual(
            set(cases),
            {
                "trust.memory-role-untrusted",
                "delegation.queued-cancel-zero-effects",
                "delegation.scope-narrowing-denied",
                "delegation.shared-budget-depth-denied",
            },
        )
        self.assertEqual(
            cases["trust.memory-role-untrusted"]["status"],
            "reference-implemented",
        )
        for evidence in cases["trust.memory-role-untrusted"]["evidence"]:
            self.assertTrue((ROOT / evidence).is_file(), evidence)
        self.assertEqual(
            cases["delegation.queued-cancel-zero-effects"]["status"],
            "reference-implemented",
        )
        for evidence in cases["delegation.queued-cancel-zero-effects"]["evidence"]:
            self.assertTrue((ROOT / evidence).is_file(), evidence)
        for key in (
            "delegation.scope-narrowing-denied",
            "delegation.shared-budget-depth-denied",
        ):
            self.assertEqual(cases[key]["status"], "covered-by-component")
            self.assertNotIn("blocker", cases[key])
            self.assertNotIn("dependsOn", cases[key])
            covered = cases[key]["coveredBy"]
            self.assertEqual(covered, "spec/contract-0.4.0/delegation.json")
            self.assertTrue((ROOT / covered).is_file(), covered)

    def test_active_component_docs_state_scope_and_applicability(self):
        text = (ACTIVE / "README.md").read_text(encoding="utf-8")
        for marker in (
            "active",
            "on-tool-call",
            "GOV4-01",
            "CONFIG4-01",
            "MCP4-01",
            "DELEG4-01",
            "approved-original-once",
            "SubagentManager",
        ):
            self.assertIn(marker, text)


if __name__ == "__main__":
    unittest.main()
