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
        (self.root / "VERSION").write_text("2.20.0\n", encoding="utf-8")
        go = self.root / "language" / "go"
        go.mkdir(parents=True)
        (go / "VERSION").write_text("2.20.0\n", encoding="utf-8")
        (self.root / "language" / "registry-metadata.json").write_text(
            json.dumps({"Go": {"tag": "go/v2.20.0"}}), encoding="utf-8")
        self.spec = self.root / "spec"
        self.spec.mkdir()
        (self.spec / "SPEC_VERSION").write_text("0.3.0\n", encoding="utf-8")
        self.catalog = {"schema": 1, "versions": {
            "0.2.0": {"status": "supported", "vectors": "vectors-0.2.0", "wire": "wire-0.2.0"},
            "0.3.0": {"status": "active", "vectors": "vectors", "wire": "wire"},
        }}
        self.bindings = {"schema": 1, "releaseGroups": [
            {"specVersion": "0.2.0", "releases": {"Lisp": "lisp/v0.1.0"}},
            {"specVersion": "0.3.0", "releases": {"Go": "go/v2.20.0"}},
        ]}
        self.write()

    def write(self):
        (self.spec / "contract-versions.json").write_text(
            json.dumps(self.catalog), encoding="utf-8")
        (self.spec / "implementation-bindings.json").write_text(
            json.dumps(self.bindings), encoding="utf-8")

    def tags(self):
        return {"spec/v0.3.0", "v2.20.0", "go/v2.20.0"}

    def test_repository(self):
        validate(ROOT, check_tags=False)

    def test_valid_with_tag(self):
        validate(self.root, tags=self.tags())

    def test_missing_active_tag(self):
        with self.assertRaisesRegex(ValueError, "missing contract tag"):
            validate(self.root, tags={"v2.20.0", "go/v2.20.0"})

    def test_missing_root_tag(self):
        with self.assertRaisesRegex(ValueError, "missing root release tag"):
            validate(self.root, tags={"spec/v0.3.0", "go/v2.20.0"})

    def test_missing_go_source_tag_is_not_satisfied_by_root_tag(self):
        with self.assertRaisesRegex(ValueError, "missing Go source tag"):
            validate(self.root, tags={"spec/v0.3.0", "v2.20.0"})

    def test_legacy_unprefixed_go_source_tag_is_identified_by_metadata(self):
        (self.root / "language/registry-metadata.json").write_text(
            json.dumps({"Go": {"tag": "v2.20.0"}}), encoding="utf-8")
        validate(self.root, tags={"spec/v0.3.0", "v2.20.0"})

    def test_go_source_tag_must_match_go_version(self):
        (self.root / "language/registry-metadata.json").write_text(
            json.dumps({"Go": {"tag": "go/v2.21.0"}}), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "does not match"):
            validate(self.root, check_tags=False)

    def test_invalid_root_version(self):
        (self.root / "VERSION").write_text("v2.20\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "invalid VERSION"):
            validate(self.root, check_tags=False)

    def test_invalid_go_version(self):
        (self.root / "language/go/VERSION").write_text("2.20.0-rc.1\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "invalid Go VERSION"):
            validate(self.root, check_tags=False)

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
