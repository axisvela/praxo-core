import json
import unittest

from scripts.checks.check_contract_versions import ROOT
from scripts.checks.check_implementation_bindings import (
    check_inventory, check_runner_inventory, release_binding,
)
from scripts.checks import test_contract_versions as fixtures


class ImplementationBindingTests(unittest.TestCase):
    def setUp(self):
        fixtures.ContractVersionTests.setUp(self)
        fixtures.ContractVersionTests.check(self)
        self.bindings = {"schema": 1, "releaseGroups": [{
            "specVersion": "0.2.0", "releases": {"Python": "python/v0.14.0"}
        }]}

    def select(self, language="Python", tag="python/v0.14.0"):
        (self.spec / "implementation-bindings.json").write_text(
            json.dumps(self.bindings), encoding="utf-8")
        return release_binding(self.root, language, tag)

    def test_matrix_inventory(self):
        check_inventory(ROOT)

    def test_repository_runner_inventory_consistent(self):
        check_runner_inventory(ROOT)

    def test_runner_inventory_rejects_stale_claims_and_missing_row(self):
        import shutil
        import tempfile
        from pathlib import Path
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for rel in (
                "spec/SPEC_VERSION",
                "spec/contract-versions.json",
                "spec/implementation-bindings.json",
                "spec/release-records/0.5.0/runners.json",
                "spec/release-records/0.5.0/contract.json",
                "spec/release-records/0.5.0/migration.json",
                "spec/release-records/0.4.0/contract.json",
                "spec/release-records/0.4.0/migration.json",
            ):
                target = root / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / rel, target)
            check_runner_inventory(root)
            runners_path = root / "spec/release-records/0.5.0/runners.json"
            original = json.loads(runners_path.read_text(encoding="utf-8"))

            broken = json.loads(json.dumps(original))
            migration = json.loads((root / "spec/release-records/0.5.0/migration.json").read_text(encoding="utf-8"))
            current_go = migration["releaseClaims"]["Go"]["releaseTag"]
            row = next(r for r in broken["runners"]
                       if r["boundSpecVersion"] == "0.5.0" and r["releaseTag"] == current_go)
            row["spec04Claims"] = dict(row["spec04Claims"], governance=False)
            runners_path.write_text(json.dumps(broken), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "spec04Claims|governance"):
                check_runner_inventory(root)

            broken = json.loads(json.dumps(original))
            broken["runners"].pop()
            runners_path.write_text(json.dumps(broken), encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "runner inventory mismatch"):
                check_runner_inventory(root)

    def test_bound_version_does_not_follow_global(self):
        self.catalog["versions"]["0.2.0"]["status"] = "supported"
        self.catalog["versions"]["0.3.0"] = {"status": "active", "vectors": "new-vectors"}
        (self.spec / "new-vectors").mkdir()
        (self.spec / "new-vectors" / "test.json").write_text("{}", encoding="utf-8")
        (self.spec / "SPEC_VERSION").write_text("0.3.0", encoding="utf-8")
        fixtures.ContractVersionTests.check(self)
        self.assertEqual(self.select(), ("0.2.0", self.spec / "vectors"))

    def test_unknown_release_has_no_fallback(self):
        with self.assertRaisesRegex(ValueError, "no global fallback"):
            self.select(tag="python/v9.0.0")

    def test_unknown_implementation_has_no_fallback(self):
        with self.assertRaisesRegex(ValueError, "no global fallback"):
            self.select(language="Unknown")

    def test_proposed_binding_is_rejected(self):
        self.bindings["releaseGroups"][0]["specVersion"] = "0.3.0"
        with self.assertRaisesRegex(ValueError, "active or supported"):
            self.select()

    def test_duplicate_binding_is_rejected(self):
        self.bindings["releaseGroups"] *= 2
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.select()

    def test_missing_version_is_rejected(self):
        del self.bindings["releaseGroups"][0]["specVersion"]
        with self.assertRaisesRegex(ValueError, "missing specification"):
            self.select()

    def test_missing_releases_are_rejected(self):
        self.bindings["releaseGroups"][0]["releases"] = {}
        with self.assertRaisesRegex(ValueError, "releases must not be empty"):
            self.select()

    def test_unbound_matrix_release_is_rejected(self):
        self.select()
        (self.spec / "languages.md").write_text(
            "| Python | Core | released | `python/v9.0.0` | complete | scope |\n",
            encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "no global fallback"):
            check_inventory(self.root)


if __name__ == "__main__":
    unittest.main()
