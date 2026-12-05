import json
import unittest

from scripts.checks.check_contract_versions import ROOT
from scripts.checks.check_implementation_bindings import check_inventory, release_binding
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
