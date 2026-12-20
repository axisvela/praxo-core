import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from scripts.checks import check_language_releases as releases


ROOT = Path(__file__).resolve().parents[2]
TAG = "python/v0.8.0"


class LanguageReleaseTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.build()

    def write(self, relative, text):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def build(self):
        self.write(
            "language/registry-metadata.json",
            json.dumps(
                {
                    "Python": {
                        "dir": "language/python",
                        "published_version": "0.7.0",
                        "source_version": "0.8.0",
                        "tag": TAG,
                        "tier": "Core",
                    }
                }
            ),
        )
        self.write("language/python/pyproject.toml", '[project]\nversion = "0.8.0"\n')
        self.write("language/python/README.md", "- Core version: `0.8.0`\n")
        self.write(
            "language/python/CHANGELOG.md",
            "# Python\n\n## 0.8.0 - 2026-11-14\n\n- change\n\n## 0.7.0 - 2026-11-13\n\n- published\n",
        )
        self.write(
            "spec/languages.md",
            "## Matrix\n\n"
            "| Language | Tier | Status | Tag | Maturity | Notes |\n"
            "| --- | --- | --- | --- | --- | --- |\n"
            f"| Python | Core | released | `{TAG}` | complete | source `0.8.0` |\n",
        )
        self.write(
            "docs/languages/registry-status.md",
            "## Source-only or not published to a registry\n\n"
            "| Language | Source tag | Registry state |\n"
            "| --- | --- | --- |\n"
            "| Python | `python/v0.8.0` | source only |\n",
        )
        self.write(
            "docs/languages/support.md",
            "### Registry freshness against code\n\n"
            "| Language | Code/manifest version | Registry latest | Status |\n"
            "| --- | --- | --- | --- |\n"
            "| Python | `0.8.0` | PyPI `0.7.0` | tag released; registry behind |\n",
        )

    def errors(self):
        with patch.object(releases, "_git_tags", return_value={TAG}):
            return releases.validate(self.root)

    def test_current_repository_passes(self):
        self.assertEqual(releases.validate(ROOT, check_tags=False), [])

    def test_valid_fixture_passes(self):
        self.assertEqual(self.errors(), [])

    def test_missing_tag_is_rejected(self):
        with patch.object(releases, "_git_tags", return_value=set()):
            self.assertTrue(any("does not exist" in error for error in releases.validate(self.root)))

    def test_tag_check_can_be_disabled(self):
        with patch.object(releases, "_git_tags", return_value=set()):
            self.assertEqual(releases.validate(self.root, check_tags=False), [])

    def test_manifest_version_must_match_source_version(self):
        self.write("language/python/pyproject.toml", '[project]\nversion = "0.7.0"\n')
        self.assertTrue(any("manifest version" in error for error in self.errors()))

    def test_cmake_package_version_must_match_source_version(self):
        self.write("language/c/VERSION", "0.20.0\n")
        self.write(
            "language/c/CMakeLists.txt",
            "write_basic_package_version_file(\n"
            "    ${CMAKE_CURRENT_BINARY_DIR}/praxo-core-config-version.cmake\n"
            "    VERSION 0.19.0\n"
            "    COMPATIBILITY SameMajorVersion)\n",
        )
        errors = []
        releases._check_metadata(
            self.root,
            {"C": {"source_version": "0.20.0", "tag": "c/v0.20.0", "dir": "language/c"}},
            None,
            errors,
        )
        self.assertTrue(any("CMake package version" in error for error in errors))

    def test_missing_xmake_patch_is_rejected(self):
        self.write(
            "packaging/xmake/packages/p/praxo-core/xmake.lua",
            'package("praxo-core")\n'
            '    add_patches("0.13.0", "patches/0.13.0/time.patch", "' + "0" * 64 + '")\n',
        )
        self.assertTrue(any("patch for 0.13.0 is missing" in error for error in self.errors()))

    def test_xmake_patch_checksum_must_match(self):
        self.write("packaging/xmake/packages/p/praxo-core/patches/0.13.0/time.patch", "patch\n")
        self.write(
            "packaging/xmake/packages/p/praxo-core/xmake.lua",
            'package("praxo-core")\n'
            '    add_patches("0.13.0", "patches/0.13.0/time.patch", "' + "0" * 64 + '")\n',
        )
        self.assertTrue(any("does not match recipe" in error for error in self.errors()))

    def test_go_source_tag_requires_root_or_go_namespace(self):
        self.write("language/go/VERSION", "2.20.0\n")
        errors = []
        releases._check_metadata(
            self.root,
            {"Go": {"source_version": "v2.20.0", "tag": "python/v2.20.0", "dir": "."}},
            None,
            errors,
        )
        self.assertTrue(any("Go.tag must be" in error for error in errors))
        errors = []
        releases._check_metadata(
            self.root,
            {"Go": {"source_version": "v2.20.0", "tag": "go/v2.20.0", "dir": "."}},
            None,
            errors,
        )
        self.assertEqual(errors, [])

    def test_split_readme_metadata_drift_is_rejected(self):
        metadata = json.loads((self.root / "language/registry-metadata.json").read_text())
        metadata["Python"]["spec_version"] = "0.3.0"
        self.write("language/registry-metadata.json", json.dumps(metadata))
        self.write("language/discovery.json", json.dumps({"split_sources": ["python"]}))
        self.write(
            "language/python/README.md",
            "- Core version: `0.8.0`\n- `SPEC_VERSION`: `0.2.0`\nTag shape: `python/v0.7.0`\n",
        )
        errors = self.errors()
        self.assertTrue(any("SPEC_VERSION" in error for error in errors))
        self.assertTrue(any("tag shape" in error for error in errors))

    def test_source_tag_requires_release_notes(self):
        self.write("language/python/CHANGELOG.md", "# Python\n\n## 0.7.0 - 2026-11-14\n")
        self.assertTrue(any("missing release notes" in error for error in self.errors()))

    def test_primary_registry_publish_requires_release_notes(self):
        self.write("language/python/CHANGELOG.md", "# Python\n\n## 0.8.0 - 2026-11-14\n")
        self.assertTrue(
            any("published version '0.7.0'" in error for error in self.errors())
        )

    def test_matrix_status_and_tag_must_match_metadata(self):
        self.write(
            "spec/languages.md",
            "## Matrix\n\n"
            "| Language | Tier | Status | Tag | Maturity | Notes |\n"
            "| --- | --- | --- | --- | --- | --- |\n"
            "| Python | Core | in progress | none | complete | note |\n",
        )
        errors = self.errors()
        self.assertTrue(any("status is 'in progress'" in error for error in errors))
        self.assertTrue(any("tag is 'none'" in error for error in errors))

    def test_matrix_note_source_version_must_match_metadata(self):
        self.write(
            "spec/languages.md",
            "## Matrix\n\n"
            "| Language | Tier | Status | Tag | Maturity | Notes |\n"
            "| --- | --- | --- | --- | --- | --- |\n"
            f"| Python | Core | released | `{TAG}` | complete | source `0.9.0` |\n",
        )
        self.assertTrue(any("note source version" in error for error in self.errors()))

    def test_language_readme_version_must_match_metadata(self):
        self.write("language/python/README.md", "- Core version: `0.7.0`\n")
        self.assertTrue(any("README version" in error for error in self.errors()))

    def test_registry_status_source_tag_must_match_metadata(self):
        self.write(
            "docs/languages/registry-status.md",
            "## Source-only or not published to a registry\n\n"
            "| Language | Source tag | Registry state |\n"
            "| --- | --- | --- |\n"
            "| Python | `python/v0.7.0` | source only |\n",
        )
        self.assertTrue(any("source tag" in error for error in self.errors()))

    def test_support_page_versions_must_match_metadata(self):
        self.write(
            "docs/languages/support.md",
            "### Registry freshness against code\n\n"
            "| Language | Code/manifest version | Registry latest | Status |\n"
            "| --- | --- | --- | --- |\n"
            "| Python | `0.7.0` | PyPI `0.8.0` | stale |\n",
        )
        errors = self.errors()
        self.assertTrue(any("code version" in error for error in errors))
        self.assertTrue(any("registry version" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
