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
            self.assertIn("Registry publication and indexing are separate", mirror)
            self.assertNotIn("published from the canonical source workflow", mirror)
            self.assertEqual(rn.resolve_tag("julia/v0.16.0", root), ("Julia", "0.16.0"))

    def test_common_root_tag_uses_root_version_and_changelog(self):
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            (root / "language").mkdir()
            (root / "language/registry-metadata.json").write_text(
                json.dumps({"Go": {"dir": "language/go", "tag": "go/v2.21.0"}}),
                encoding="utf-8",
            )
            (root / "VERSION").write_text("2.22.0\n", encoding="utf-8")
            (root / "CHANGELOG.md").write_text(
                "# Changelog\n\n## [2.22.0] - 2026-12-21\n\n- common change\n",
                encoding="utf-8",
            )
            self.assertEqual(rn.resolve_tag("v2.22.0", root), ("Common", "2.22.0"))
            body = rn.canonical_release_body("Common", "2.22.0", "v2.22.0", root)
            self.assertTrue(body.startswith("PRAXO-CORE 2.22.0.\n"))
            self.assertIn("Source tag: `v2.22.0`", body)
            self.assertIn("- common change", body)

    def test_go_source_tag_resolves_to_go_implementation(self):
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            (root / "language").mkdir()
            (root / "language/registry-metadata.json").write_text(
                json.dumps({"Go": {"dir": "language/go", "tag": "go/v2.21.0"}}),
                encoding="utf-8",
            )
            self.assertEqual(rn.resolve_tag("go/v2.21.0", root), ("Go", "2.21.0"))


if __name__ == "__main__":
    unittest.main()
