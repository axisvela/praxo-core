import json
import re
import unittest
from pathlib import Path

import yaml


ROOT = Path(__file__).resolve().parents[2]


class MaintenanceDocumentationTests(unittest.TestCase):
    def test_primary_starters_do_not_claim_legacy_governance_defaults(self):
        integration = json.loads(
            (ROOT / "docs/getting-started/agent-integration.json").read_text(encoding="utf-8")
        )
        self.assertIn("explicit None scope permits zero tools", integration["integrationContract"][2])
        for prefix in ("", "zh-CN/"):
            for language in ("go", "python", "typescript", "java"):
                path = ROOT / "docs" / prefix / f"getting-started/consumer-{language}.md"
                text = path.read_text(encoding="utf-8")
                with self.subTest(page=path):
                    self.assertNotIn("Core keeps its ordinary nil-policy", text)
                    self.assertNotIn("Core 保留普通 nil-policy", text)
                    self.assertNotIn("empty tool scope is unrestricted", text)
                    self.assertIn("None", text)

    def test_configured_service_design_is_bilingual_and_discoverable(self):
        config = yaml.safe_load((ROOT / "mkdocs.yml").read_text(encoding="utf-8"))
        reference = next(group["Reference"] for group in config["nav"] if "Reference" in group)
        paths = [path for item in reference for path in item.values()]
        self.assertIn("reference/configured-service.md", paths)
        self.assertIn("reference/portable-configuration.md", paths)
        for prefix in ("", "zh-CN/"):
            base = ROOT / "docs" / prefix
            design = (base / "reference/configured-service.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertEqual(re.findall(r"^\| (CS-\d+) \|", design, re.MULTILINE),
                                 [f"CS-{number:02}" for number in range(1, 11)])
                for endpoint in ("GET /api/v1/capabilities", "GET /api/v1/services",
                                 "POST /api/v1/config/validate", "POST /api/v1/runs",
                                 "GET /api/v1/runs/{runId}/events",
                                 "POST /api/v1/runs/{runId}/cancel"):
                    self.assertIn(endpoint, design)
                for page in ("reference/architecture.md", "reference/portable-configuration.md",
                             "getting-started/overview.md", "integrations/ecosystem.md",
                             "guides/embedded-service-tutorial.md", "contributing/core-design.md",
                             "project/planning/roadmap.md"):
                    self.assertIn("configured-service.md",
                                  (base / page).read_text(encoding="utf-8"), page)

    def test_configured_service_keeps_proposal_and_ui_boundaries(self):
        markers = {
            "": ("not an active service contract", "independent UI project",
                 "single `agent`", "not active conformance symbols", "not shipped"),
            "zh-CN/": ("非活动服务契约", "独立 UI 项目", "单个 `agent`",
                       "不是活动 conformance 符号", "不是已交付"),
        }
        for prefix, expected in markers.items():
            base = ROOT / "docs" / prefix
            design = (base / "reference/configured-service.md").read_text(encoding="utf-8")
            architecture = (base / "reference/architecture.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                for marker in expected[:-1]:
                    self.assertIn(marker, design)
                self.assertIn(expected[-1], architecture)
                for page in ("reference/configured-service.md", "reference/architecture.md",
                             "getting-started/overview.md"):
                    text = (base / page).read_text(encoding="utf-8")
                    self.assertIn("1.0", text, page)
                    self.assertIn("embeddable", text, page)
                self.assertIn("post-1.0" if not prefix else "1.0 之后", design)

    def test_framework_selection_is_multilingual_and_balanced(self):
        sections = ("compare-within-your-language", "go", "python", "typescript",
                    "java", "dotnet", "native-hosts", "existing-hosts", "scientific-and-batch")
        for prefix in ("", "zh-CN/"):
            base = ROOT / "docs" / prefix
            comparison = (base / "project/evaluation/comparison.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                for section in sections:
                    self.assertIn("{#" + section + "}", comparison)
                for name in ("LangChain4j", "Spring AI", "LangGraph", "Microsoft Agent Framework"):
                    self.assertIn(name, comparison)
                self.assertIn("adapters/mcp", comparison)
                for page in ("when-to-use", "when-not-to-use"):
                    text = (base / f"getting-started/{page}.md").read_text(encoding="utf-8")
                    self.assertIn("Framework Implementation", text)
                    self.assertIn("reference-applications.md", text)
                    self.assertNotRegex(text, r"(?i)language\s+sdk")
                positive = (base / "getting-started/when-to-use.md").read_text(encoding="utf-8")
                negative = (base / "getting-started/when-not-to-use.md").read_text(encoding="utf-8")
                self.assertIn("when-not-to-use.md", positive)
                self.assertIn("when-to-use.md", negative)

    def test_root_language_table_records_published_versions(self):
        import json

        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        jar_ver = metadata["Java"].get("release_jar_version") or metadata["Java"]["source_version"]
        order = ["Go", "Python", "TypeScript", "Java", "Rust", "C#", "R", "Ruby", "PHP", "Elixir", "Lua"]
        for rel, heading, header in (
            ("README.md", "## Choose Your Language", "| Language | Package | Recorded registry version | Start |"),
            ("README.zh-CN.md", "## 选择语言", "| 语言 | 包 | 已记录注册表版本 | 开始 |"),
        ):
            with self.subTest(readme=rel):
                text = (ROOT / rel).read_text(encoding="utf-8")
                section = text.split(heading + "\n", 1)[1].split("\n## ", 1)[0]
                self.assertIn(header, section)
                rows = [line for line in section.splitlines() if line.startswith("| ")][2:]
                self.assertEqual(len(rows), len(order))
                for line, name in zip(rows, order):
                    cells = [cell.strip() for cell in line.strip("|").split("|")]
                    self.assertEqual(cells[1], f"`{metadata[name]['package']}`")
                    self.assertEqual(cells[2], f"`{metadata[name]['published_version']}`")
                self.assertIn(f"java/v{jar_ver}", section)
                self.assertIn("PowerShell", section)
                self.assertIn("C#", section)

    def test_application_catalog_covers_readme_and_source_hosts(self):
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        source_paths = set(re.findall(r"\]\((language/[^)\s]+/application(?:/[^)\s]*)?)\)", readme))
        catalogs = []
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "getting-started/reference-applications.md").read_text(encoding="utf-8")
            targets = set(re.findall(r"https://github.com/axisvela/praxo-core/tree/main/(language/[^)\s]+)", text))
            catalogs.append(targets)
            with self.subTest(language=prefix):
                self.assertTrue(source_paths <= targets, source_paths - targets)
                for target in targets:
                    self.assertTrue((ROOT / target / "README.md").is_file(), target)
                hosts = {path.parent.parent.name for path in (ROOT / "language").glob("*/application/README.md")}
                covered = {target.split("/")[1] for target in targets}
                self.assertTrue(hosts <= covered, hosts - covered)
                for anchor in ("web-and-business-applications", "operations-and-edge-applications",
                               "native-scientific-and-existing-hosts"):
                    self.assertIn("{#" + anchor + "}", text)
        self.assertEqual(catalogs[0], catalogs[1])

    def test_selection_and_application_entries_are_discoverable(self):
        config = yaml.safe_load((ROOT / "mkdocs.yml").read_text(encoding="utf-8"))
        started = next(group["Getting Started"] for group in config["nav"] if "Getting Started" in group)
        paths = [path for item in started for path in item.values()]
        for page in ("when-to-use", "reference-applications"):
            self.assertIn(f"getting-started/{page}.md", paths)
        for prefix in ("", "zh-CN/"):
            base = ROOT / "docs" / prefix
            for page in ("getting-started/index.md", "index.md"):
                text = (base / page).read_text(encoding="utf-8")
                self.assertIn("when-to-use.md", text)
                self.assertIn("reference-applications.md", text)
            directory = (base / "languages/index.md").read_text(encoding="utf-8")
            self.assertIn("Framework Implementation", directory)
            self.assertIn("comparison.md#compare-within-your-language", directory)
            self.assertIn("reference-applications.md", directory)

    def test_framework_implementation_titles_keep_sample_and_bridge_forms(self):
        for page in (ROOT / "docs/languages").glob("*/index.md"):
            text = page.read_text(encoding="utf-8")
            if not text.startswith("---\n"):
                continue
            title = yaml.safe_load(text.split("---", 2)[1])["title"]
            translated = ROOT / "docs/zh-CN/languages" / page.parent.name / "index.md"
            translation = translated.read_text(encoding="utf-8")
            with self.subTest(language=page.parent.name):
                if "Sample" in title or "Bridge" in title:
                    self.assertIn(title, translation)
                else:
                    self.assertIn("Framework Implementation", title)
                    self.assertIn("框架实现", translation)

    def test_per_sdk_readiness_uses_existing_stability_gates(self):
        for prefix in ("", "zh-CN/"):
            with self.subTest(language=prefix):
                base = ROOT / "docs" / prefix
                policy = (base / "project/status/compatibility-policy.md").read_text(encoding="utf-8")
                stability = (base / "contributing/sdk-stability.md").read_text(encoding="utf-8")
                self.assertIn("{#sdk-1-0-readiness}", policy)
                self.assertIn("../../contributing/sdk-stability.md", policy)
                self.assertEqual(re.findall(r"^\| (STAB-\d+) \|", stability, re.MULTILINE),
                                 [f"STAB-{number:02}" for number in range(1, 10)])
                for marker in ("0.x", "1.0", "v2"):
                    self.assertIn(marker, policy)
                self.assertIn("SLA", stability)
                for page in ("project/planning/roadmap.md", "languages/support.md"):
                    text = (base / page).read_text(encoding="utf-8")
                    self.assertIn("compatibility-policy.md#sdk-1-0-readiness", text)
                    self.assertIn("2026-12-08" if "roadmap" in page else "v2", text)

    def test_candidate_and_published_acceptance_remain_separate(self):
        for prefix, terms in (
            ("", ("Before publication", "After publication", "previous published version",
                  "zero effects", "source path dependencies", "packaging negative controls",
                  "separate milestones", "does not promote any Framework Implementation automatically")),
            ("zh-CN/", ("发布前", "发布后", "上一已发布版本", "拒绝零效果", "源码路径依赖",
                        "打包负例", "独立里程碑", "不自动晋级任何 SDK")),
        ):
            with self.subTest(language=prefix):
                text = (ROOT / "docs" / prefix / "contributing/sdk-stability.md").read_text(encoding="utf-8")
                for term in terms:
                    self.assertIn(term, text)
                self.assertLess(text.index(terms[0]), text.index(terms[1]))

    def test_navigation_prioritizes_first_run_over_catalogs(self):
        config = yaml.safe_load((ROOT / "mkdocs.yml").read_text(encoding="utf-8"))
        started = next(group["Getting Started"] for group in config["nav"] if "Getting Started" in group)
        paths = [path for item in started for path in item.values()]
        self.assertLess(paths.index("getting-started/when-not-to-use.md"),
                        paths.index("getting-started/quickstart.md"))
        self.assertLess(paths.index("getting-started/consumer-go.md"),
                        paths.index("getting-started/live-model-golden-path.md"))
        self.assertLess(paths.index("getting-started/consumer-lua.md"),
                        paths.index("getting-started/tutorial-catalog.md"))

    def test_product_recipe_anchors_match_subjects(self):
        subjects = {
            "noetivela": "NOETIVELA", "mnemovela": "Mnemovela", "gnosivela": "GNOSIVELA",
            "aegivela-policy": "AEGIVELA", "limenora-gateway": "LIMENORA",
            "harmovela-events": "Harmovela", "a2a-server": "A2A", "rheovela-workflow": "RHEOVELA",
        }
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "guides/recipes/product-integrations.md").read_text(encoding="utf-8")
            headings = re.findall(r"^## (.+?) \{#([^}]+)\}$", text, re.MULTILINE)
            by_id = {anchor: heading for heading, anchor in headings}
            for anchor, subject in subjects.items():
                with self.subTest(language=prefix, anchor=anchor):
                    self.assertIn(subject, by_id[anchor])

    def test_go_recipe_assemblies_declare_governance(self):
        for prefix in ("", "zh-CN/"):
            for name in ("models-and-adapters", "runs-and-state", "product-integrations"):
                path = ROOT / "docs" / prefix / "guides/recipes" / f"{name}.md"
                blocks = re.findall(r"```go\n(.*?)\n```", path.read_text(encoding="utf-8"), re.DOTALL)
                assemblies = [block.split("agent.New(agent.Options{", 1)[1]
                              for block in blocks if "agent.New(agent.Options{" in block]
                self.assertTrue(assemblies, path)
                for assembly in assemblies:
                    with self.subTest(language=prefix, page=name):
                        self.assertRegex(assembly, r"Policy:\s+applicationPolicy")
                        self.assertRegex(assembly, r"Scope:\s+&agent.ToolScope\{Mode: agent.ToolScopeNone\}")
            adoption = (ROOT / "docs" / prefix / "getting-started/adoption.md").read_text(encoding="utf-8")
            self.assertIn("AllowedTools:", adoption)
            self.assertIn("@v2.23.0", adoption)

    def test_published_chinese_fragments_keep_their_subjects(self):
        expected = {
            "languages/support": {"_3": "行为证据", "_4": "支持模式", "_5": "版本与分发",
                                  "_6": "注册表相对代码的新旧状态", "_7": "功能边界", "_8": "贡献门槛"},
            "guides/embedded-service-tutorial": {"_1": "运行", "_2": "已验证身份变体",
                                                "_5": "请求流程", "_6": "服务边界"},
            "project/status/compatibility-policy": {"_14": "如何审查变更", "_15": "相关文档"},
            "project/evaluation/verification-evidence": {"_6": "未声明", "_7": "报告缺口"},
        }
        for page, headings in expected.items():
            html = (ROOT / "site/zh-CN" / page / "index.html").read_text(encoding="utf-8")
            for anchor, subject in headings.items():
                with self.subTest(page=page, anchor=anchor):
                    match = re.search(rf'<h[1-6] id="{anchor}">(.*?)</h[1-6]>', html, re.DOTALL)
                    self.assertIsNotNone(match)
                    self.assertIn(subject, re.sub(r"<[^>]+>", "", match[1]))

    def test_maintenance_tests_run_in_documentation_ci(self):
        config = yaml.safe_load((ROOT / ".github/workflows/docs.yml").read_text(encoding="utf-8"))
        commands = "\n".join(step.get("run", "") for step in config["jobs"]["build"]["steps"])
        self.assertIn("scripts.validation.test_docs_maintenance", commands)

    def test_java_candidate_evidence_is_scoped_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#java-candidate-review-2026-12-08}", text)
                for marker in ("0.15.2", "0.3.0", "0.14.0", "25.0.5", "Java 21", "STAB-01", "STAB-09"):
                    self.assertIn(marker, text)
                self.assertIn("a5c5f29e5e3e58b5917b968238e37cb076e7a5b2a2897767c86f89d9572a950b", text)

    def test_python_candidate_evidence_keeps_publication_and_runtime_limits(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#python-candidate-review-2026-12-08}", text)
                for marker in ("0.15.0", "0.14.0", "3.12.8", "Python 3.11", "154", "PyPI"):
                    self.assertIn(marker, text)
                self.assertIn("6eb53054b16de3060162ec06060d4f18fa3cfa8ab238810db26f05b7eaf89c57", text)

    def test_csharp_candidate_evidence_is_scoped_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#csharp-candidate-review-2026-12-08}", text)
                for marker in ("0.15.1", "0.14.0", "0.3.0", "172", "8.0.428", "AllowedTools"):
                    self.assertIn(marker, text)
                self.assertIn("98d90d6c455561b69e0902834cc7c5b9d9523a64a58f217fbbf13a818f20dd39", text)

    def test_typescript_candidate_evidence_is_scoped_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#typescript-candidate-review-2026-12-08}", text)
                for marker in ("0.15.1", "0.15.0", "0.13.2", "0.3.0", "Node 24", "140", "npm",
                               "48046625414"):
                    self.assertIn(marker, text)
                self.assertIn("a119ac06b95c9c65e6c15e98944c2f26702140f0a458d48304f8fee1b9a7a904", text)
                self.assertIn("4df3f16f35a8ee1200827797596f487460f848855f232d4e20dc87dbbac30d89", text)

    def test_r_candidate_evidence_is_scoped_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#r-candidate-review-2026-12-08}", text)
                for marker in ("0.16.0", "0.14.0", "0.3.0", "R 4.6.1", "R CMD check"):
                    self.assertIn(marker, text)
                self.assertIn("7d34fdedea019d6b55d0520be0b0242d2450e54220ea8167ab6076f1a0c21c61", text)

    def test_go_readme_tracks_source_published_and_contract_versions(self):
        version = (ROOT / "language/go/VERSION").read_text(encoding="utf-8").strip()
        spec_version = (ROOT / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip()
        registry = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        published = registry["Go"]["published_version"].lstrip("v")
        readme = (ROOT / "language/go/README.md").read_text(encoding="utf-8")
        self.assertIn(f"`SPEC_VERSION`: `{spec_version}`", readme)
        self.assertIn(
            f"Source module: `github.com/axisvela/praxo-core-go/v2@v{version}`", readme
        )
        self.assertIn(
            "Registry module: `github.com/axisvela/praxo-core-go/v2`", readme
        )
        self.assertNotIn(
            f"Published module: `github.com/axisvela/praxo-core-go/v2@v{published}`", readme
        )
        self.assertIn("go get github.com/axisvela/praxo-core-go/v2", readme)
        self.assertNotIn(
            f"go get github.com/axisvela/praxo-core-go/v2@v{published}", readme
        )
        starter = (ROOT / "language/go/examples/consumer-go/README.md").read_text(
            encoding="utf-8"
        )
        self.assertIn(f"published Core `{published}`", starter)
        historical = (ROOT / "language/go/tests/consumer/README.md").read_text(encoding="utf-8")
        self.assertIn(f"pins Core `{published}`", historical)

    def test_go_v2_candidate_evidence_is_scoped_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#go-v2-candidate-review-2026-12-08}", text)
                for marker in ("2.15.0", "2.14.0", "0.3.0", "Go 1.25.0", "v2.15.0", "sandbox", "go vet"):
                    self.assertIn(marker, text)

    def test_rust_candidate_evidence_is_scoped_and_bilingual(self):
        for prefix in ("", "zh-CN/"):
            text = (ROOT / "docs" / prefix / "project/evaluation/sdk-stability-evidence.md").read_text(encoding="utf-8")
            with self.subTest(language=prefix):
                self.assertIn("{#rust-candidate-review-2026-12-08}", text)
                for marker in ("0.15.0", "0.14.1", "0.3.0", "1.96.0", "Rust 1.80", "cargo test --locked", "crates.io"):
                    self.assertIn(marker, text)
                self.assertIn("0562f5d1509308a16e1bfe9a42e2cfc0414c31a370c617d72439032a5c6237da", text)
                self.assertIn("521b2663cb77a1dbca3ef6e52633fc588422a4d3814ee5fcd8c2242e7d721788", text)


if __name__ == "__main__":
    unittest.main()
