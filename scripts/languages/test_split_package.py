import tempfile
import unittest
from pathlib import Path

from scripts.languages import split_package


class SplitPackageTests(unittest.TestCase):
    def test_catalog_scoped_components_are_included(self):
        for language, spec in split_package.SPECS.items():
            if "spec/contract-versions.json" not in spec.get("root_files", ()):
                continue
            with self.subTest(language=language):
                _, files, _ = split_package.payload(language)
                self.assertIn("spec/contract-0.4.0/configuration.json", files)
                self.assertIn("spec/contract-0.5.0/profile.json", files)
                self.assertIn("spec/contract-0.5.0/correlation.json", files)
                self.assertIn("spec/contract-0.5.0/cor.json", files)

    def test_each_split_builds_a_complete_payload(self):
        for language in split_package.SPECS:
            with self.subTest(language=language):
                version, files, _ = split_package.payload(language)
                self.assertRegex(version, r"^\d+\.\d+\.\d+$")
                self.assertIn("README.md", files)
                self.assertIn("README.zh-CN.md", files)
                self.assertIn("REGISTRY.md", files)
                self.assertIn("VERSION", files)

    def test_stage_and_check_round_trip(self):
        for language in split_package.SPECS:
            with self.subTest(language=language), tempfile.TemporaryDirectory() as directory:
                _, files, _ = split_package.payload(language)
                output = Path(directory) / language
                split_package.stage(output, files)
                split_package.check(output, files)
                split_package.check(output, files, managed_only=True)

    def test_check_rejects_mutation(self):
        _, files, _ = split_package.payload("v")
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "v"
            split_package.stage(output, files)
            (output / "VERSION").write_text("0.0.0\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "changed.*VERSION"):
                split_package.check(output, files)

    def test_stage_rejects_nonempty_output(self):
        _, files, _ = split_package.payload("nim")
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "nim"
            output.mkdir()
            (output / "extra").write_text("x", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "nonempty"):
                split_package.stage(output, files)


if __name__ == "__main__":
    unittest.main()
