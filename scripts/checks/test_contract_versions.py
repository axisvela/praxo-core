import json
from pathlib import Path
import tempfile
import unittest

from scripts.checks.check_contract_versions import ROOT, validate


class ContractVersionTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.spec = self.root / "spec"
        (self.spec / "vectors").mkdir(parents=True)
        (self.spec / "vectors" / "test.json").write_text("{}", encoding="utf-8")
        (self.spec / "proposal.md").write_text("proposed", encoding="utf-8")
        (self.spec / "SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
        self.catalog = {"schema": 1, "versions": {
            "0.2.0": {"status": "active", "vectors": "vectors"},
            "0.3.0": {"status": "proposed", "proposal": "proposal.md"},
        }}

    def check(self):
        (self.spec / "contract-versions.json").write_text(
            json.dumps(self.catalog), encoding="utf-8")
        validate(self.root)

    def test_repository(self):
        validate(ROOT)

    def test_wire_directory_is_version_scoped(self):
        (self.spec / "wire").mkdir()
        self.catalog["versions"]["0.2.0"]["wire"] = "wire"
        self.check()
        for directory in ("", "../outside", "missing"):
            self.catalog["versions"]["0.2.0"]["wire"] = directory
            with self.assertRaisesRegex(ValueError, "wire directory"):
                self.check()

    def test_active_and_candidate(self):
        self.check()

    def test_rejects_unbound_active_version(self):
        (self.spec / "SPEC_VERSION").write_text("0.3.0", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "must match"):
            self.check()

    def test_rejects_unknown_status(self):
        self.catalog["versions"]["0.3.0"]["status"] = "complete"
        with self.assertRaisesRegex(ValueError, "unknown"):
            self.check()

    def test_rejects_proposal_vectors(self):
        self.catalog["versions"]["0.3.0"]["vectors"] = "vectors"
        with self.assertRaisesRegex(ValueError, "proposal"):
            self.check()

    def test_rejects_missing_and_empty_vectors(self):
        for path in (None, "empty"):
            with self.subTest(path=path):
                (self.spec / "empty").mkdir(exist_ok=True)
                self.catalog["versions"]["0.2.0"]["vectors"] = path
                with self.assertRaises(ValueError):
                    self.check()

    def test_rejects_path_escape(self):
        self.catalog["versions"]["0.2.0"]["vectors"] = "../outside"
        with self.assertRaisesRegex(ValueError, "escapes"):
            self.check()

    def test_rejects_proposal_directories_for_active_or_supported(self):
        proposals = self.spec / "proposals" / "vectors"
        proposals.mkdir(parents=True)
        (proposals / "case.json").write_text("{}", encoding="utf-8")
        (self.spec / "proposals" / "wire").mkdir(parents=True)
        self.catalog["versions"]["0.2.0"]["vectors"] = "proposals/vectors"
        with self.assertRaisesRegex(ValueError, "proposals"):
            self.check()
        self.catalog["versions"]["0.2.0"]["vectors"] = "vectors"
        self.catalog["versions"]["0.2.0"]["wire"] = "proposals/wire"
        with self.assertRaisesRegex(ValueError, "proposals"):
            self.check()

    def test_rejects_release_records_for_active_or_supported(self):
        records = self.spec / "release-records" / "vectors"
        records.mkdir(parents=True)
        (records / "case.json").write_text("{}", encoding="utf-8")
        self.catalog["versions"]["0.2.0"]["vectors"] = "release-records/vectors"
        with self.assertRaisesRegex(ValueError, "release-records"):
            self.check()

    def test_active_0_4_components_must_not_be_proposals_or_proposed(self):
        comp = self.spec / "contract-0.4.0"
        comp.mkdir()
        for name in ("configuration.json", "delegation.json", "config-manifest.json"):
            (comp / name).write_text(json.dumps({"status": "active", "cases": [{"id": "x"}]}), encoding="utf-8")
        (comp / "governance.json").write_text(json.dumps({
            "status": "active", "targetSpecVersion": "0.4.0",
            "vectors": [{"id": f"v{i}", "scope": "common"} for i in range(11)],
        }), encoding="utf-8")
        self.catalog["versions"]["0.4.0"] = {
            "status": "active", "vectors": "vectors", "components": "contract-0.4.0",
        }
        self.catalog["versions"]["0.2.0"]["status"] = "supported"
        self.catalog["versions"]["0.3.0"] = {"status": "supported", "vectors": "vectors"}
        (self.spec / "SPEC_VERSION").write_text("0.4.0\n", encoding="utf-8")
        self.check()
        (comp / "governance.json").write_text(json.dumps({
            "status": "proposed", "targetSpecVersion": "0.4.0",
            "vectors": [{"id": f"v{i}", "scope": "common"} for i in range(11)],
        }), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "governance fixture"):
            self.check()
        self.catalog["versions"]["0.4.0"]["components"] = "proposals/0.4.0"
        with self.assertRaisesRegex(ValueError, "components"):
            self.check()

    def test_rejects_multiple_active_versions(self):
        self.catalog["versions"]["0.3.0"] = {"status": "active", "vectors": "vectors"}
        with self.assertRaisesRegex(ValueError, "must match"):
            self.check()


if __name__ == "__main__":
    unittest.main()
