import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


def page(path, prefix=""):
    return (ROOT / "docs" / prefix / path).read_text(encoding="utf-8")


class IntegrationStatusTests(unittest.TestCase):
    def test_adapter_categories_are_present_in_both_languages(self):
        headings = (
            ("OpenTelemetry", "OpenTelemetry"),
            ("Delegation", "委派"),
            ("Retriever", "检索"),
            ("Sandbox (KELIVELA)", "Sandbox (KELIVELA)"),
        )
        for english, chinese in headings:
            for prefix, heading in (("", english), ("zh-CN/", chinese)):
                with self.subTest(prefix=prefix, heading=heading):
                    text = page("languages/adapter-status.md", prefix)
                    self.assertIn("## " + heading + "\n", text)
                    self.assertIn("OTLP", text)
                    self.assertIn("lifecycle-v1", text)
                    self.assertIn("0.4.0", text)
                    self.assertIn("0.5.0", text)

    def test_chinese_c_rows_use_the_correct_adapter(self):
        text = page("languages/adapter-status.md", "zh-CN/")
        for heading, symbol in (
            ("模型（OpenAI 兼容）", "PxOpenAICompatible"),
            ("模型（Anthropic 原生）", "PxAnthropic"),
            ("模型（Gemini 原生）", "PxGemini"),
            ("Harmovela", "praxo_harmovela"),
        ):
            with self.subTest(heading=heading):
                section = text.split("## " + heading + "\n", 1)[1].split("\n## ", 1)[0]
                row = next(line for line in section.splitlines() if line.startswith("| C |"))
                self.assertIn(symbol, row)
                if symbol != "PxOpenAICompatible":
                    self.assertNotIn("px_openai", row)

    def test_adapter_indexes_share_tags_and_cover_optional_modules(self):
        paths = ("integrations/index.md", "zh-CN/integrations/index.md")
        texts = [page(path) for path in paths]
        tags = [set(re.findall(r"adapters/[a-z]+/v\d+\.\d+\.\d+", text)) for text in texts]
        self.assertEqual(tags[0], tags[1])
        for tag in (
            "adapters/mcp/v0.4.0",
            "adapters/gemini/v0.1.1",
            "adapters/kelivela/v0.1.0",
            "adapters/workspace/v0.1.0",
        ):
            self.assertIn(tag, tags[0])
        for text in texts:
            self.assertIn("OTLP", text)
            self.assertIn("1.2.25", text)
            self.assertIn("checkpointer", text)

    def test_registry_guidance_does_not_duplicate_a_stale_version_table(self):
        for prefix in ("", "zh-CN/"):
            text = page("languages/registry-pages.md", prefix)
            self.assertIn("registry-status.md", text)
            self.assertIn("language/registry-metadata.json", text)
            self.assertNotIn("v2.11.3", text)
            self.assertNotIn("v2.9.0", text)
            self.assertNotIn("praxo-core-0.9.0", text)

    def test_source_and_historical_evidence_boundaries(self):
        for prefix in ("", "zh-CN/"):
            for path in (
                "reference/execution-profiles.md",
                "reference/governed-execution.md",
                "reference/delegation-and-retrieval.md",
                "reference/embodied-integration.md",
                "security/index.md",
            ):
                with self.subTest(prefix=prefix, path=path):
                    text = page(path, prefix)
                    self.assertIn("2027-01-01", text)
                    self.assertIn("0.5.0", text)
            interop = page("integrations/langchain-interop.md", prefix)
            self.assertIn("praxo-core==0.14.0", interop)
            self.assertIn("PYTHONPATH=language/python", interop)
            self.assertIn("0.29.0", interop)


    def test_coding_agent_table_and_java_prose_match_registry_metadata(self):
        import json

        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        for prefix in ("", "zh-CN/"):
            text = page("getting-started/coding-agents.md", prefix)
            rows = {}
            for line in text.split("\n## ", 2)[1].splitlines():
                if line.startswith("| ") and line.split("|")[1].strip() in metadata:
                    cells = [cell.strip() for cell in line.strip("|").split("|")]
                    if len(cells) == 5:
                        rows[cells[0]] = cells
            for language, row in rows.items():
                expected = metadata[language]["published_version"]
                expected = expected.removeprefix("v")
                self.assertEqual(row[2], f"`{expected}`", (prefix, language))
                self.assertEqual(
                    row[3], f"`{metadata[language]['source_version'].removeprefix('v')}`",
                    (prefix, language),
                )
            self.assertNotIn("0.20.0", text)
            self.assertNotIn("java/v0.27.0", text)
            self.assertNotIn("0.27.0 source-release", text)
            self.assertIn("0.29.0", text)
            java_guide = page("getting-started/consumer-java.md", prefix)
            self.assertIn("excludeGroup", java_guide)
            self.assertNotIn("is not on Maven Central", java_guide)

    def test_php_published_metadata_and_starter_match_packagist_release(self):
        import json

        metadata = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        php = metadata["PHP"]
        self.assertEqual(php["published_version"], "0.28.0")
        self.assertEqual(php["source_version"], "0.28.0")
        composer = json.loads(
            (ROOT / "language/php/examples/consumer/composer.json").read_text(encoding="utf-8")
        )
        self.assertEqual(composer["require"]["axisvela/praxo-core"], "0.28.0")


if __name__ == "__main__":
    unittest.main()
