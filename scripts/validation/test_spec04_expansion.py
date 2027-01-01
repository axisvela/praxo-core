from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest

from scripts.validation.check_spec04_expansion import CLAIM_KEYS, check_expansions


class Spec04ExpansionCheckTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        lang = "C++"
        tag = "cpp/v0.24.0"
        self.write_json("spec/implementation-bindings.json", {
            "schema": 1,
            "releaseGroups": [
                {"specVersion": "0.3.0", "releases": {lang: "cpp/v0.23.0"}},
                {"specVersion": "0.4.0", "releases": {lang: tag}},
            ],
        })
        claims = {k: True for k in CLAIM_KEYS}
        self.write_json("spec/release-records/0.4.0/migration.json", {
            "releaseClaims": {
                lang: {"releaseTag": tag, "publicReleaseClaims": claims, "firstPartyPraxoCoreClaims": claims},
            },
        })
        self.write_json("spec/release-records/0.4.0/runners.json", {
            "runners": [{
                "language": lang, "releaseTag": tag, "boundSpecVersion": "0.4.0",
                "currentVectorDirectory": "vectors", "spec04Claims": claims,
            }],
        })
        components = []
        for cid in CLAIM_KEYS:
            components.append({
                "id": cid, "claimedBy": [lang], "publicReleaseClaimedBy": [lang],
                "sourceEvidence": {
                    lang: {
                        "status": "native-acceptance-complete",
                        "nativeTests": [f"language/cpp/tests/test_native_{cid}.cpp"],
                        "artifactTests": ["language/cpp/tests/test_artifact_consumer.py"],
                    },
                },
            })
        self.write_json("spec/release-records/0.4.0/contract.json", {
            "expansions": [{"id": "w1", "languages": [lang], "plannedSourceTags": {lang: tag}}],
            "components": components,
        })
        for cid in CLAIM_KEYS:
            self.write_text(
                f"language/cpp/tests/test_native_{cid}.cpp",
                "// reads governance.json config-manifest.json configuration.json delegation.json\n",
            )
        self.write_text("language/cpp/tests/test_artifact_consumer.py", "print('ok')\n")
        self.write_text(".github/workflows/ci-native.yml", "- run: python language/cpp/tests/test_artifact_consumer.py\n")
        self.write_json("language/registry-metadata.json", {
            "C++": {"tag": tag, "spec_version": "0.5.0"},
        })

    def write_json(self, rel: str, data):
        p = self.root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps(data), encoding="utf-8")

    def write_text(self, rel: str, text: str):
        p = self.root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")

    def read_json(self, rel: str):
        return json.loads((self.root / rel).read_text(encoding="utf-8"))

    def test_happy_path(self):
        self.assertEqual(check_expansions(self.root), ["C++"])

    def test_rejects_missing_claim_in_component(self):
        c = self.read_json("spec/release-records/0.4.0/contract.json")
        c["components"][1]["claimedBy"] = []
        self.write_json("spec/release-records/0.4.0/contract.json", c)
        with self.assertRaisesRegex(ValueError, "claimedBy"):
            check_expansions(self.root, ["C++"])

    def test_rejects_artifact_script_not_in_ci(self):
        self.write_text(".github/workflows/ci-native.yml", "- run: echo unrelated\n")
        with self.assertRaisesRegex(ValueError, "not wired"):
            check_expansions(self.root, ["C++"])

    def test_rejects_native_tests_missing_fixture_reference(self):
        for p in (self.root / "language/cpp/tests").glob("test_native_*.cpp"):
            p.write_text("// nothing loaded\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "shared fixture marker"):
            check_expansions(self.root)

    def test_rejects_wrong_metadata_spec_version(self):
        self.write_json("language/registry-metadata.json", {"C++": {"tag": "cpp/v0.24.0", "spec_version": "0.3.0"}})
        with self.assertRaisesRegex(ValueError, "spec_version"):
            check_expansions(self.root)

    def test_unlisted_language_argument_rejected(self):
        with self.assertRaisesRegex(ValueError, "not listed in"):
            check_expansions(self.root, ["Rust"])


if __name__ == "__main__":
    unittest.main()
