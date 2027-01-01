import io
import json
import re
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from scripts.discovery.sync_support_status import main as sync_support_status, replace_freshness


ROOT = Path(__file__).resolve().parents[2]


class RoadmapTests(unittest.TestCase):
    def test_registry_intro_separates_source_and_distribution_without_duplicate_versions(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                text = (ROOT / "docs" / prefix / "languages/registry-status.md").read_text(encoding="utf-8")
                intro = text.split("\n## ", 1)[0]
                for marker in ("31", "30", "12", "COBOL", "`0.5.0`", "`0.4.0`",
                               "mirror/split", "GitHub Release", "2026-11-29", "language/registry-metadata.json"):
                    self.assertIn(marker, intro)
                self.assertNotIn("All 30 released Core Framework Implementations", intro)
                self.assertNotIn("全部 30 个已发布 Core", intro)
                self.assertNotRegex(intro, r"`v?(?:2\.\d+\.\d+|0\.(?![45]\.0\b)\d+\.\d+)(?:-\d+)?`")

    def test_adoption_stages_are_unique_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                text = (ROOT / "docs" / prefix / "project/planning/roadmap.md").read_text(encoding="utf-8")
                stages = re.findall(r"^\| ([0-5])\. ", text, re.MULTILINE)
                self.assertEqual(stages, list("012345"))

    def test_language_matrix_renders_as_single_table(self):
        text = (ROOT / "spec" / "languages.md").read_text(encoding="utf-8")
        matrix = text.split("## Matrix\n", 1)[1].split("\n## CI Coverage", 1)[0]
        rows = [line for line in matrix.splitlines() if line.strip()]
        self.assertEqual(len(rows), 51)
        for line in rows:
            self.assertTrue(line.startswith("| "), f"matrix line is not a table row: {line[:40]!r}")
        markdown = __import__("markdown")
        html = markdown.markdown(matrix, extensions=["tables"])
        self.assertEqual(html.count("<table>"), 1)
        self.assertEqual(html.count("<tr>"), 50)

    def test_memory_status_names_source_and_published_scope(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                text = (ROOT / "docs" / prefix / "project/status/contract-status.md").read_text(encoding="utf-8")
                row = next(line for line in text.splitlines() if line.startswith("| ") and "73da5139" in line)
                for marker in ("Go", "2.9.0", "system", "SDK"):
                    self.assertIn(marker, row)

    def test_tutorial_does_not_claim_identical_schemas(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                text = (ROOT / "docs" / prefix / "guides/structured-output-tutorial.md").read_text(encoding="utf-8")
                self.assertIn("`name`", text)
                self.assertNotIn("Each example validates `title`, `summary`, and `tags`", text)
                self.assertNotIn("每个示例都会在返回模型输出前校验", text)

    def test_reference_applications_are_ordered_and_bilingual(self):
        expected = ["PHP", "Java", "Elixir / Erlang", "Go", "C++ / Rust", "COBOL", "Julia", "Ruby"]
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                delivery = (ROOT / "docs" / prefix / "project/status/delivery-history.md").read_text(encoding="utf-8")
                rows = re.findall(r"^\| ([1-8]) \| ([^|]+) \|", delivery, re.MULTILINE)
                self.assertEqual(rows, [(str(i), name) for i, name in enumerate(expected, 1)])
                roadmap = (ROOT / "docs" / prefix / "project/planning/roadmap.md").read_text(encoding="utf-8")
                for marker in ("Laravel", "Spring Boot", "OTP", "Rails", "P0", "P1", "P2"):
                    self.assertIn(marker, delivery + roadmap)

    def test_tutorial_ci_snapshot_replaces_pending_status(self):
        for prefix in ("", "zh-CN/"):
            for page in ("project/planning/roadmap.md", "getting-started/tutorial-plan.md",
                         "getting-started/runtime-scenario-design.md",
                         "project/evaluation/verification-core-and-execution.md"):
                with self.subTest(language=prefix, page=page):
                    text = (ROOT / "docs" / prefix / page).read_text(encoding="utf-8")
                    self.assertIn("dfdfd558", text)
                    self.assertIn("45537631891", text)
                    if "runtime-scenario-design" not in page:
                        self.assertNotRegex(text, r"(?i)CI job.{0,30}not yet run")
                        self.assertNotRegex(text, r"CI job.{0,20}尚未运行")

    def test_selection_plan_keeps_unrun_status_and_existing_upgrade_evidence(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                text = (ROOT / "docs" / prefix / "project/evaluation/adoption-baseline.md").read_text(encoding="utf-8")
                self.assertIn("Agent Selection Benchmark", text)
                self.assertIn("upgrade-python-002", text)
                self.assertIn("top-1/top-3", text)
                self.assertNotIn("No upgrade or retention results exist", text)
                self.assertNotIn("没有升级或留存数据", text)

    def test_verification_registry_links_match_current_releases(self):
        registry = (ROOT / "docs/languages/registry-status.md").read_text(encoding="utf-8")
        versions = {}
        for line in registry.splitlines():
            if not line.startswith("| "):
                continue
            cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
            if len(cells) >= 3 and re.fullmatch(r"`[^`]+`", cells[2]):
                versions[cells[0]] = cells[2].strip("`")
        packages = (
            ("Python", "praxo-core"),
            ("TypeScript", "@axisvela/praxo-core"),
            ("Java", "com.axisvela:praxo-core"),
            ("Rust", "praxo-core"),
            ("C#", "Praxo.Core"),
            ("Elixir", "praxo_core"),
            ("Erlang", "praxo_core_erlang"),
            ("Ruby", "praxo-core"),
            ("Lua", "praxo-core"),
            ("PHP", "axisvela/praxo-core"),
            ("Dart", "praxo_core"),
            ("D", "praxo-core"),
            ("PowerShell Core", "praxo-core-ps"),
            ("Perl", "Praxo-Core"),
        )
        for prefix, heading, end in (
            ("", "## Public Evidence Links", "## Not Claimed"),
            ("zh-CN/", "## 公开证据链接", "## 未声明"),
        ):
            text = (ROOT / "docs" / prefix / "project/evaluation/verification-evidence.md").read_text(encoding="utf-8")
            block = text.split(heading, 1)[1].split(end, 1)[0]
            for registry_name, label in packages:
                with self.subTest(language=prefix, package=label):
                    self.assertIn(f"{label} {versions[registry_name]}", block)

    def test_reference_applications_use_language_application_directory(self):
        apps = sorted((ROOT / "language").glob("*/application"))
        self.assertTrue(any(path.parent.name == "php" for path in apps))
        for path in apps:
            with self.subTest(application=path.as_posix()):
                self.assertTrue((path / "README.md").is_file())
        self.assertFalse((ROOT / "language/php/Tutorial/laravel-business-agent").exists())
        php = ROOT / "language/php/application"
        self.assertTrue((php / "README.md").is_file())
        self.assertFalse((php / "composer.json").exists())
        for name in ("content-review", "ai-editorial-studio"):
            with self.subTest(variant=name):
                self.assertTrue((php / name / "README.md").is_file())
        ai_readme = (php / "ai-editorial-studio/README.md").read_text(encoding="utf-8")
        self.assertIn("AI-native", ai_readme)
        precursor_readme = (php / "content-review/README.md").read_text(encoding="utf-8")
        self.assertIn("precursor", precursor_readme)
        delivery = (ROOT / "docs/project/status/delivery-history.md").read_text(encoding="utf-8")
        self.assertIn("language/<language>/application/", delivery)

    def test_readme_latest_release_notes_match_current_release(self):
        version = (ROOT / "language/go/VERSION").read_text(encoding="utf-8").strip()
        for readme in ("README.md", "README.zh-CN.md"):
            with self.subTest(readme=readme):
                text = (ROOT / readme).read_text(encoding="utf-8")
                self.assertIn(f"releases/{version}.md", text)

    def test_presentation_releases_match_registry_status(self):
        matrix = (ROOT / "spec/languages.md").read_text(encoding="utf-8")
        registry = (ROOT / "docs/languages/registry-status.md").read_text(encoding="utf-8")
        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        for language in ("Python", "TypeScript", "Java", "Rust", "C#", "Ruby", "PowerShell", "Perl", "Lua"):
            version = metadata[language]["published_version"]
            with self.subTest(language=language):
                row = next(line for line in matrix.splitlines() if line.startswith(f"| {language} |"))
                registry_name = "PowerShell Core" if language == "PowerShell" else language
                published = next(line for line in registry.splitlines() if line.startswith(f"| {registry_name} |"))
                self.assertRegex(row, r"(?:==|@|:)" + re.escape(version) + r"`")
                self.assertIn(f"`{version}`", published)
                self.assertNotIn("publication pending", row)

    def test_current_version_matches_security_support_and_navigation(self):
        version = (ROOT / "language/go/VERSION").read_text(encoding="utf-8").strip()
        major_minor = ".".join(version.split(".")[:2]) + ".x"
        security = (ROOT / "SECURITY.md").read_text(encoding="utf-8")
        self.assertIn(f"| `{major_minor}` | current release line", security)
        for page in (
            "ROADMAP.md",
            "docs/project/planning/roadmap.md",
            "docs/zh-CN/project/planning/roadmap.md",
        ):
            with self.subTest(page=page):
                text = (ROOT / page).read_text(encoding="utf-8")
                self.assertIn(f"`{version}`", text)
        self.assertTrue((ROOT / "docs" / "releases" / f"{version}.md").is_file())
        mkdocs = (ROOT / "mkdocs.yml").read_text(encoding="utf-8")
        self.assertIn(f"releases/{version}.md", mkdocs)

    def test_release_index_rows_do_not_contain_literal_newlines(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "releases/index.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertNotIn("\\n|", text)

    def test_status_headers_separate_root_and_go_releases(self):
        root_version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
        version = (ROOT / "language/go/VERSION").read_text(encoding="utf-8").strip()
        major_minor = ".".join(version.split(".")[:2]) + ".x"
        for prefix in ("", "zh-CN/"):
            for page in ("project/status/contract-status.md",
                         "project/evaluation/verification-evidence.md", "security/index.md"):
                with self.subTest(language=prefix, page=page):
                    text = (ROOT / "docs" / prefix / page).read_text(encoding="utf-8")
                    header = text.split("\n## ", 1)[0]
                    self.assertIn(f"`{version}`", header)
                    if page == "security/index.md":
                        self.assertIn(f"`{major_minor}`", header)
                        self.assertIn(root_version, header)
                    else:
                        self.assertNotIn("Current core release:", header)
                        self.assertNotIn("当前核心版本", header)
                        if prefix:
                            self.assertIn(f"根公共部分发布：`{root_version}`", header)
                            self.assertIn(f"Go 参考源码/模块发布：`{version}`", header)
                        else:
                            self.assertIn(f"Root common part release: `{root_version}`", header)
                            self.assertIn(f"Go reference source/module release: `{version}`", header)

    def test_support_freshness_matches_recorded_versions(self):
        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "languages/support.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertEqual(text, replace_freshness(text, metadata, chinese=bool(prefix)),
                                 "run python -m scripts.discovery.sync_support_status")

    def test_source_governance_status_is_explicit_and_bilingual(self):
        version = (ROOT / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip()
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                roadmap = (ROOT / "docs" / prefix / "project/planning/roadmap.md").read_text(encoding="utf-8")
                current = roadmap.split("\n## ", 2)[1]
                self.assertIn(f"`{version}`", current)
                self.assertIn("NewLegacy", current)
                status = (ROOT / "docs" / prefix / "project/status/contract-status.md").read_text(encoding="utf-8")
                row = next(line for line in status.splitlines() if line.startswith("| Standard Embedding |"))
                for marker in ("agent.New", "Policy", "Scope", "NewLegacy", version):
                    self.assertIn(marker, row)

    def test_registry_version_links_are_bilingual(self):
        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        tables = []
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "languages/registry-status.md").read_text(encoding="utf-8")
            rows = {}
            for line in text.splitlines():
                if not line.startswith("| "):
                    continue
                cells = [cell.strip() for cell in line.strip("|").split("|")]
                if len(cells) == 5 and re.fullmatch(r"`[^`]+`", cells[2]):
                    rows[cells[0]] = (cells[2], cells[3])
                    key = {"Octave": "GNU Octave", "PowerShell Core": "PowerShell"}.get(cells[0], cells[0])
                    if key in metadata and cells[2] != "`unversioned`":
                        with self.subTest(language=prefix, implementation=key):
                            self.assertEqual(cells[2].strip("`").lstrip("v"),
                                             metadata[key]["published_version"].lstrip("v"))
            self.assertGreater(len(rows), 20)
            tables.append(rows)
        self.assertEqual(*tables)


class SupportStatusProjectionTests(unittest.TestCase):
    def setUp(self):
        self.entry = {"source_version": "v2.15.0", "published_version": "v2.14.0",
                      "registry": "fixture", "url": "https://example.com/package",
                      "status": "published", "tier": "Core"}
        self.metadata = {"Go": self.entry}
        self.english = "Evidence stays.\n### Registry freshness against code\nstale\nDo not install a source-tag-only language.\nHistory stays.\n"
        self.chinese = "证据保留。\n### 注册表相对代码的新旧状态\n旧表\n不要从注册表安装只有源码标签的语言。\n历史保留。\n"

    def test_projection_preserves_evidence_and_detects_version_drift(self):
        text = replace_freshness(self.english, self.metadata)
        self.assertTrue(text.startswith("Evidence stays.\n"))
        self.assertTrue(text.endswith("History stays.\n"))
        self.assertIn("| Go | `2.15.0` |", text)
        self.assertIn("recorded versions differ", text)
        self.assertEqual(text, replace_freshness(text, self.metadata))
        self.entry["published_version"] = "2.15.0"
        updated = replace_freshness(text, self.metadata)
        self.assertNotEqual(text, updated)
        self.assertIn("recorded versions equal", updated)
        self.assertIn("do not establish installation, contract or adoption acceptance", updated.replace("\n", " "))

    def test_unpublished_or_incomplete_records_do_not_imply_availability(self):
        for change in ({"published_version": ""}, {"url": ""}, {"status": "prepared"},
                       {"status": "source-only"}):
            with self.subTest(change=change):
                result = replace_freshness(self.english, {"Go": self.entry | change})
                self.assertIn("no recorded publication", result)
                self.assertIn("availability not inferred", result)
                self.assertNotIn("recorded versions equal", result)

    def test_chinese_and_core_scope(self):
        metadata = self.metadata | {"Shared": self.entry | {"tier": "Shared"}}
        result = replace_freshness(self.chinese, metadata, chinese=True)
        self.assertIn("记录版本不同", result)
        self.assertNotIn("| Shared |", result)
        self.assertTrue(result.startswith("证据保留。\n"))
        self.assertTrue(result.endswith("历史保留。\n"))

    def test_chinese_anchor_is_preserved(self):
        anchored = self.chinese.replace("### 注册表相对代码的新旧状态\n", "### 注册表相对代码的新旧状态 {#_6}\n")
        result = replace_freshness(anchored, self.metadata, chinese=True)
        self.assertIn("### 注册表相对代码的新旧状态 {#_6}\n", result)
        self.assertEqual(result, replace_freshness(result, self.metadata, chinese=True))

    def test_missing_duplicate_or_reversed_boundaries_fail(self):
        for text in ("", self.english.replace("### ", "## "),
                     self.english + self.english, "Do not install a source-tag-only language\n### Registry freshness against code\n"):
            with self.subTest(text=text), self.assertRaises(ValueError):
                replace_freshness(text, self.metadata)

    def test_check_mode_is_read_only_and_write_is_idempotent(self):
        with tempfile.TemporaryDirectory() as directory, redirect_stdout(io.StringIO()):
            root = Path(directory)
            (root / "language").mkdir()
            (root / "language/registry-metadata.json").write_text(json.dumps(self.metadata), encoding="utf-8")
            for prefix, text in (("", self.english), ("zh-CN/", self.chinese)):
                path = root / "docs" / prefix / "languages/support.md"
                path.parent.mkdir(parents=True)
                path.write_text(text, encoding="utf-8")
            self.assertEqual(sync_support_status(["--check"], root), 1)
            self.assertEqual((root / "docs/languages/support.md").read_text(encoding="utf-8"), self.english)
            self.assertEqual(sync_support_status([], root), 0)
            self.assertEqual(sync_support_status(["--check"], root), 0)
            self.assertEqual(sync_support_status([], root), 0)
            english = root / "docs/languages/support.md"
            english.write_text(self.english, encoding="utf-8")
            (root / "docs/zh-CN/languages/support.md").write_text("missing boundaries\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                sync_support_status([], root)
            self.assertEqual(english.read_text(encoding="utf-8"), self.english)


if __name__ == "__main__":
    unittest.main()
