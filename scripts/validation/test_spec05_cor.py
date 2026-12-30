from __future__ import annotations

import contextlib
import copy
import io
import json
from pathlib import Path
import unittest

from scripts.validation import spec05_cor as cor

ROOT = Path(__file__).resolve().parents[2]
PROPOSAL = ROOT / "spec/proposals/0.5.0"


class Spec05CorTests(unittest.TestCase):
    def setUp(self):
        self.fixture = json.loads((PROPOSAL / "cor.json").read_text(encoding="utf-8"))

    def test_all_24_cor_scenarios_pass_and_cover_requirements(self):
        self.assertEqual(cor.run_fixture(self.fixture, "cor.json"), 24)
        ids = [case["id"] for case in self.fixture["cases"]]
        self.assertEqual(ids, [f"COR-{index:02d}" for index in range(1, 25)])
        self.assertEqual(set(cor.SCENARIOS), {case["scenario"] for case in self.fixture["cases"]})
        self.assertIn("model-only", self.fixture["evidenceLevel"])
        self.assertIn("separate gates", self.fixture["evidenceLevel"])

    def test_otlp_scenario_does_not_claim_pass(self):
        otlp = next(case for case in self.fixture["cases"] if case["id"] == "COR-13")
        self.assertEqual(otlp["expect"]["status"], "not-run-in-core-model")

    def test_negative_mutation_and_unknown_scenario_fail(self):
        broken = copy.deepcopy(self.fixture)
        broken["cases"][0]["expect"]["distinct"] = False
        with self.assertRaisesRegex(AssertionError, "COR-01"):
            cor.run_fixture(broken, "mutated")

        broken = copy.deepcopy(self.fixture)
        broken["cases"][0]["scenario"] = "unknown"
        with self.assertRaisesRegex(ValueError, "unknown cor scenario"):
            cor.run_fixture(broken, "unknown")

        for bad in (
            [],
            {"specVersion": "0.4.0", "cases": []},
            {"specVersion": "0.5.0", "cases": []},
            {"specVersion": "0.5.0", "cases": [None]},
            {"specVersion": "0.5.0", "cases": [{"id": "", "scenario": "otel_off"}]},
            {"specVersion": "0.5.0", "cases": [
                {"id": "dup", "scenario": "otel_off", "input": {}, "expect": {}},
                {"id": "dup", "scenario": "otel_off", "input": {}, "expect": {}},
            ]},
        ):
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                cor.run_fixture(bad, "bad")

    def test_default_directory_and_cli_exit_codes(self):
        self.assertEqual(cor.default_directory(), PROPOSAL)
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            self.assertEqual(cor.main([]), 0)
        self.assertIn("passed: 24", stdout.getvalue())
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(cor.main(["--path", str(PROPOSAL / "missing.json")]), 1)


if __name__ == "__main__":
    unittest.main()
