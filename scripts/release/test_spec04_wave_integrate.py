from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts.release.spec04_wave_integrate import METADATA_PATHS, apply_wave_metadata


class Spec04WaveIntegrateTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.spec = {
            "id": "test-wave-1",
            "date": "2026-12-25",
            "languages": [{
                "bindingKey": "C++",
                "seedName": "C++",
                "metaKey": "C++",
                "matrixDisplay": "C++",
                "dirName": "cpp",
                "oldVersion": "0.23.0",
                "version": "0.24.0",
                "oldTag": "cpp/v0.23.0",
                "tag": "cpp/v0.24.0",
                "acceptance": {"native": "passed", "artifact": "passed"},
                "regressionStatus": "passed-native-and-artifact-local",
                "nativeTests": ["language/cpp/tests/test_c4.cpp"],
                "artifactTests": ["language/cpp/tests/run_spec04_artifact_consumer.py"],
            }],
        }

        def write(rel: str, data):
            p = self.root / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(data, (dict, list)):
                p.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
            else:
                p.write_text(data, encoding="utf-8")

        self.bindings = {
            "schema": 1,
            "releaseGroups": [
                {"specVersion": "0.2.0", "releases": {"Shell": "shell/v0.1.0"}},
                {"specVersion": "0.3.0", "releases": {"Go": "go/v2.23.0", "C++": "cpp/v0.23.0"}},
                {"specVersion": "0.4.0", "releases": {"Go": "go/v2.24.0"}},
            ],
        }
        write("spec/implementation-bindings.json", self.bindings)
        write("spec/contract-versions.json", {
            "schema": 1,
            "versions": {
                "0.2.0": {"status": "supported", "vectors": "vectors-0.2.0"},
                "0.3.0": {"status": "supported", "vectors": "vectors-0.3.0"},
                "0.4.0": {"status": "active", "vectors": "vectors"},
            },
        })
        g_claims = {"governance": True, "portable-configuration": False, "governed-delegation": False}
        write("spec/release-records/0.4.0/migration.json", {
            "releaseClaims": {
                "Go": {"releaseTag": "go/v2.24.0", "publicReleaseClaims": g_claims, "firstPartyPraxoCoreClaims": g_claims},
            },
        })
        write("spec/release-records/0.4.0/contract.json", {
            "expansions": [],
            "components": [
                {"id": "governance", "claimedBy": ["Go"], "publicReleaseClaimedBy": ["Go"], "notClaimedBy": []},
                {"id": "portable-configuration", "claimedBy": [], "publicReleaseClaimedBy": [], "notClaimedBy": []},
                {"id": "governed-delegation", "claimedBy": [], "publicReleaseClaimedBy": [], "notClaimedBy": []},
            ],
        })
        write("spec/release-records/0.4.0/runners.json", {
            "runners": [
                {"language": "Go", "releaseTag": "go/v2.23.0", "boundSpecVersion": "0.3.0", "currentVectorDirectory": "vectors-0.3.0", "spec04Action": "keep-bound-until-upgraded"},
                {"language": "C++", "releaseTag": "cpp/v0.23.0", "boundSpecVersion": "0.3.0", "currentVectorDirectory": "vectors-0.3.0", "spec04Action": "keep-bound-until-upgraded"},
                {"language": "Shell", "releaseTag": "shell/v0.1.0", "boundSpecVersion": "0.2.0", "currentVectorDirectory": "vectors-0.2.0", "spec04Action": "keep-bound-until-upgraded"},
                {"language": "Go", "releaseTag": "go/v2.24.0", "boundSpecVersion": "0.4.0", "currentVectorDirectory": "vectors", "spec04Action": "bound-0.4.0", "spec04TargetGroup": "0.4.0", "spec04Claims": g_claims, "firstPartyPraxoCoreClaims": g_claims, "sourceTagStatus": "pushed-source-tag"},
            ],
        })
        write("scripts/discovery/sync_language_registry_docs.py", (
            'LANGUAGES = [\n'
            '    {"dir": "language/cpp", "name": "C++", "version": "0.23.0", "source_version": "0.23.0", "tag": "cpp/v0.23.0", "install": "", "source_install": "Source build", "status": "published on xmake 0.12.0; source tag cpp/v0.23.0"},\n'
            ']\n'
        ))
        write("spec/languages.md", (
            "# Lang\n\n## Matrix\n\n"
            "| Language | Tier | Status | Tag | Maturity | Notes |\n"
            "| --- | --- | --- | --- | --- | --- |\n"
            "| Go | Core | released | `go/v2.24.0` | reference | go notes |\n\n"
            "| C++ | Core | released | `cpp/v0.23.0` | complete | source tag `cpp/v0.23.0`; execution contract 0.3.0 (EXEC-01) |\n"
            "\n## CI Coverage\n\n"
        ))
        write("docs/languages/registry-status.md", (
            "# Registry\n\n## Published Versions\n\n"
            "| Language | Registry | Version | Address | Status |\n"
            "| C++ | xmake | `0.16.0` | https://example.com | source tag `cpp/v0.23.0` |\n\n"
            "## Source-only or not published to a registry\n\n"
            "| Language | Source tag | Registry state |\n"
            "| --- | --- | --- |\n"
            "| Other | `other/v0.1.0` | none |\n"
        ))

    def test_apply_is_idempotent_and_preserves_old_groups(self):
        apply_wave_metadata(self.root, self.spec)
        apply_wave_metadata(self.root, self.spec)
        b = json.loads((self.root / "spec/implementation-bindings.json").read_text(encoding="utf-8"))
        groups = {g["specVersion"]: g["releases"] for g in b["releaseGroups"]}
        self.assertEqual(groups["0.3.0"], self.bindings["releaseGroups"][1]["releases"])
        self.assertEqual(groups["0.2.0"], self.bindings["releaseGroups"][0]["releases"])
        self.assertEqual(groups["0.4.0"], {"Go": "go/v2.24.0", "C++": "cpp/v0.24.0"})

        contract = json.loads((self.root / "spec/release-records/0.4.0/contract.json").read_text(encoding="utf-8"))
        self.assertEqual(contract["components"][0]["claimedBy"].count("C++"), 1)
        self.assertEqual(len(contract["expansions"]), 1)
        runners = json.loads((self.root / "spec/release-records/0.4.0/runners.json").read_text(encoding="utf-8"))["runners"]
        self.assertEqual(len(runners), 5)

        mat = (self.root / "spec/languages.md").read_text(encoding="utf-8").split("## Matrix\n")[1].split("## CI Coverage")[0]
        for l in mat.splitlines():
            if l.strip():
                self.assertTrue(l.startswith("| "), l)
        self.assertIn("`cpp/v0.24.0`", mat)
        self.assertNotIn("`cpp/v0.23.0`", mat)
        self.assertIn("source tag `cpp/v0.24.0`", mat)
        self.assertIn("execution contract 0.4.0", mat)

    def test_refuses_overwriting_different_0_4_tag(self):
        b = json.loads(json.dumps(self.bindings))
        b["releaseGroups"][2]["releases"]["C++"] = "cpp/v0.25.0"
        (self.root / "spec/implementation-bindings.json").write_text(json.dumps(b), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "refusing overwrite"):
            apply_wave_metadata(self.root, self.spec)

    def snapshot(self):
        return {rel: (self.root / rel).read_bytes() for rel in METADATA_PATHS}

    def test_requires_explicit_acceptance_without_writing(self):
        del self.spec["languages"][0]["acceptance"]
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "explicit native and artifact"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_refuses_duplicate_language_without_writing(self):
        self.spec["languages"].append(dict(self.spec["languages"][0]))
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "duplicate wave bindingKey"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_requires_native_evidence_for_every_component(self):
        self.spec["languages"][0]["nativeTests"] = {
            "governance": ["language/cpp/tests/governance.cpp"],
        }
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "missing nativeTests"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_rejects_string_instead_of_native_path_list(self):
        self.spec["languages"][0]["nativeTests"] = "language/cpp/tests/test_c4.cpp"
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "lists of paths"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_requires_artifact_evidence(self):
        self.spec["languages"][0]["artifactTests"] = []
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "missing artifactTests"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_requires_explicit_regression_status(self):
        del self.spec["languages"][0]["regressionStatus"]
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "explicit regressionStatus"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_seed_failure_preserves_all_original_files(self):
        self.spec["languages"][0]["seedName"] = "Dart"
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "seed update failed"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_matrix_failure_preserves_all_original_files(self):
        self.spec["languages"][0]["matrixDisplay"] = "Missing"
        before = self.snapshot()
        with self.assertRaisesRegex(ValueError, "matrix row not uniquely found"):
            apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_inventory_failure_preserves_all_original_files(self):
        before = self.snapshot()
        with patch(
            "scripts.release.spec04_wave_integrate.check_runner_inventory",
            side_effect=ValueError("invalid runner inventory"),
        ):
            with self.assertRaisesRegex(ValueError, "invalid runner inventory"):
                apply_wave_metadata(self.root, self.spec)
        self.assertEqual(before, self.snapshot())

    def test_preserves_published_install_pin(self):
        path = self.root / "scripts/discovery/sync_language_registry_docs.py"
        text = path.read_text(encoding="utf-8").replace(
            '"install": ""',
            '"install": "xmake require praxo-core 0.12.0", "published_version": "0.12.0"',
        )
        path.write_text(text, encoding="utf-8")
        apply_wave_metadata(self.root, self.spec)
        updated = path.read_text(encoding="utf-8")
        self.assertIn('"install": "xmake require praxo-core 0.12.0"', updated)
        self.assertIn('"published_version": "0.12.0"', updated)
        self.assertIn('"source_version": "0.24.0"', updated)


if __name__ == "__main__":
    unittest.main()
