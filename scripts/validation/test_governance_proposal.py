from __future__ import annotations

import json
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
PROPOSAL = ROOT / "spec/proposals/governance"
FIXTURE = PROPOSAL / "v1.json"
CANDIDATE = ROOT / "spec/testdata/governance-candidate.json"


class GovernanceProposalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = json.loads(FIXTURE.read_text(encoding="utf-8"))
        cls.candidate = json.loads(CANDIDATE.read_text(encoding="utf-8"))

    def test_proposal_is_not_active_and_targets_next_contract(self):
        self.assertEqual(self.data["status"], "proposed")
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

    def test_negative_cases_keep_reference_and_deferred_separate(self):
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
            self.assertEqual(cases[key]["status"], "specified")
            self.assertEqual(cases[key]["blocker"], "native_and_artifact_acceptance")
            self.assertEqual(cases[key]["dependsOn"], "DELEG-02")

    def test_proposal_docs_state_activation_gate(self):
        text = (PROPOSAL / "README.md").read_text(encoding="utf-8")
        for marker in (
            "not an active contract group",
            "on-tool-call",
            "Go, Python, TypeScript, and Java",
            "approved-original-once",
            "SPEC_VERSION",
            "published-artifact claims",
        ):
            self.assertIn(marker, text)


if __name__ == "__main__":
    unittest.main()
