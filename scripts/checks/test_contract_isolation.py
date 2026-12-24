import copy
import json
from pathlib import Path
import tempfile
import unittest

from scripts.checks.check_contract_isolation import check, plan_catalog_activation


ROOT = Path(__file__).resolve().parents[2]


class ContractIsolationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "spec").mkdir()
        (self.root / "spec" / "SPEC_VERSION").write_text("0.3.0\n", encoding="utf-8")
        for name in ("vectors", "wire", "execution", "vectors-0.3.0", "wire-0.3.0", "execution-0.3.0"):
            self._make_dir(name)
        (self.root / "spec" / "proposals").mkdir()
        (self.root / "spec" / "proposals" / "0.4.0").mkdir()
        (self.root / "spec" / "proposals" / "0.4.0" / "README.md").write_text("candidate", encoding="utf-8")
        self.catalog = {
            "schema": 1,
            "versions": {
                "0.3.0": {"status": "active", "vectors": "vectors", "wire": "wire", "execution": "execution"},
                "0.4.0": {"status": "proposed", "proposal": "proposals/0.4.0/README.md"},
            },
        }
        self._save()

    def _make_dir(self, name):
        directory = self.root / "spec" / name
        directory.mkdir(parents=True, exist_ok=True)
        payload = {"specVersion": "0.3.0", "group": name} if name.startswith("vectors") else {"kind": name}
        (directory / "sample.json").write_text(json.dumps(payload), encoding="utf-8")

    def _save(self):
        (self.root / "spec" / "contract-versions.json").write_text(json.dumps(self.catalog), encoding="utf-8")

    def test_repository_isolation_snapshots_pass(self):
        check(ROOT)

    def test_drift_in_frozen_snapshot_is_rejected_before_activation(self):
        path = self.root / "spec" / "vectors-0.3.0" / "sample.json"
        path.write_text('{"specVersion":"0.3.0","changed":true}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "diverges"):
            check(self.root)

    def test_supported_0_3_0_must_not_resolve_to_mutable_active_paths(self):
        activated = plan_catalog_activation(self.catalog, "0.3.0", "0.4.0")
        self.assertEqual(self.catalog["versions"]["0.3.0"]["status"], "active")
        self.catalog = activated
        (self.root / "spec" / "SPEC_VERSION").write_text("0.4.0\n", encoding="utf-8")
        (self.root / "spec" / "vectors" / "sample.json").write_text('{"specVersion":"0.4.0","group":"vectors"}', encoding="utf-8")
        self._make_dir("vectors-0.3.0")
        (self.root / "spec" / "vectors-0.3.0" / "sample.json").write_text('{"specVersion":"0.3.0","group":"vectors"}', encoding="utf-8")
        self._save()
        check(self.root)

        self.catalog["versions"]["0.3.0"]["vectors"] = "vectors"
        self._save()
        with self.assertRaisesRegex(ValueError, "frozen|specVersion"):
            check(self.root)

    def test_plan_activation_requires_proposed_successor_and_active_old(self):
        with self.assertRaisesRegex(ValueError, "proposed"):
            plan_catalog_activation(self.catalog, "0.3.0", "9.9.9")
        with self.assertRaisesRegex(ValueError, "differ"):
            plan_catalog_activation(self.catalog, "0.3.0", "0.3.0")
        unsupported = copy.deepcopy(self.catalog)
        unsupported["versions"]["0.3.0"]["status"] = "supported"
        with self.assertRaisesRegex(ValueError, "active"):
            plan_catalog_activation(unsupported, "0.3.0", "0.4.0")

    def test_spec_version_mismatch_inside_vector_directory_rejected(self):
        (self.root / "spec" / "vectors" / "sample.json").write_text('{"specVersion":"0.4.0"}', encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "diverges|specVersion"):
            check(self.root)

    def test_python_selector_survives_simulated_0_4_activation(self):
        import sys
        sys.path.insert(0, str(ROOT / "language" / "python"))
        try:
            from praxo.conformance_contract import select_vectors
        finally:
            sys.path.remove(str(ROOT / "language" / "python"))

        activated = plan_catalog_activation(self.catalog, "0.3.0", "0.4.0")
        self.catalog = activated
        (self.root / "spec" / "SPEC_VERSION").write_text("0.4.0\n", encoding="utf-8")
        (self.root / "spec" / "vectors" / "sample.json").write_text('{"specVersion":"0.4.0","group":"new-active"}', encoding="utf-8")
        self._save()
        check(self.root)

        old_dir = select_vectors(self.root, "0.3.0")
        new_dir = select_vectors(self.root, "0.4.0")
        self.assertEqual(old_dir.name, "vectors-0.3.0")
        self.assertEqual(new_dir.name, "vectors")
        data = json.loads((old_dir / "sample.json").read_text(encoding="utf-8"))
        self.assertEqual(data["specVersion"], "0.3.0")
        with self.assertRaises(ValueError):
            select_vectors(self.root, "9.9.9")

    def test_execution_cannot_point_into_proposals(self):
        (self.root / "spec" / "proposals" / "execution").mkdir()
        (self.root / "spec" / "proposals" / "execution" / "errors.json").write_text('{}', encoding="utf-8")
        self.catalog["versions"]["0.3.0"]["execution"] = "proposals/execution"
        self._save()
        with self.assertRaises(ValueError):
            check(self.root)


if __name__ == "__main__":
    unittest.main()
