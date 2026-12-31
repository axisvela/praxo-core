from __future__ import annotations

import copy
import json
import shutil
import tempfile
import unittest
from pathlib import Path

from scripts.checks.check_contract_versions import ROOT
from scripts.checks.check_published_package_bindings import load_bindings, validate_bindings


class PublishedPackageBindingTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        for rel in (
            "spec/published-package-bindings.json",
            "spec/contract-versions.json",
            "language/registry-metadata.json",
            "spec/vectors",
        ):
            source = ROOT / rel
            target = self.root / rel
            if source.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target)
        catalog = json.loads((ROOT / "spec/contract-versions.json").read_text(encoding="utf-8"))
        for contract in catalog["versions"].values():
            rel = contract.get("vectors")
            if rel and rel != "vectors":
                target = self.root / "spec" / rel
                target.mkdir(parents=True, exist_ok=True)
        self.bindings = load_bindings(self.root)

    def validate(self):
        return validate_bindings(self.root, self.bindings)

    def test_repository_bindings_are_valid(self):
        self.assertGreaterEqual(validate_bindings(ROOT), 20)

    def test_schema_and_empty_rows_rejected(self):
        for schema in (None, 0, 2, "1"):
            broken = copy.deepcopy(self.bindings)
            broken["schema"] = schema
            with self.subTest(schema=schema), self.assertRaises(ValueError):
                validate_bindings(self.root, broken)
        with self.assertRaisesRegex(ValueError, "must not be empty"):
            validate_bindings(self.root, {"schema": 1, "bindings": []})
        with self.assertRaisesRegex(ValueError, "must be an object"):
            validate_bindings(self.root, {"schema": 1, "bindings": [None]})

    def test_row_field_validation(self):
        for field in ("language", "registry", "package", "publishedVersion", "sourceTag", "specVersion"):
            broken = copy.deepcopy(self.bindings)
            del broken["bindings"][0][field]
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, "missing fields"):
                validate_bindings(self.root, broken)
            broken = copy.deepcopy(self.bindings)
            broken["bindings"][0][field] = " "
            with self.subTest(field=field, blank=True), self.assertRaisesRegex(ValueError, "missing fields"):
                validate_bindings(self.root, broken)
        broken = copy.deepcopy(self.bindings)
        broken["bindings"][0]["extra"] = "x"
        with self.assertRaisesRegex(ValueError, "unexpected fields"):
            validate_bindings(self.root, broken)

    def test_duplicates_and_unknown_language_rejected(self):
        broken = copy.deepcopy(self.bindings)
        broken["bindings"].append(copy.deepcopy(broken["bindings"][0]))
        with self.assertRaisesRegex(ValueError, "duplicate published package binding"):
            validate_bindings(self.root, broken)

        broken = copy.deepcopy(self.bindings)
        row = broken["bindings"][0]
        row["language"] = "Unknown"
        with self.assertRaisesRegex(ValueError, "no published registry metadata"):
            validate_bindings(self.root, broken)

    def test_registry_package_and_version_mismatches_rejected(self):
        for field, value in (("registry", "Other"), ("package", "other-package"), ("publishedVersion", "9.9.9")):
            broken = copy.deepcopy(self.bindings)
            broken["bindings"][0][field] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                validate_bindings(self.root, broken)

    def test_spec_version_and_source_tag_validation(self):
        broken = copy.deepcopy(self.bindings)
        broken["bindings"][0]["specVersion"] = "9.9.9"
        with self.assertRaisesRegex(ValueError, "not an active or supported contract"):
            validate_bindings(self.root, broken)

        broken = copy.deepcopy(self.bindings)
        broken["bindings"][0]["sourceTag"] = "wrong/v0.0.0"
        with self.assertRaisesRegex(ValueError, "sourceTag"):
            validate_bindings(self.root, broken)

        metadata = json.loads((self.root / "language/registry-metadata.json").read_text(encoding="utf-8"))
        language = self.bindings["bindings"][0]["language"]
        current = next(row for row in self.bindings["bindings"] if row["language"] == language)
        if current["sourceTag"] == metadata[language]["tag"]:
            broken = copy.deepcopy(self.bindings)
            next(row for row in broken["bindings"] if row["language"] == language)["specVersion"] = "0.2.0"
            with self.assertRaisesRegex(ValueError, "current source binding"):
                validate_bindings(self.root, broken)

    def test_missing_metadata_language_rejected(self):
        broken = copy.deepcopy(self.bindings)
        broken["bindings"].pop()
        with self.assertRaisesRegex(ValueError, "missing languages"):
            validate_bindings(self.root, broken)

    def test_unreadable_file_rejected(self):
        (self.root / "spec/published-package-bindings.json").write_text("{bad", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "unreadable"):
            load_bindings(self.root)


if __name__ == "__main__":
    unittest.main()
