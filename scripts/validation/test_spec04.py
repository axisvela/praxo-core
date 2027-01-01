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
PROPOSAL = ROOT / "spec/release-records/0.4.0"
ACTIVE = ROOT / "spec/contract-0.4.0"


class Spec04Tests(unittest.TestCase):
    def setUp(self):
        self.contract = json.loads((PROPOSAL / "contract.json").read_text(encoding="utf-8"))
        self.fixture = json.loads((ACTIVE / "delegation.json").read_text(encoding="utf-8"))

    def test_catalog_activates_0_5_0_and_preserves_0_4_0_as_supported(self):
        from scripts.checks.check_implementation_bindings import release_binding

        catalog = json.loads((ROOT / "spec/contract-versions.json").read_text(encoding="utf-8"))
        self.assertEqual((ROOT / "spec/SPEC_VERSION").read_text().strip(), "0.5.0")
        self.assertEqual(catalog["versions"]["0.5.0"], {
            "status": "active", "vectors": "vectors", "wire": "wire",
            "execution": "execution", "components": "contract-0.5.0",
        })
        self.assertEqual(catalog["versions"]["0.4.0"], {
            "status": "supported", "vectors": "vectors-0.4.0", "wire": "wire-0.4.0",
            "execution": "execution-0.4.0", "components": "contract-0.4.0",
        })
        self.assertEqual(catalog["versions"]["0.3.0"], {
            "status": "supported", "vectors": "vectors-0.3.0", "wire": "wire-0.3.0",
            "execution": "execution-0.3.0",
        })
        self.assertEqual(catalog["versions"]["0.2.0"], {
            "status": "supported", "vectors": "vectors-0.2.0", "wire": "wire-0.2.0",
        })
        bindings = json.loads((ROOT / "spec/implementation-bindings.json").read_text(encoding="utf-8"))
        groups = {g["specVersion"]: g["releases"] for g in bindings["releaseGroups"]}
        expected05 = {
            "Go": "go/v2.27.0", "Python": "python/v0.29.0", "TypeScript": "typescript/v0.29.0",
            "Java": "java/v0.29.0", "Rust": "rust/v0.28.0", "C#": "csharp/v0.26.0",
            "C": "c/v0.31.0", "PHP": "php/v0.28.0", "Ruby": "ruby/v0.27.0",
            "Lua": "lua/v0.24.1", "Dart": "dart/v0.23.1", "Elixir": "elixir/v0.27.1",
            "Perl": "perl/v0.23.1", "R": "r/v0.28.1", "Erlang": "erlang/v0.26.0",
            "Julia": "julia/v0.25.0", "PowerShell": "powershell/v0.22.0",
            "MATLAB": "matlab/v0.24.0", "Octave": "octave/v0.24.0", "C++": "cpp/v0.26.0",
            "D": "d/v0.23.0", "Nim": "nim/v0.23.0", "Objective-C": "objc/v0.23.0",
            "Zig": "zig/v0.24.0", "OCaml / Caml": "ocaml/v0.25.0",
            "Haskell": "haskell/v0.24.0", "V": "v/v0.23.0", "Delphi": "delphi/v0.24.0",
            "Swift": "swift/v0.25.0", "Fortran": "fortran/v0.25.0",
        }
        self.assertEqual(groups["0.5.0"], expected05)
        snapshots04 = {
            "Visual Basic": "visual-basic/v0.10.0", "Shell": "shell/v0.2.0",
            "Lisp": "lisp/v0.2.0", "JavaScript": "javascript/v0.9.0",
            "Kotlin": "kotlin/v0.11.0", "Scala": "scala/v0.11.0",
            "F#": "fsharp/v0.10.0", "Clojure": "clojure/v0.11.0",
            "OpenCL": "opencl/v0.11.0", "Groovy": "groovy/v0.11.0",
            "TCL": "tcl/v0.2.0", "Prolog": "prolog/v0.2.0",
        }
        self.assertEqual(groups["0.4.0"], {"COBOL": "cobol/v0.21.0", **snapshots04})
        self.assertEqual(len(set(groups["0.4.0"].values())), len(groups["0.4.0"]))
        expected03 = {
            "Go": "go/v2.23.0", "Python": "python/v0.25.0",
            "TypeScript": "typescript/v0.25.0", "Java": "java/v0.25.0",
            "Rust": "rust/v0.25.0", "C#": "csharp/v0.23.0",
            "PowerShell": "powershell/v0.19.0", "PHP": "php/v0.25.0",
            "Ruby": "ruby/v0.24.0", "Lua": "lua/v0.21.0", "C": "c/v0.28.0",
            "C++": "cpp/v0.23.0", "Swift": "swift/v0.22.0",
            "Julia": "julia/v0.22.0", "Dart": "dart/v0.20.0",
            "Haskell": "haskell/v0.21.0", "R": "r/v0.25.0",
            "Fortran": "fortran/v0.22.0", "MATLAB": "matlab/v0.21.0",
            "Octave": "octave/v0.21.0", "Perl": "perl/v0.20.0",
            "Delphi": "delphi/v0.21.0", "OCaml / Caml": "ocaml/v0.22.0",
            "Objective-C": "objc/v0.20.0", "Elixir": "elixir/v0.24.0",
            "Erlang": "erlang/v0.23.0", "Nim": "nim/v0.20.0",
            "V": "v/v0.20.0", "D": "d/v0.20.0", "Zig": "zig/v0.21.0",
            "COBOL": "cobol/v0.19.0",
        }
        expected02 = {
            "Visual Basic": "visual-basic/v0.9.1", "Shell": "shell/v0.1.0",
            "Lisp": "lisp/v0.1.0", "JavaScript": "javascript/v0.8.0",
            "Kotlin": "kotlin/v0.10.0", "Scala": "scala/v0.10.0",
            "F#": "fsharp/v0.9.1", "Clojure": "clojure/v0.10.0",
            "OpenCL": "opencl/v0.10.0", "Groovy": "groovy/v0.10.0",
            "TCL": "tcl/v0.1.0", "Prolog": "prolog/v0.1.1",
        }
        self.assertEqual(groups["0.3.0"], expected03)
        self.assertEqual(groups["0.2.0"], expected02)
        for language, old_tag in {
            "Go": "go/v2.24.0", "Python": "python/v0.26.0",
            "TypeScript": "typescript/v0.26.0", "Java": "java/v0.26.0",
        }.items():
            self.assertEqual(release_binding(ROOT, language, old_tag), ("0.4.0", ROOT / "spec/vectors-0.4.0"))
        for language, tag in snapshots04.items():
            self.assertEqual(release_binding(ROOT, language, tag), ("0.4.0", ROOT / "spec/vectors-0.4.0"))
        for language, tag in expected03.items():
            self.assertEqual(release_binding(ROOT, language, tag), ("0.3.0", ROOT / "spec/vectors-0.3.0"))
        for language, tag in groups["0.4.0"].items():
            self.assertEqual(release_binding(ROOT, language, tag), ("0.4.0", ROOT / "spec/vectors-0.4.0"))
        for language, tag in groups["0.5.0"].items():
            self.assertEqual(release_binding(ROOT, language, tag), ("0.5.0", ROOT / "spec/vectors"))

    def test_candidate_scope_and_requirements_are_complete(self):
        from scripts.checks.check_implementation_bindings import release_binding

        self.assertEqual(self.contract["status"], "active")
        self.assertEqual(self.contract["baseSpecVersion"], "0.3.0")
        self.assertEqual(self.contract["targetSpecVersion"], "0.4.0")
        self.assertEqual(
            [item["id"] for item in self.contract["components"]],
            ["governance", "portable-configuration", "governed-delegation"],
        )
        declared = [
            requirement for item in self.contract["components"]
            for requirement in item["requirements"]
        ]
        text = (ACTIVE / "README.md").read_text(encoding="utf-8")
        rows = re.findall(r"^\| ((?:GOV4|CONFIG4|MCP4|DELEG4)-\d+) \|", text, re.MULTILINE)
        self.assertEqual(rows, declared)
        self.assertEqual(len(declared), 16)
        self.assertEqual(len(declared), len(set(declared)))
        requirements_text = (ROOT / "spec/execution/requirements.md").read_text(encoding="utf-8")
        for requirement in declared:
            self.assertIn(f"| {requirement} |", requirements_text)

        bindings = json.loads((ROOT / "spec/implementation-bindings.json").read_text(encoding="utf-8"))
        group04 = next(g["releases"] for g in bindings["releaseGroups"] if g["specVersion"] == "0.4.0")
        migration = json.loads((PROPOSAL / "migration.json").read_text(encoding="utf-8"))
        release_claims = migration["releaseClaims"]
        active_claims = json.loads(
            (ROOT / "spec/release-records/0.5.0/migration.json").read_text(encoding="utf-8")
        )["releaseClaims"]
        self.assertEqual(set(release_claims), set(group04))
        for language, entry in release_claims.items():
            self.assertEqual(entry["releaseTag"], group04[language])

        for item in self.contract["components"]:
            self.assertEqual(item["nativeAcceptance"], "complete")
            self.assertEqual(item["artifactAcceptance"], "complete")
            key = item["id"]
            combined_claims = {**release_claims, **active_claims}
            expected_claimed = {
                lang for lang, entry in combined_claims.items()
                if entry["firstPartyPraxoCoreClaims"][key] is True
            }
            expected_public = {
                lang for lang, entry in combined_claims.items()
                if entry["publicReleaseClaims"][key] is True
            }
            expected_claimed.add("Go")
            expected_public.add("Go")
            expected_not = set(release_claims) - expected_claimed
            self.assertEqual(len(item["claimedBy"]), len(set(item["claimedBy"])))
            self.assertEqual(len(item["publicReleaseClaimedBy"]), len(set(item["publicReleaseClaimedBy"])))
            self.assertEqual(set(item["claimedBy"]), expected_claimed)
            self.assertEqual(set(item["publicReleaseClaimedBy"]), expected_public)
            self.assertEqual(set(item["notClaimedBy"]), expected_not)
            self.assertFalse(set(item["claimedBy"]) & set(item["notClaimedBy"]))
            self.assertEqual(set(item["notClaimedBy"]), {
                "Visual Basic", "Shell", "Lisp", "JavaScript", "Kotlin", "Scala",
                "F#", "Clojure", "OpenCL", "Groovy", "TCL", "Prolog",
            })
            for relative in item["fixtures"]:
                self.assertTrue((ROOT / relative).is_file(), relative)
                self.assertNotIn("spec/release-records/", relative)
                self.assertNotIn("spec/proposals/", relative)
            for evidence in item.get("sourceEvidence", {}).values():
                self.assertEqual(evidence["status"], "native-acceptance-complete")
                for relative in evidence["nativeTests"]:
                    self.assertTrue((ROOT / relative).is_file(), relative)
                for relative in evidence.get("artifactTests", []):
                    self.assertTrue((ROOT / relative).is_file(), relative)

        expansion_ids = []
        for expansion in self.contract.get("expansions", []):
            expansion_ids.append(expansion["id"])
            planned = expansion["plannedSourceTags"]
            self.assertEqual(set(planned), set(expansion["languages"]))
            for language, tag in planned.items():
                if expansion.get("sourceTagsCreated", False):
                    self.assertEqual(release_binding(ROOT, language, tag)[0], "0.4.0")
                else:
                    self.assertEqual(group04.get(language), tag)
            for language in expansion["publicReleaseClaimsAllThree"]:
                self.assertIn(language, planned)
                if language in release_claims:
                    claims = release_claims[language]["publicReleaseClaims"]
                    self.assertEqual(claims, {
                        "governance": True, "portable-configuration": True, "governed-delegation": True,
                    })
        self.assertEqual(len(expansion_ids), len(set(expansion_ids)))
        bump = self.contract["minorSourceBump"]
        self.assertTrue(bump["sourceTagsCreated"])
        self.assertNotIn(bump["id"], expansion_ids)
        self.assertEqual(set(bump["plannedSourceTags"]), set(bump["languages"]))
        for language, tag in bump["plannedSourceTags"].items():
            self.assertEqual(release_binding(ROOT, language, tag)[0], "0.4.0")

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
        fixture = json.loads((ACTIVE / "configuration.json").read_text(encoding="utf-8"))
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

        optional_keys = ("portable-configuration", "governed-delegation")
        release_claims = migration["releaseClaims"]
        claims = migration["candidateImplementationClaims"]
        self.assertTrue({
            "Go", "Python", "TypeScript", "Java", "Rust", "C#", "C", "PHP", "Ruby", "Lua",
        } <= set(claims))
        for language, posture in claims.items():
            self.assertEqual(posture["governance"], "supported-public-native")
            if language not in release_claims:
                continue
            public = release_claims[language]["publicReleaseClaims"]
            internal = release_claims[language]["firstPartyPraxoCoreClaims"]
            for key in optional_keys:
                self.assertEqual(posture[key] == "supported-public-native", public[key])
                self.assertEqual(
                    posture[key] in ("supported-public-native", "first-party-internal-host"),
                    internal[key],
                )

        snapshots = {
            "Visual Basic", "Shell", "Lisp", "JavaScript", "Kotlin", "Scala",
            "F#", "Clojure", "OpenCL", "Groovy", "TCL", "Prolog",
        }
        for language, entry in release_claims.items():
            public = entry["publicReleaseClaims"]
            internal = entry["firstPartyPraxoCoreClaims"]
            for claim_set in (public, internal):
                self.assertEqual(set(claim_set), {"governance", *optional_keys})
                for value in claim_set.values():
                    self.assertIs(type(value), bool)
            if language in snapshots:
                self.assertFalse(any(public.values()) or any(internal.values()))
                continue
            for claim_set in (public, internal):
                self.assertTrue(claim_set["governance"])
            for key in optional_keys:
                if public[key]:
                    self.assertTrue(internal[key])
            self.assertTrue(all(public.values()) and all(internal.values()))
            if language in {"Go", "Python", "TypeScript", "Java"}:
                posture = claims[language]
                self.assertEqual(public["portable-configuration"],
                                 posture["portable-configuration"] == "supported-public-native")
                self.assertEqual(public["governed-delegation"],
                                 posture["governed-delegation"] == "supported-public-native")

        for gate in ("migrationReview", "releaseBindings", "versionIsolation"):
            self.assertEqual(self.contract["activation"][gate], "complete")
        self.assertTrue(all(v == "complete" for v in self.contract["activation"].values()))

    def test_config_manifest_is_version_isolated_and_matches_sources(self):
        manifest = json.loads((ACTIVE / "config-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(manifest["targetSpecVersion"], "0.4.0")
        self.assertEqual(len(manifest["cases"]), 40)
        portable = ROOT / "spec/portable-config"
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
        proposal = json.loads((ACTIVE / "governance.json").read_text(encoding="utf-8"))
        self.assertEqual(proposal["status"], "active")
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
        from scripts.checks.check_implementation_bindings import check_runner_inventory

        check_runner_inventory(ROOT)
        bindings = json.loads((ROOT / "spec/implementation-bindings.json").read_text(encoding="utf-8"))
        group04 = next(g["releases"] for g in bindings["releaseGroups"] if g["specVersion"] == "0.4.0")
        active_record = ROOT / "spec/release-records/0.5.0"
        inventory = json.loads((active_record / "runners.json").read_text(encoding="utf-8"))
        target_04 = [r for r in inventory["runners"] if r["spec04Action"] == "bound-0.4.0"]
        self.assertEqual(len(inventory["runners"]),
                         sum(len(g["releases"]) for g in bindings["releaseGroups"])
                         + len(bindings.get("historicalReleaseBindings", [])))
        self.assertEqual(len(target_04), len(group04))
        self.assertEqual({r["language"] for r in target_04}, set(group04))
        self.assertEqual(inventory["activeSpecVersion"], "0.5.0")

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
