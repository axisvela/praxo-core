import json
import tempfile
import unittest
from pathlib import Path

from scripts.release import release_notes as rn


class ReleaseNotesTests(unittest.TestCase):
    def test_extracts_plain_and_bracketed_versions(self):
        text = (
            "# Changelog\n\n## Unreleased\n\n"
            "## [2.18.0] - 2026-12-18\n\n- fixed a\n\n"
            "## 2.17.0 - 2026-12-14\n\n- old\n"
        )
        self.assertEqual(
            rn.extract_changelog(text, "2.18.0"),
            ("2.18.0 - 2026-12-18", "- fixed a"),
        )
        self.assertEqual(
            rn.extract_changelog(text, "2.17.0"),
            ("2.17.0 - 2026-12-14", "- old"),
        )

    def test_requires_matching_nonempty_section(self):
        with self.assertRaises(ValueError):
            rn.extract_changelog("## 1.0.0 - date\n", "2.0.0")
        with self.assertRaises(ValueError):
            rn.extract_changelog("## 1.0.0 - date\n\n## 0.9.0\n- old\n", "1.0.0")

    def test_canonical_and_mirror_bodies_include_changelog(self):
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            (root / "language").mkdir()
            (root / "language/registry-metadata.json").write_text(
                json.dumps({"Julia": {"dir": "language/julia", "tag": "julia/v0.16.0"}}),
                encoding="utf-8",
            )
            sdk = root / "language/julia"
            sdk.mkdir()
            (sdk / "CHANGELOG.md").write_text(
                "# Notes\n\n## 0.16.0 - 2026-12-18\n\n- bounded lists\n",
                encoding="utf-8",
            )
            canonical = rn.canonical_release_body("Julia", "0.16.0", "julia/v0.16.0", root)
            mirror = rn.mirror_release_body("Julia", "0.16.0", "julia/v0.16.0", root)
            for body in (canonical, mirror):
                self.assertIn("## Changelog", body)
                self.assertIn("### 0.16.0 - 2026-12-18", body)
                self.assertIn("- bounded lists", body)
            self.assertEqual(rn.resolve_tag("julia/v0.16.0", root), ("Julia", "0.16.0"))


if __name__ == "__main__":
    unittest.main()
