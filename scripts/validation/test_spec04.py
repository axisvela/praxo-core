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

    def test_catalog_activates_0_4_0_and_preserves_prior_bindings(self):
        from scripts.checks.check_implementation_bindings import release_binding

        catalog = json.loads((ROOT / "spec/contract-versions.json").read_text(encoding="utf-8"))
        self.assertEqual((ROOT / "spec/SPEC_VERSION").read_text().strip(), "0.4.0")
        self.assertEqual(catalog["versions"]["0.4.0"], {
            "status": "active", "vectors": "vectors", "wire": "wire", "execution": "execution",
        })
        self.assertEqual(catalog["versions"]["0.3.0"], {
            "status": "supported", "vectors": "vectors-0.3.0", "wire": "wire-0.3.0", "execution": "execution-0.3.0",
        })
        bindings = json.loads((ROOT / "spec/implementation-bindings.json").read_text(encoding="utf-8"))
        groups = {g["specVersion"]: g["releases"] for g in bindings["releaseGroups"]}
        self.assertEqual(groups["0.4.0"], {
            "Go": "go/v2.24.0", "Python": "python/v0.26.0",
            "TypeScript": "typescript/v0.26.0", "Java": "java/v0.26.0",
            "Rust": "rust/v0.26.0", "C#": "csharp/v0.24.0", "C": "c/v0.29.0",
            "PHP": "php/v0.26.0", "Ruby": "ruby/v0.25.0", "Lua": "lua/v0.22.0",
        })
        prior = {"Go": "go/v2.23.0", "Python": "python/v0.25.0", "TypeScript": "typescript/v0.25.0", "Java": "java/v0.25.0"}
        for language, tag in prior.items():
            self.assertEqual(groups["0.3.0"][language], tag)
            version, vectors = release_binding(ROOT, language, tag)
            self.assertEqual(version, "0.3.0")
            self.assertEqual(vectors, ROOT / "spec" / "vectors-0.3.0")
            new_version, new_vectors = release_binding(ROOT, language, groups["0.4.0"][language])
            self.assertEqual(new_version, "0.4.0")
            self.assertEqual(new_vectors, ROOT / "spec" / "vectors")

    def test_candidate_scope_and_requirements_are_complete(self):
        self.assertEqual(self.contract["status"], "active")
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
            self.assertEqual(item["nativeAcceptance"], "complete")
            self.assertEqual(item["artifactAcceptance"], "complete")
            self.assertTrue(item["claimedBy"])
            self.assertFalse(set(item["claimedBy"]) & set(item["notClaimedBy"]))
            batch2 = ["Rust", "C#", "C", "PHP", "Ruby", "Lua"]
            if item["id"] == "governance":
                self.assertEqual(item["claimedBy"], ["Go", "Python", "TypeScript", "Java", *batch2])
                self.assertEqual(item["publicReleaseClaimedBy"], ["Go", "Python", "TypeScript", "Java", *batch2])
            else:
                self.assertEqual(item["claimedBy"], ["Go", "Python", *batch2])
                self.assertEqual(item["notClaimedBy"], ["TypeScript", "Java"])
                self.assertEqual(item["publicReleaseClaimedBy"], batch2)
            for relative in item["fixtures"]:
                self.assertTrue((ROOT / relative).is_file(), relative)
            for evidence in item.get("sourceEvidence", {}).values():
                self.assertEqual(evidence["status"], "native-acceptance-complete")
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

    def test_error_mapping_decision_reuses_active_codes_without_wire_changes(self):
        catalog = json.loads((ROOT / "spec/execution/errors.json").read_text(encoding="utf-8"))
        codes = {row["code"]: row for row in catalog["codes"]}
        proposal = json.loads((PROPOSAL / "errors.json").read_text(encoding="utf-8"))
        self.assertEqual(proposal["status"], "proposed")
        self.assertEqual(proposal["decision"]["wireCodesAdded"], 0)
        self.assertFalse(proposal["decision"]["operationsVocabularyChanged"])
        self.assertFalse(any(code.startswith("CONFIG_") for code in codes))
        self.assertTrue(proposal["reuseExisting"])
        self.assertEqual(proposal["requiresCatalogDecision"], [])
        self.assertEqual(self.contract["activation"]["errorMappings"], "complete")
        decisions = [row["decision"] for row in proposal["reuseExisting"]]
        self.assertEqual(len(decisions), len(set(decisions)))
        for row in proposal["reuseExisting"]:
            with self.subTest(decision=row["decision"]):
                entry = codes.get(row["code"])
                self.assertIsNotNone(entry, row["code"])
                self.assertEqual(entry["category"], row["category"])
                self.assertIn(row["operation"], entry["operations"])
        for row in proposal["internalOnlyDecisions"]:
            self.assertFalse(row["wireExposure"])
            self.assertIn(row["callerValidationFallback"], codes)
        for row in proposal["portableConfigDiagnostics"]:
            self.assertFalse(row["wireError"])
            self.assertNotIn(row["code"], codes)

    def test_migration_proposal_keeps_bindings_untouched_and_scopes_claims(self):
        migration = json.loads((PROPOSAL / "migration.json").read_text(encoding="utf-8"))
        invariants = migration["invariants"]
        self.assertTrue(invariants["noTagRebinding"])
        self.assertTrue(invariants["existingReleaseBindingsUnchanged"])
        self.assertTrue(invariants["unsupportedRequiredCapabilityRejects"])
        self.assertTrue(invariants["optionalCapabilitiesNotClaimedMustNotRequireSupport"])
        self.assertEqual(migration["status"], "accepted")
        ids = [item["id"] for item in migration["intentionalChanges"]]
        self.assertEqual(len(ids), len(set(ids)))
        batch2 = {"Rust", "C#", "C", "PHP", "Ruby", "Lua"}
        original = {"Go", "Python", "TypeScript", "Java"}
        claims = migration["candidateImplementationClaims"]
        self.assertEqual(set(claims), original | batch2)
        for language, posture in claims.items():
            with self.subTest(language=language):
                self.assertEqual(posture["governance"], "supported-public-native")
                if language in batch2:
                    expected_optional = "supported-public-native"
                elif language in ("Go", "Python"):
                    expected_optional = "first-party-internal-host"
                else:
                    expected_optional = "not-claimed"
                self.assertEqual(posture["portable-configuration"], expected_optional)
                self.assertEqual(posture["governed-delegation"], expected_optional)
        for language, entry in migration["releaseClaims"].items():
            with self.subTest(release_claim=language):
                if language in batch2:
                    self.assertEqual(entry["publicReleaseClaims"], {
                        "governance": True, "portable-configuration": True, "governed-delegation": True,
                    })
                    self.assertEqual(entry["firstPartyPraxoCoreClaims"], {
                        "governance": True, "portable-configuration": True, "governed-delegation": True,
                    })
                else:
                    self.assertEqual(entry["publicReleaseClaims"], {
                        "governance": True, "portable-configuration": False, "governed-delegation": False,
                    })
                    expected_internal = language in ("Go", "Python")
                    self.assertEqual(entry["firstPartyPraxoCoreClaims"], {
                        "governance": True,
                        "portable-configuration": expected_internal,
                        "governed-delegation": expected_internal,
                    })
        for gate in ("migrationReview", "releaseBindings", "versionIsolation"):
            self.assertEqual(self.contract["activation"][gate], "complete")
        self.assertTrue(all(v == "complete" for v in self.contract["activation"].values()))

    def test_config_manifest_is_version_isolated_and_matches_sources(self):
        manifest = json.loads((PROPOSAL / "config-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["targetSpecVersion"], "0.4.0")
        self.assertEqual(len(manifest["cases"]), 40)
        portable = ROOT / "spec/proposals/portable-config"
        sources = {}
        expected = []
        for rel, allow_key in (("fixtures/manifest.json", "hostAllowNoPolicy"), ("fixtures/mcp-manifest.json", "hostAllowNoPolicy"), ("strict-numeric/manifest.json", "allowNoPolicy")):
            source = json.loads((portable / rel).read_text(encoding="utf-8"))
            for case in source["cases"]:
                sources[rel] = sources.get(rel, 0) + 1
                expected.append({
                    "source": rel, "file": case["file"],
                    "valid": case.get("valid", False),
                    "hostAllowNoPolicy": bool(case.get(allow_key, case.get("hostAllowNoPolicy", False))),
                    "expect": case.get("expect", []),
                })
        self.assertEqual(manifest["cases"], expected)
        self.assertEqual(sources, {"fixtures/manifest.json": 32, "fixtures/mcp-manifest.json": 6, "strict-numeric/manifest.json": 2})

    def test_governance_native_vectors_cover_required_edge_categories(self):
        proposal = json.loads((ROOT / "spec/proposals/governance/v1.json").read_text(encoding="utf-8"))
        common = [v for v in proposal["vectors"] if v["scope"] == "common"]
        self.assertEqual(len(common), 11)
        ids = {v["id"] for v in common}
        for required in (
            "governance.nested-argument-mutation-denied",
            "governance.tool-name-change-denied",
            "governance.policy-backend-error-fails-closed",
            "governance.hitl-edit-authorized-executes-edited-once",
        ):
            self.assertIn(required, ids)
        for prefix in ("", "zh-CN/"):
            page = (ROOT / "docs" / prefix / "reference/contract-0-4.md").read_text(encoding="utf-8")
            self.assertIn("praxo-core", page)

    def test_runner_inventory_accounts_for_every_bound_release(self):
        bindings = json.loads((ROOT / "spec/implementation-bindings.json").read_text(encoding="utf-8"))
        versions = json.loads((ROOT / "spec/contract-versions.json").read_text(encoding="utf-8"))["versions"]
        inventory = json.loads((PROPOSAL / "runners.json").read_text(encoding="utf-8"))
        expected = {}
        for group in bindings["releaseGroups"]:
            for language, tag in group["releases"].items():
                expected[(language, tag)] = group["specVersion"]
        actual = {(row["language"], row["releaseTag"]): row for row in inventory["runners"]}
        self.assertEqual(len(actual), len(inventory["runners"]))
        self.assertEqual(set(actual), set(expected))
        new_tags = set(self.contract["releaseBindingPolicy"]["newSourceTags"].values())
        for key, version in expected.items():
            row = actual[key]
            with self.subTest(release=key):
                self.assertEqual(row["boundSpecVersion"], version)
                self.assertEqual(row["currentVectorDirectory"], versions[version]["vectors"])
                if row["releaseTag"] in new_tags:
                    self.assertEqual(version, "0.4.0")
                    self.assertEqual(row["spec04Action"], "bound-0.4.0")
                    self.assertEqual(row["spec04TargetGroup"], "0.4.0")
                    self.assertEqual(row["sourceTagStatus"], "planned-uncreated-at-activation")
                    if row["language"] in ("Rust", "C#", "C", "PHP", "Ruby", "Lua"):
                        self.assertEqual(row["spec04Claims"], {
                            "governance": True, "portable-configuration": True, "governed-delegation": True,
                        })
                        self.assertEqual(row["firstPartyPraxoCoreClaims"], {
                            "governance": True, "portable-configuration": True, "governed-delegation": True,
                        })
                    else:
                        self.assertEqual(row["spec04Claims"], {
                            "governance": True, "portable-configuration": False, "governed-delegation": False,
                        })
                        optional = row["language"] in ("Go", "Python")
                        self.assertEqual(row["firstPartyPraxoCoreClaims"], {
                            "governance": True, "portable-configuration": optional, "governed-delegation": optional,
                        })
                else:
                    self.assertEqual(row["spec04Action"], "keep-bound-until-upgraded")
        self.assertEqual(inventory["activeSpecVersion"], "0.4.0")
        target_04 = [r for r in inventory["runners"] if r["spec04TargetGroup"] == "0.4.0"]
        self.assertEqual({r["language"] for r in target_04}, {
            "Go", "Python", "TypeScript", "Java", "Rust", "C#", "C", "PHP", "Ruby", "Lua",
        })

    def test_private_artifact_checks_exist_in_owner_ci_jobs_without_promoting_components(self):
        for relative in self.contract["preparation"]["privateArtifactChecks"] + self.contract["preparation"]["governanceArtifactChecks"]:
            self.assertTrue((ROOT / relative).is_file(), relative)
        go_ci = (ROOT / ".github/workflows/ci-core.yml").read_text(encoding="utf-8")
        py_ci = (ROOT / ".github/workflows/ci-python.yml").read_text(encoding="utf-8")
        ts_ci = (ROOT / ".github/workflows/ci-typescript.yml").read_text(encoding="utf-8")
        java_ci = (ROOT / ".github/workflows/ci-java.yml").read_text(encoding="utf-8")
        self.assertIn("scripts.consumers.go.test_go_candidate_artifact", go_ci)
        self.assertIn("scripts.consumers.python.test_python_candidate_artifact", py_ci)
        self.assertIn("scripts.consumers.typescript.test_typescript_governance_artifact", ts_ci)
        self.assertIn("scripts.consumers.java.test_java_governance_artifact", java_ci)
        for relative in self.contract["preparation"]["firstPartyHostSources"]:
            self.assertTrue((ROOT / relative).is_file(), relative)
        self.assertEqual(self.contract["preparation"]["firstPartyConsumerOwner"], "praxo-core")
        for component in self.contract["components"]:
            self.assertEqual(component["artifactAcceptance"], "complete")
        self.assertEqual(self.contract["status"], "active")

    def test_unknown_operation_is_not_a_pass(self):
        model = DelegationModel(self.fixture["root"])
        with self.assertRaises(ValueError):
            model.apply({"op": "ignore-unknown"})


if __name__ == "__main__":
    unittest.main()
