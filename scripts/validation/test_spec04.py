import copy
import json
from pathlib import Path
import re
import unittest

import asyncio

from scripts.validation.spec04_delegation import DelegationModel, evaluate
from scripts.validation.spec04_config import evaluate as evaluate_config, finite
from scripts.validation.spec04_native_python import replay_case


ROOT = Path(__file__).resolve().parents[2]
PROPOSAL = ROOT / "spec/proposals/0.4.0"


class Spec04Tests(unittest.TestCase):
    def setUp(self):
        self.contract = json.loads((PROPOSAL / "contract.json").read_text(encoding="utf-8"))
        self.fixture = json.loads((PROPOSAL / "delegation.json").read_text(encoding="utf-8"))

    def test_catalog_preserves_active_contract_and_unbound_candidate(self):
        catalog = json.loads((ROOT / "spec/contract-versions.json").read_text(encoding="utf-8"))
        self.assertEqual((ROOT / "spec/SPEC_VERSION").read_text().strip(), "0.3.0")
        self.assertEqual(catalog["versions"]["0.4.0"], {
            "status": "proposed", "proposal": "proposals/0.4.0/README.md"
        })
        bindings = json.loads((ROOT / "spec/implementation-bindings.json").read_text())
        self.assertTrue(all(group["specVersion"] != "0.4.0" for group in bindings["releaseGroups"]))

    def test_candidate_scope_and_requirements_are_complete(self):
        self.assertEqual(self.contract["status"], "proposed")
        self.assertEqual(self.contract["baseSpecVersion"], "0.3.0")
        self.assertEqual(self.contract["targetSpecVersion"], "0.4.0")
        self.assertEqual(
            [item["id"] for item in self.contract["components"]],
            ["governance", "portable-configuration", "governed-delegation"]
        )
        declared = [
            requirement for item in self.contract["components"]
            for requirement in item["requirements"]
        ]
        text = (PROPOSAL / "README.md").read_text(encoding="utf-8")
        rows = re.findall(r"^\| ((?:GOV4|CONFIG4|MCP4|DELEG4)-\d+) \|", text, re.MULTILINE)
        self.assertEqual(rows, declared)
        self.assertEqual(len(declared), len(set(declared)))
        for item in self.contract["components"]:
            self.assertEqual(item["nativeAcceptance"], "pending")
            self.assertEqual(item["artifactAcceptance"], "pending")
            for relative in item["fixtures"]:
                self.assertTrue((ROOT / relative).is_file(), relative)
            for evidence in item.get("sourceEvidence", {}).values():
                self.assertEqual(evidence["status"], "partial")
                for relative in evidence["nativeTests"]:
                    self.assertTrue((ROOT / relative).is_file(), relative)

    def test_bilingual_docs_keep_candidate_and_evidence_boundaries(self):
        for prefix in ("", "zh-CN/"):
            page = (ROOT / "docs" / prefix / "reference/contract-0-4.md").read_text(encoding="utf-8")
            baseline = (ROOT / "docs" / prefix / "project/evaluation/maintenance-baseline.md").read_text(encoding="utf-8")
            for marker in ("0.3.0", "0.4.0", "GOV4-01", "CONFIG4-01", "MCP4-01", "DELEG4-01"):
                self.assertIn(marker, page)
            for number in range(1, 10):
                self.assertIn(f"STAB-0{number}", baseline)
            self.assertIn("9c6644d6b25051eb0524cc2833df91072714c47fdd56a75d2deb6aaf2e712c44", baseline)
            self.assertIn("scripts.release.java_service_desk_candidate", baseline)

    def test_delegation_trace_expectations(self):
        self.assertEqual(self.fixture["evidenceLevel"], "specification-model-and-native-boundaries")
        ids = [case["id"] for case in self.fixture["cases"]]
        self.assertEqual(len(ids), len(set(ids)))
        covered = set()
        for case in self.fixture["cases"]:
            with self.subTest(case=case["id"]):
                actual = evaluate(self.fixture["root"], case)
                self.assertEqual(actual["outcomes"], [step["expect"] for step in case["steps"]])
                self.assertEqual(actual["effects"], case["expect"]["effects"])
                self.assertEqual(actual["consumed"], case["expect"]["consumed"])
                covered.update(case["requirements"])
        self.assertEqual(covered, {f"DELEG4-0{i}" for i in range(1, 7)})

    def test_python_native_boundaries_match_model_and_trace_expectations(self):
        for case in self.fixture["cases"]:
            with self.subTest(case=case["id"]):
                native = asyncio.run(replay_case(self.fixture["root"], case))
                expected = evaluate(self.fixture["root"], case)
                expected_consumed = [expected["consumed"][key] for key in ("childRuns", "modelCalls", "toolCalls")]
                self.assertEqual(native["outcomes"], [step["expect"] for step in case["steps"]])
                self.assertEqual(native["consumed"], expected_consumed)
                self.assertEqual(native["effects"], expected["effects"])

    def test_config_contract_and_mcp_binding_cases(self):
        fixture = json.loads((PROPOSAL / "configuration.json").read_text(encoding="utf-8"))
        self.assertEqual(fixture["evidenceLevel"], "specification-model-and-native-assembly")
        ids = [case["id"] for case in fixture["cases"]]
        self.assertEqual(len(ids), len(set(ids)))
        for case in fixture["cases"]:
            with self.subTest(case=case["id"]):
                self.assertEqual(evaluate_config(fixture, case), case["expect"])

    def test_config_nested_nonfinite_is_not_accepted(self):
        for value in (float("nan"), float("inf"), float("-inf")):
            self.assertFalse(finite({"extensions": [{"config": {"nested": [value]}}]}))
        self.assertTrue(finite({"extensions": [{"config": {"nested": [0.5]}}]}))

    def test_limits_reject_omission_and_nonportable_values(self):
        for value in (None, True, False, -1, 1.5, 2147483648, "1"):
            for key in ("maxDepth", "childRuns", "modelCalls", "toolCalls"):
                with self.subTest(value=value, key=key):
                    root = copy.deepcopy(self.fixture["root"])
                    if key == "maxDepth":
                        root[key] = value
                    else:
                        root["limits"][key] = value
                    with self.assertRaises(ValueError):
                        DelegationModel(root)
        root = copy.deepcopy(self.fixture["root"])
        del root["limits"]["modelCalls"]
        with self.assertRaises(ValueError):
            DelegationModel(root)

    def test_zero_budget_cannot_admit_or_dispatch(self):
        root = copy.deepcopy(self.fixture["root"])
        root["limits"] = dict.fromkeys(root["limits"], 0)
        model = DelegationModel(root)
        self.assertEqual(model.apply({
            "op": "launch", "id": "a", "parent": "root", "tools": []
        }), "budget-denied")
        self.assertEqual(model.apply({
            "op": "call", "id": "root", "unit": "modelCalls"
        }), "budget-denied")
        self.assertEqual(model.effects, 0)

    def test_reservation_retains_private_snapshot(self):
        model = DelegationModel(self.fixture["root"])
        step = {"op": "reserve", "id": "root", "unit": "toolCalls",
                "tool": "read", "reservation": "r1"}
        self.assertEqual(model.apply(step), "reserved")
        step["tool"] = "write"
        self.assertEqual(model.reservations["r1"]["tool"], "read")
        self.assertEqual(model.apply({"op": "dispatch", "reservation": "r1"}), "dispatched")
        self.assertEqual(model.apply({"op": "dispatch", "reservation": "r1"}), "reservation-denied")
        self.assertEqual(model.effects, 1)

    def test_cancel_propagates_to_descendants(self):
        root = dict(self.fixture["root"], maxDepth=2)
        model = DelegationModel(root)
        for name, parent in (("a", "root"), ("b", "a")):
            self.assertEqual(model.apply({
                "op": "launch", "id": name, "parent": parent, "tools": ["read"]
            }), "admitted")
        self.assertEqual(model.apply({"op": "cancel", "id": "a"}), "cancelled")
        self.assertEqual(model.apply({
            "op": "call", "id": "b", "unit": "toolCalls", "tool": "read"
        }), "cancelled")
        self.assertEqual(model.effects, 0)

    def test_fixture_false_green_is_detected(self):
        case = copy.deepcopy(self.fixture["cases"][1])
        case["steps"][0]["tools"] = ["read"]
        actual = evaluate(self.fixture["root"], case)
        self.assertNotEqual(actual["outcomes"], [step["expect"] for step in case["steps"]])
        self.assertNotEqual(actual["consumed"], case["expect"]["consumed"])

    def test_unknown_operation_is_not_a_pass(self):
        model = DelegationModel(self.fixture["root"])
        with self.assertRaises(ValueError):
            model.apply({"op": "ignore-unknown"})


if __name__ == "__main__":
    unittest.main()
