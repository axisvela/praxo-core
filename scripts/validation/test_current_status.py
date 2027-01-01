import io
import json
import re
import shutil
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

from scripts.checks import check_current_status


ROOT = Path(__file__).resolve().parents[2]


class CurrentStatusTests(unittest.TestCase):
    def test_current_bindings_and_bilingual_summaries(self):
        self.assertEqual(check_current_status.validate(ROOT), [])

    def test_inventory_separates_core_samples_bridges_and_planned(self):
        data = check_current_status.inventory(ROOT)
        core = [e for e in data["entries"] if e["tier"].startswith("Core") and e["status"] == "released"]
        other = [e for e in data["entries"] if e["status"] == "released" and not e["tier"].startswith("Core")]
        planned = [e for e in data["entries"] if e["status"] == "planned"]
        self.assertEqual(len(core), 31)
        active_core = [e for e in core if e["boundSpecVersion"] == data["activeSpecVersion"]]
        self.assertEqual(len(active_core), 30)
        self.assertEqual([e["language"] for e in core if e["boundSpecVersion"] != data["activeSpecVersion"]], ["COBOL"])
        self.assertTrue(all(e["boundSpecVersion"] in {data["activeSpecVersion"], "0.4.0"} for e in core))
        self.assertEqual(len(other), 12)
        self.assertTrue(all(e["boundSpecVersion"] is not None for e in other))
        self.assertEqual(len(planned), 6)
        self.assertTrue(all(e["boundSpecVersion"] is None for e in planned))

    def copied_root(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        active = (ROOT / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip()
        records = check_current_status.record_dir(active)
        files = {
            "VERSION", "language/go/VERSION", "CHANGELOG.md", "README.md", "README.zh-CN.md",
            "SECURITY.md", "mkdocs.yml", "docs/index.md", "docs/zh-CN/index.md",
            "spec/SPEC_VERSION", "spec/implementation-bindings.json", "spec/languages.md",
            f"{records}/runners.json", f"{records}/migration.json",
            "spec/release-records/0.4.0/migration.json",
            "language/registry-metadata.json", "language/python/README.md", "ROADMAP.md",
        }
        for relative, _ in (*check_current_status.SOURCE_DECLARATIONS.values(),
                            *check_current_status.EXTRA_DECLARATIONS.values()):
            files.add(relative)
        for entry in check_current_status.inventory(ROOT)["entries"]:
            if entry["status"] == "released" and entry["language"] not in {"Go", "Python", "TypeScript", "Java"} and entry["tier"].startswith("Core"):
                files.add(f"spec/parity/{entry['tag'].split('/')[0]}.md")
        for prefix in ("", "zh-CN/"):
            for page in (*check_current_status.status_pages(active), "languages/support.md",
                         "project/evaluation/verification-evidence.md", "security/index.md"):
                files.add(f"docs/{prefix}{page}")
        for relative in files:
            target = root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / relative, target)
        return root

    def mutate(self, root, relative, before, after):
        path = root / relative
        text = path.read_text(encoding="utf-8")
        self.assertIn(before, text)
        path.write_text(text.replace(before, after, 1), encoding="utf-8")

    def append_text(self, root, relative, extra):
        path = root / relative
        path.write_text(path.read_text(encoding="utf-8") + "\n" + extra + "\n", encoding="utf-8")

    def active(self, root):
        return (root / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip()

    def test_rejects_old_core_count_in_each_roadmap_translation(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                root = self.copied_root()
                data = check_current_status.inventory(root)
                count = len([e for e in data["entries"] if e["status"] == "released"
                             and e["tier"].startswith("Core")
                             and e["boundSpecVersion"] == data["activeSpecVersion"]])
                old = f"All {count} released" if not prefix else f"\u5168\u90e8 {count} \u4e2a\u5df2\u53d1\u5e03"
                new = f"All {count + 1} released" if not prefix else f"\u5168\u90e8 {count + 1} \u4e2a\u5df2\u53d1\u5e03"
                self.mutate(root, f"docs/{prefix}project/planning/roadmap.md", old, new)
                self.assertTrue(any("Core binding summary" in e for e in check_current_status.validate(root)))

    def test_registry_summary_distinguishes_total_and_active_core_counts(self):
        for prefix in ("", "zh-CN/"):
            for old, new in (("31", "32"), ("30", "31")):
                with self.subTest(language=prefix, count=old):
                    root = self.copied_root()
                    relative = f"docs/{prefix}languages/registry-status.md"
                    self.mutate(root, relative, old, new)
                    self.assertTrue(any(relative in e and "Core binding summary" in e
                                        for e in check_current_status.validate(root)))

    def test_rejects_source_declaration_drift_and_ignores_legacy_constant(self):
        root = self.copied_root()
        self.assertEqual(check_current_status.validate(root), [])
        active = self.active(root)
        zig_bound = next(e["boundSpecVersion"] for e in check_current_status.inventory(root)["entries"] if e["language"] == "Zig")
        self.mutate(root, "language/zig/src/contract04/spec.zig",
                    f'SPEC_VERSION = "{zig_bound}"', 'SPEC_VERSION = "0.3.0"')
        self.assertTrue(any("Zig: source/metadata" in e for e in check_current_status.validate(root)))

    def test_rejects_runner_source_contract_drift(self):
        root = self.copied_root()
        active = self.active(root)
        cpp_bound = next(e["boundSpecVersion"] for e in check_current_status.inventory(root)["entries"] if e["language"] == "C++")
        self.mutate(root, "language/cpp/conformance/contract.hpp", f'"{cpp_bound}"', '"0.3.0"')
        self.assertTrue(any("conformance runner declaration" in e for e in check_current_status.validate(root)))

    def test_rejects_stale_claim_count_and_binding_pair_count(self):
        root = self.copied_root()
        active = self.active(root)
        count = check_current_status.inventory(root)["bindingPairCount"]
        status_text = (root / "docs/project/status/contract-status.md").read_text(encoding="utf-8")
        row = re.search(rf"\| Configuration/MCP public release claims \| `{re.escape(active)}` \| (\d+) \|", status_text)
        self.assertIsNotNone(row)
        claims = int(row.group(1))
        self.mutate(root, "docs/project/status/contract-status.md",
                    row.group(0), row.group(0).replace(f"| {claims} |", f"| {claims + 1} |"))
        self.mutate(root, "docs/zh-CN/project/evaluation/maintenance-baseline.md",
                    f"当前清单共 {count} 个", "当前清单共 74 个")
        errors = check_current_status.validate(root)
        self.assertTrue(any("stale binding coverage row" in e for e in errors))
        self.assertTrue(any("binding pair count differs" in e for e in errors))

    def test_rejects_stale_support_tag_in_both_languages(self):
        tag = next(e["tag"] for e in check_current_status.inventory(ROOT)["entries"] if e["language"] == "Nim")
        for prefix in ("", "zh-CN/"):
            root = self.copied_root()
            self.mutate(root, f"docs/{prefix}languages/support.md", f"`{tag}`", "`nim/v0.20.0`")
            self.assertTrue(any("Nim source tag differs" in e for e in check_current_status.validate(root)))

    def test_rejects_missing_staged_tag_note_and_old_python_vectors(self):
        root = self.copied_root()
        active = self.active(root)
        data = check_current_status.inventory(root)
        records = check_current_status.record_dir(active)
        runners_path = root / records / "runners.json"
        runners = json.loads(runners_path.read_text(encoding="utf-8"))
        go_tag = next(e["tag"] for e in data["entries"] if e["language"] == "Go")
        row = next(item for item in runners["runners"] if item["language"] == "Go" and item["releaseTag"] == go_tag)
        row["sourceTagStatus"] = "planned-source-tag-not-created"
        runners_path.write_text(json.dumps(runners, indent=2) + "\n", encoding="utf-8")
        for prefix, old, new in (
            ("", "are staged in source metadata and not created", "are current"),
            ("zh-CN/", "尚未创建", "已创建"),
        ):
            path = root / f"docs/{prefix}languages/registry-status.md"
            path.write_text(path.read_text(encoding="utf-8").replace(old, new), encoding="utf-8")
        python_bound = next(e["boundSpecVersion"] for e in data["entries"] if e["language"] == "Python")
        self.mutate(root, "language/python/README.md",
                    f"current source uses `{python_bound}` vectors", "current source uses `0.3.0` vectors")
        errors = check_current_status.validate(root)
        self.assertTrue(any("staged source tag note" in e for e in errors))
        self.assertTrue(any("stale current vector contract" in e for e in errors))

    def test_rejects_parity_contract_and_tag_prose_drift(self):
        root = self.copied_root()
        d_bound = next(e["boundSpecVersion"] for e in check_current_status.inventory(root)["entries"] if e["language"] == "D")
        self.mutate(root, "spec/parity/d.md", f"- SPEC_VERSION: {d_bound}", "- SPEC_VERSION: 0.3.0")
        self.assertTrue(any("parity contract differs" in e for e in check_current_status.validate(root)))

        data = check_current_status.inventory(ROOT)
        records = check_current_status.record_dir(data["activeSpecVersion"])
        runners = {(row["language"], row["releaseTag"]): row for row in json.loads(
            (ROOT / records / "runners.json").read_text(encoding="utf-8"))["runners"]}
        parity_core = [e for e in data["entries"] if e["status"] == "released"
                       and e["tier"].startswith("Core")
                       and e["language"] not in {"Go", "Python", "TypeScript", "Java"}]
        unpushed_entry = next((e for e in parity_core
                               if runners.get((e["language"], e["tag"]), {}).get("sourceTagStatus") == "pushed-source-tag"), None)
        if unpushed_entry:
            unpushed_root = self.copied_root()
            parity = f"spec/parity/{unpushed_entry['tag'].split('/')[0]}.md"
            self.mutate(
                unpushed_root, parity,
                "source tag pushed to origin",
                f"staged source tag `{unpushed_entry['tag']}` not created on origin",
            )
            self.assertTrue(
                any("stale unpushed current source tag" in e for e in check_current_status.validate(unpushed_root))
            )
        planned_entry = next((e for e in parity_core
                              if runners.get((e["language"], e["tag"]), {}).get("sourceTagStatus") == "planned-source-tag-not-created"), None)
        if planned_entry:
            planned_root = self.copied_root()
            parity = f"spec/parity/{planned_entry['tag'].split('/')[0]}.md"
            path = planned_root / parity
            updated, count = re.subn(
                r"source tag not created yet[^)\n]*(?:\)|$)",
                "source tag pushed to origin",
                path.read_text(encoding="utf-8"),
                count=1,
            )
            self.assertEqual(count, 1)
            path.write_text(updated, encoding="utf-8")
            self.assertTrue(
                any("stale pushed current source tag" in e for e in check_current_status.validate(planned_root))
            )

        bullet_root = self.copied_root()
        cs_source = json.loads((bullet_root / "language/registry-metadata.json").read_text(encoding="utf-8"))["C#"]["source_version"]
        self.mutate(bullet_root, "spec/parity/csharp.md", f"- Source version: {cs_source.removeprefix('v')}", "- Source version: 0.24.0")
        self.assertTrue(
            any("source version bullet" in e for e in check_current_status.validate(bullet_root))
        )

    def test_parity_docs_keep_reference_lint_without_portfolio_fanout(self):
        from scripts.ci.test_ci_changes import classify

        for paths in (["spec/parity/d.md"], ["spec/parity.md"]):
            values = classify(paths)
            self.assertEqual(values["full"], "false")
            self.assertEqual(values["core"], "true")
            self.assertEqual(values["docs"], "true")
            self.assertEqual(json.loads(values["languages"]), [])

    def test_package_readme_template_does_not_launch_runtime_matrix(self):
        from scripts.ci.test_ci_changes import classify

        values = classify(["scripts/languages/julia/README.md"])
        self.assertEqual(values["full"], "false")
        self.assertEqual(values["docs"], "true")
        self.assertEqual(json.loads(values["languages"]), [])

    def test_rejects_stale_contract_reference_source_table(self):
        root = self.copied_root()
        active = self.active(root)
        reference = f"docs/{check_current_status.contract_reference(active)}"
        meta = json.loads((root / "language/registry-metadata.json").read_text(encoding="utf-8"))["R"]
        r_tag = next(e["tag"] for e in check_current_status.inventory(root)["entries"] if e["language"] == "R")
        self.mutate(root, reference,
                    f"| R | `{meta['source_version']}` | `{r_tag}`",
                    f"| R | `0.25.0` | `{r_tag}`")
        self.assertTrue(any("stale source binding row for R" in e for e in check_current_status.validate(root)))

    def test_rejects_stale_pushed_tag_prose_and_staged_phrases(self):
        root = self.copied_root()
        active_record = check_current_status.record_dir(self.active(root))
        runners = {(row["language"], row["releaseTag"]): row for row in json.loads(
            (root / active_record / "runners.json").read_text(encoding="utf-8"))["runners"]}
        go_tag = next(e["tag"] for e in check_current_status.inventory(root)["entries"]
                      if e["status"] == "released" and e["tier"].startswith("Core")
                      and runners.get((e["language"], e["tag"]), {}).get("sourceTagStatus") == "pushed-source-tag")
        self.append_text(root, "ROADMAP.md", f"Source tag `{go_tag}` has not been created.")
        self.assertTrue(any("ROADMAP.md: stale unpushed-tag statement" in e for e in check_current_status.validate(root)))

        readme_root = self.copied_root()
        runners_path = readme_root / check_current_status.record_dir(self.active(readme_root)) / "runners.json"
        runners_data = json.loads(runners_path.read_text(encoding="utf-8"))
        for row in runners_data["runners"]:
            if row.get("sourceTagStatus") == "planned-source-tag-not-created":
                row["sourceTagStatus"] = "pushed-source-tag"
        runners_path.write_text(json.dumps(runners_data), encoding="utf-8")
        self.append_text(readme_root, "README.md", "The current line is a staged source build.")
        self.assertTrue(any("stale staged-source phrase" in e for e in check_current_status.validate(readme_root)))

        cl_root = self.copied_root()
        path = cl_root / "CHANGELOG.md"
        text = path.read_text(encoding="utf-8")
        pos = text.index("## [")
        line_end = text.index("\n", pos)
        path.write_text(text[:line_end] + f"\n{go_tag} has not been created." + text[line_end:], encoding="utf-8")
        self.assertTrue(any("CHANGELOG.md: stale unpushed-tag statement" in e for e in check_current_status.validate(cl_root)))

    def test_rejects_baseline_pair_and_stab_contradictions(self):
        root = self.copied_root()
        self.append_text(root, "docs/project/evaluation/maintenance-baseline.md", "before the current 121-pair inventory")
        self.append_text(root, "docs/project/evaluation/maintenance-baseline.md", "the STAB-01..09 decisions remain `pending`")
        errors = check_current_status.validate(root)
        self.assertTrue(any("binding pair count differs" in e for e in errors))
        self.assertTrue(any("stale blanket pending STAB statement" in e for e in errors))

        zh_root = self.copied_root()
        self.append_text(zh_root, "docs/zh-CN/project/evaluation/maintenance-baseline.md", "早于上文当前 121 对清单")
        self.append_text(zh_root, "docs/zh-CN/project/evaluation/maintenance-baseline.md", "STAB-01 至 STAB-09 的判定仍为 `pending`")
        errors = check_current_status.validate(zh_root)
        self.assertTrue(any("binding pair count differs" in e for e in errors))
        self.assertTrue(any("stale blanket pending STAB statement" in e for e in errors))

    def test_rejects_stale_matrix_published_pins(self):
        for language in ("Go", "Haskell", "PowerShell"):
            root = self.copied_root()
            path = root / "spec/languages.md"
            text = path.read_text(encoding="utf-8")
            line = next(item for item in text.splitlines() if item.startswith(f"| {language} |"))
            match = re.search(check_current_status.PUBLISHED_PIN_PATTERNS[language], line)
            self.assertIsNotNone(match)
            old_full = match.group(0)
            replacement = "v9.9.9" if match.group(1).startswith("v") else "9.9.9"
            new_full = old_full.replace(match.group(1), replacement)
            self.assertNotEqual(old_full, new_full)
            self.mutate(root, "spec/languages.md", line, line.replace(old_full, new_full, 1))
            self.assertTrue(any(f"{language} Notes published version" in e for e in check_current_status.validate(root)))

    def test_rejects_ambiguous_version_stream_labels(self):
        root = self.copied_root()
        self.mutate(root, "docs/project/status/contract-status.md",
                    "Root common part release:", "Current core release:")
        self.assertTrue(any("ambiguous or stale version stream header" in e for e in check_current_status.validate(root)))

    def test_status_cli_reports_inventory_and_fails_on_drift(self):
        output = io.StringIO()
        with redirect_stdout(output):
            self.assertEqual(check_current_status.main(["--json"]), 0)
        self.assertEqual(len(json.loads(output.getvalue())["entries"]), 49)
        with patch.object(check_current_status, "validate", return_value=["fixture drift"]):
            with redirect_stdout(io.StringIO()):
                self.assertEqual(check_current_status.main([]), 1)


if __name__ == "__main__":
    unittest.main()
