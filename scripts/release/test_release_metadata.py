import json
import tempfile
import unittest
from pathlib import Path

from scripts.release import check_release_metadata as metadata


ROOT = Path(__file__).resolve().parents[2]


class ReleaseMetadataTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)

    def write(self, relative, text):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def build(self, version="2.6.0", spec="0.2.0", package_version=None, go_version=None):
        go_version = go_version or version
        package_version = package_version or go_version
        self.write("VERSION", version + "\n")
        self.write("language/go/VERSION", go_version + "\n")
        self.write("language/registry-metadata.json", json.dumps({"Go": {"published_version": "v" + go_version}}))
        self.write(f"language/go/api/{go_version}.txt", "declaration\n")
        self.write(f"docs/releases/{version}.md", f"# PRAXO-CORE {version}\n")
        self.write(f"docs/zh-CN/releases/{version}.md", f"# PRAXO-CORE {version}\n")
        self.write(
            "docs/releases/index.md",
            f"Core `{version}` is the current framework release.\n\n| {version} | [notes]({version}.md) |\n",
        )
        self.write(
            "docs/zh-CN/releases/index.md",
            f"当前框架核心版本为 `{version}`。\n\n| {version} | [说明]({version}.md) |\n",
        )
        changelog = f"# Changelog\n\n## [{version}] - 2026-11-07\n"
        if go_version != version:
            changelog += f"\n## [{go_version}] - 2026-11-08\n"
        self.write("CHANGELOG.md", changelog)
        self.write("language/go/go.mod", "module github.com/axisvela/praxo-core-go/v2\n\ngo 1.25.0\n")
        self.write("spec/SPEC_VERSION", spec + "\n")
        self.write(
            "docs/getting-started/agent-integration.json",
            json.dumps({"specVersion": spec, "languages": [{"language": "Go", "version": package_version}]}),
        )
        self.write(
            "README.md",
            f"go get github.com/axisvela/praxo-core-go/v2@v{go_version}\n\n"
            f"- [Latest release notes](docs/releases/{version}.md)\n",
        )
        self.write(
            "docs/index.md",
            f"go get github.com/axisvela/praxo-core-go/v2@v{go_version}\n\n"
            f"See the [release notes](releases/{version}.md)\n",
        )
        self.write(
            "docs/zh-CN/index.md",
            f"go get github.com/axisvela/praxo-core-go/v2@v{go_version}\n\n"
            f"查看[最新发布说明](releases/{version}.md)\n",
        )
        self.write("docs/project/evaluation/verification-evidence.md", "CI behavior job at commit `b6218e5`.\n")
        self.write("docs/zh-CN/project/evaluation/verification-evidence.md", "commit `b6218e5` 的 CI behavior job。\n")
        self.write("docs/languages/behavior-lab-matrix.md", f"| Revision | `{'a' * 40}` |\n")
        self.write("docs/zh-CN/languages/behavior-lab-matrix.md", f"| Revision | `{'a' * 40}` |\n")

    def errors(self):
        return metadata.validate(self.root)

    def prepare(self):
        self.build(version="2.13.0")
        self.write("VERSION", "2.14.0\n")
        self.write("language/go/VERSION", "2.14.0\n")
        self.write("language/go/api/2.14.0.txt", "declaration\n")
        self.write(
            "docs/getting-started/agent-integration.json",
            json.dumps({"specVersion": "0.2.0", "languages": [{"language": "Go", "version": "2.14.0"}]}),
        )
        for relative in ("README.md", "docs/index.md", "docs/zh-CN/index.md"):
            path = self.root / relative
            self.write(relative, path.read_text(encoding="utf-8").replace("2.13.0", "2.14.0"))
        self.write("CHANGELOG.md", "# Changelog\n\n## Unreleased\n\n## [2.14.0] - Prepared\n")
        for directory in ("docs/releases", "docs/zh-CN/releases"):
            self.write(f"{directory}/2.14.0.md", "# PRAXO-CORE 2.14.0\n\n**Status:** prepared\n")
            path = self.root / directory / "index.md"
            text = path.read_text(encoding="utf-8")
            text = text.replace("| 2.13.0 |", "| 2.14.0 | **prepared**; [notes](2.14.0.md) |\n| 2.13.0 |")
            self.write(f"{directory}/index.md", text)

    def test_prepared_source_keeps_published_entry_points(self):
        self.prepare()
        self.assertEqual(self.errors(), [])

    def test_common_and_go_versions_can_diverge(self):
        self.build(version="2.6.0", go_version="2.7.0")
        self.assertEqual(self.errors(), [])

    def test_go_snapshot_tracks_go_version_independently(self):
        self.build(version="2.6.0", go_version="2.7.0")
        (self.root / "language/go/api/2.7.0.txt").unlink()
        self.assertTrue(any("API snapshot" in error for error in self.errors()))

    def test_source_tag_does_not_imply_registry_publication(self):
        self.prepare()
        for directory in ("docs/releases", "docs/zh-CN/releases"):
            self.write(f"{directory}/2.14.0.md",
                       "# PRAXO-CORE 2.14.0\n\n**Status:** source tagged\n**Tag:** `v2.14.0`\n")
            path = self.root / directory / "index.md"
            self.write(f"{directory}/index.md",
                       path.read_text(encoding="utf-8").replace("**prepared**", "**source tagged**"))
        self.assertEqual(self.errors(), [])
        for mutation, expected in (
            ("**Tag:** `v2.13.0`", "matching Tag field"),
            ("**Published:** 2026-12-07", "must not claim"),
        ):
            with self.subTest(mutation=mutation):
                self.write("docs/releases/2.14.0.md",
                           "# PRAXO-CORE 2.14.0\n\n**Status:** source tagged\n" + mutation + "\n")
                self.assertTrue(any(expected in error for error in self.errors()))

    def test_bilingual_pending_source_statuses_must_match(self):
        self.prepare()
        self.write("docs/releases/2.14.0.md",
                   "# PRAXO-CORE 2.14.0\n\n**Status:** source tagged\n**Tag:** `v2.14.0`\n")
        self.assertTrue(any("bilingual source statuses" in error for error in self.errors()))

    def test_prepared_notes_require_explicit_status_in_both_languages(self):
        for directory in ("docs/releases", "docs/zh-CN/releases"):
            with self.subTest(directory=directory):
                self.prepare()
                self.write(f"{directory}/2.14.0.md", "# PRAXO-CORE 2.14.0\n")
                self.assertTrue(any("must declare" in error for error in self.errors()))

    def test_prepared_notes_cannot_claim_publication_or_tag(self):
        for claim in ("**Released:** 2026-12-04", "**Published:** 2026-12-04", "Source tag `v2.14.0`."):
            with self.subTest(claim=claim):
                self.prepare()
                self.write("docs/releases/2.14.0.md", "# PRAXO-CORE 2.14.0\n\n**Status:** prepared\n" + claim)
                self.assertTrue(any("must not claim" in error for error in self.errors()))

    def test_prepared_index_row_requires_explicit_status(self):
        self.prepare()
        path = self.root / "docs/releases/index.md"
        self.write("docs/releases/index.md", path.read_text(encoding="utf-8").replace("**prepared**; ", ""))
        self.assertTrue(any("explicitly prepared" in error for error in self.errors()))

    def test_prepared_index_cannot_claim_current_release(self):
        self.prepare()
        path = self.root / "docs/releases/index.md"
        self.write("docs/releases/index.md", path.read_text(encoding="utf-8") + "\nCore `2.14.0` is the current framework release.\n")
        self.assertTrue(any("must not be represented as published" in error for error in self.errors()))

    def test_public_entry_points_reject_stale_pins_and_allow_current_or_unpinned(self):
        self.prepare()
        for relative in ("README.md", "docs/index.md", "docs/zh-CN/index.md"):
            path = self.root / relative
            original = path.read_text(encoding="utf-8")
            for claim in ("@v2.13.0",):
                with self.subTest(relative=relative, claim=claim):
                    self.prepare()
                    self.write(relative, original + "\ngo get github.com/axisvela/praxo-core-go/v2" + claim + "\n")
                    self.assertTrue(any("stale Go install pin" in error for error in self.errors()))
            with self.subTest(relative=relative, current=True):
                self.prepare()
                self.write(relative, original + "\ngo get github.com/axisvela/praxo-core-go/v2@v2.14.0\n")
                self.assertEqual(self.errors(), [])

    def test_agent_map_must_use_current_source_or_published_version(self):
        self.prepare()
        self.write("docs/getting-started/agent-integration.json", json.dumps({"specVersion": "0.2.0", "languages": [{"language": "Go", "version": "2.12.0"}]}))
        self.assertTrue(any("Go version" in error for error in self.errors()))
        self.write("docs/getting-started/agent-integration.json", json.dumps({"specVersion": "0.2.0", "languages": [{"language": "Go", "version": "2.13.0"}]}))
        self.assertEqual(self.errors(), [])

    def test_prepared_version_cannot_be_current_release_marker(self):
        self.prepare()
        for directory in ("docs/releases", "docs/zh-CN/releases"):
            path = self.root / directory / "index.md"
            self.write(
                f"{directory}/index.md",
                path.read_text(encoding="utf-8").replace(
                    "Core `2.13.0` is the current framework release.",
                    "Core `2.14.0` is the current framework release.",
                ).replace(
                    "当前框架核心版本为 `2.13.0`",
                    "当前框架核心版本为 `2.14.0`",
                ),
            )
        self.assertTrue(any("must not be represented as published" in error for error in self.errors()))

    def test_missing_canonical_published_version_is_rejected(self):
        self.prepare()
        self.write("language/registry-metadata.json", "{}")
        self.assertTrue(any("invalid Go published_version" in error for error in self.errors()))

    def test_current_repository_passes(self):
        self.assertEqual(metadata.validate(ROOT), [])

    def test_valid_fixture_passes(self):
        self.build()
        self.assertEqual(self.errors(), [])

    def test_prerelease_version_is_rejected(self):
        self.build(version="2.6.0-rc.1")
        self.assertTrue(any("pre-release" in error for error in self.errors()))

    def test_missing_api_snapshot_is_rejected(self):
        self.build()
        (self.root / "language/go/api/2.6.0.txt").unlink()
        self.assertTrue(any("API snapshot" in error for error in self.errors()))

    def test_stale_release_index_is_rejected(self):
        self.build()
        self.write(
            "docs/releases/index.md",
            "Core `2.5.2` is the current framework release.\n\n| 2.5.2 | [notes](2.5.2.md) |\n",
        )
        self.assertTrue(any("first release row" in error or "current-version" in error
                            for error in self.errors()))

    def test_go_module_major_must_match_version(self):
        self.build()
        self.write("language/go/go.mod", "module github.com/axisvela/praxo-core\n\ngo 1.25.0\n")
        self.assertTrue(any("must end with /v2" in error for error in self.errors()))

    def test_agent_map_must_match_version(self):
        self.build(package_version="2.5.2")
        self.assertTrue(any("Go version" in error for error in self.errors()))

    def test_recorded_ci_run_cannot_be_labeled_current(self):
        self.build()
        self.write("docs/project/evaluation/verification-evidence.md", "the current CI behavior job\n")
        self.assertTrue(any("must not be labeled current" in error for error in self.errors()))

    def test_behavior_matrix_requires_full_revision(self):
        self.build()
        self.write("docs/languages/behavior-lab-matrix.md", "| Revision | `b6218e5` |\n")
        self.assertTrue(any("40-character Revision" in error for error in self.errors()))


if __name__ == "__main__":
    unittest.main()
