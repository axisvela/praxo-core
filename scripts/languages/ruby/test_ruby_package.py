import tempfile
import unittest
from pathlib import Path

from scripts.languages.ruby import build_ruby_package as package


class RubyPackageTests(unittest.TestCase):
    def test_canonical_payload_has_expected_files(self):
        version, files = package.payload()
        expected = (package.ROOT / "language/ruby/VERSION").read_text(encoding="utf-8").strip()
        self.assertEqual(version, expected)
        self.assertIn("lib/praxo.rb", files)
        self.assertIn("README.md", files)
        self.assertIn("README.zh-CN.md", files)
        self.assertIn("praxo-core.gemspec", files)
        self.assertIn(f"api/{version}.txt", files)

    def test_stage_and_check_round_trip(self):
        _, files = package.payload()
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "ruby"
            package.stage(output, files)
            package.check(output, files)
            package.check(output, files, managed_only=True)

    def test_check_rejects_mutated_file(self):
        _, files = package.payload()
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "ruby"
            package.stage(output, files)
            (output / "VERSION").write_text("0.14.0\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "changed.*VERSION"):
                package.check(output, files)

    def test_stage_rejects_nonempty_output(self):
        _, files = package.payload()
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "ruby"
            output.mkdir()
            (output / "existing").write_text("x", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "nonempty"):
                package.stage(output, files)


if __name__ == "__main__":
    unittest.main()
