import json
from pathlib import Path
import tempfile
import unittest

from scripts.checks.check_version_tags import ROOT, validate


class VersionTagTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.spec = self.root / "spec"
        self.spec.mkdir()
        (self.spec / "SPEC_VERSION").write_text("0.3.0\n", encoding="utf-8")
        self.catalog = {"schema": 1, "versions": {
            "0.2.0": {"status": "supported", "vectors": "vectors-0.2.0", "wire": "wire-0.2.0"},
            "0.3.0": {"status": "active", "vectors": "vectors", "wire": "wire"},
        }}
        self.bindings = {"schema": 1, "releaseGroups": [
            {"specVersion": "0.2.0", "releases": {"Lisp": "lisp/v0.1.0"}},
            {"specVersion": "0.3.0", "releases": {"Go": "v2.16.0"}},
        ]}
        self.write()

    def write(self):
        (self.spec / "contract-versions.json").write_text(
            json.dumps(self.catalog), encoding="utf-8")
        (self.spec / "implementation-bindings.json").write_text(
            json.dumps(self.bindings), encoding="utf-8")

    def test_repository(self):
        validate(ROOT, check_tags=False)

    def test_valid_with_tag(self):
        validate(self.root, tags={"spec/v0.3.0"})

    def test_missing_active_tag(self):
        with self.assertRaisesRegex(ValueError, "missing contract tag"):
            validate(self.root, tags={"spec/v0.2.0"})

    def test_spec_version_not_in_catalog(self):
        (self.spec / "SPEC_VERSION").write_text("0.4.0", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "not in contract-versions"):
            validate(self.root, check_tags=False)

    def test_invalid_spec_version(self):
        (self.spec / "SPEC_VERSION").write_text("v0.3", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "invalid SPEC_VERSION"):
            validate(self.root, check_tags=False)

    def test_binding_unknown_spec_version(self):
        self.bindings["releaseGroups"].append({"specVersion": "9.9.9", "releases": {}})
        self.write()
        with self.assertRaisesRegex(ValueError, "not in contract-versions"):
            validate(self.root, check_tags=False)

    def test_missing_active_binding_group(self):
        self.bindings["releaseGroups"] = [{"specVersion": "0.2.0", "releases": {}}]
        self.write()
        with self.assertRaisesRegex(ValueError, "no binding group"):
            validate(self.root, check_tags=False)


if __name__ == "__main__":
    unittest.main()
