import posixpath

from .docs_test_support import *


class BuiltDocumentationTests(unittest.TestCase):
    def test_sdk_readme_links(self):
        text = "[API](API.md) [spec](../../spec/README.md#wire) [anchor](#usage) [web](https://example.com/)"
        result = docs_hooks.sdk_readme(text, "language/python/README.md")
        self.assertIn(docs_hooks.REPOSITORY + "language/python/API.md", result)
        self.assertIn(docs_hooks.REPOSITORY + "spec/README.md#wire", result)
        self.assertIn("[anchor](#usage)", result)
        self.assertIn("[web](https://example.com/)", result)

    def test_sdk_sources_exist(self):
        pages = list((ROOT / "docs/languages").glob("*/index.md"))
        for page in pages:
            text = page.read_text(encoding="utf-8")
            if not text.startswith("---\n"):
                continue
            meta = yaml.safe_load(text.split("---", 2)[1])
            source = meta.get("sdk_readme")
            if source:
                self.assertTrue((ROOT / source).is_file(), source)
        self.assertGreaterEqual(len(pages), 28)

    def test_redirect_targets_exist(self):
        for old, new in docs_hooks.LEGACY_PATHS.items():
            self.assertFalse((ROOT / "docs" / old).exists(), old)
            self.assertTrue((ROOT / "docs" / new).exists(), new)

    def test_moved_language_redirects_cover_all_pages(self):
        for page in docs_hooks.MOVED_LANGUAGE_PAGES:
            if page in ("index", "support"):
                self.assertTrue((ROOT / "docs/languages" / (page + ".md")).is_file())
            else:
                self.assertTrue((ROOT / "docs/languages" / page / "index.md").is_file())
        for prefix in ("", "zh-CN/"):
            self.assertFalse((ROOT / "docs" / prefix / "sdks").exists())

    def test_repository_document_links(self):
        sources = list((ROOT / "docs").rglob("*.md"))
        sources += list((ROOT / "spec").rglob("*.md"))
        sources += [ROOT / name / "README.md" for name in ("language", "bindings")]
        sources += list((ROOT / "language").glob("*/README.md"))
        sources += list((ROOT / "bindings").glob("*/README.md"))
        sources += [ROOT / "language" / name / "examples" / "README.md" for name in ("javascript", "kotlin", "scala")]
        sources += [ROOT / name for name in ("README.md", "README.zh-CN.md", "CONTRIBUTING.md", "SECURITY.md", "ROADMAP.md")]
        for source in sources:
            for target in re.findall(r"!?\[[^\]\n]*\]\(([^\s)]+)", source.read_text(encoding="utf-8")):
                parts = urlsplit(target)
                if parts.scheme or parts.netloc or not parts.path.endswith(".md"):
                    continue
                path = source.parent / unquote(parts.path)
                if not path.is_file() and path.resolve().is_relative_to(ROOT / "docs/zh-CN"):
                    path = ROOT / "docs" / path.resolve().relative_to(ROOT / "docs/zh-CN")
                self.assertTrue(path.is_file(), f"{source.relative_to(ROOT)} -> {target}")

    def test_navigation_is_two_levels(self):
        config = yaml.safe_load((ROOT / "mkdocs.yml").read_text(encoding="utf-8"))
        self.assertNotIn("navigation.sections", config["theme"]["features"])
        self.assertNotIn("navigation.expand", config["theme"]["features"])
        for item in config["nav"]:
            for target in item.values():
                if isinstance(target, list):
                    for child in target:
                        self.assertTrue(all(isinstance(value, str) for value in child.values()))
        releases = next(item["Releases"] for item in config["nav"] if "Releases" in item)
        self.assertEqual(len(releases), 3)
        languages = next(item["Language Implementations"] for item in config["nav"] if "Language Implementations" in item)
        self.assertEqual(languages[0], {"Implementation Directory": "languages/index.md"})
        locales = config["plugins"][1]["i18n"]["languages"]
        chinese = next(locale for locale in locales if locale["locale"] == "zh-CN")
        self.assertEqual(chinese["nav_translations"]["Language Implementations"], "语言实现")

    def test_language_matrix_is_derived_from_canonical_source(self):
        source = (ROOT / "spec/languages.md").read_text(encoding="utf-8")
        english = docs_hooks.language_matrix(source)
        chinese = docs_hooks.language_matrix(source, chinese=True)
        matrix_section = source.split("## Matrix\n", 1)[1].split("\n## ", 1)[0]
        source_rows = [line for line in matrix_section.splitlines() if line.startswith("| ")][2:]
        self.assertEqual(english.count("\n| ") - 1, len(source_rows))
        self.assertIn("| Maturity |", english)
        for row in source_rows:
            name, _, _, tag, _, notes = [cell.strip() for cell in row.strip("| ").split("|")]
            self.assertIn(name, english)
            self.assertIn(name, chinese)
            if tag != "none":
                self.assertIn(tag, english)
                self.assertIn(tag, chinese)
            self.assertIn(notes, english)

    def test_language_matrix_fixture(self):
        source = """## Matrix
| Language | Tier | Status | Tag | Maturity | Notes |
| --- | --- | --- | --- | --- | --- |
| Python | Core | released | `python/v9.8.7` | complete | fixture scope |
| MATLAB | Core | released | `matlab/v9.8.7` | partial | runtime unverified |
| Future | Bridge | planned | none | planned | consumer required |
"""
        self.assertIn("[Python](python/index.md) | Framework (Core) | released | `python/v9.8.7` | complete | fixture scope", docs_hooks.language_matrix(source))
        chinese = docs_hooks.language_matrix(source, chinese=True)
        self.assertIn("[MATLAB](matlab/index.md) | Framework (Core) | 源码已发布 | `matlab/v9.8.7` | 部分完成", chinese)
        self.assertIn("Future | Bridge | 计划中 | — | 计划中 | consumer required", chinese)
        for invalid in (source.replace("| planned | none", "| unknown | none"),
                        source + source.splitlines()[3] + "\n",
                        source.replace("| Core |", "| Unknown |"),
                        source.replace("| partial |", "| unknown |"),
                        source.replace("| fixture scope", "| extra | fixture scope"),
                        "## Matrix\n"):
            with self.subTest(source=invalid), self.assertRaises(ValueError):
                docs_hooks.language_matrix(invalid)

    def test_built_language_matrix(self):
        source = (ROOT / "spec/languages.md").read_text(encoding="utf-8")
        section = source.split("## Matrix\n", 1)[1].split("\n## ", 1)[0]
        rows = [line for line in section.splitlines() if line.startswith("| ")][2:]
        for prefix in ("", "zh-CN/"):
            html = (ROOT / "site" / prefix / "languages/matrix/index.html").read_text(encoding="utf-8")
            parser = Links()
            parser.feed(html)
            text = "".join(parser.text)
            for row in rows:
                name, _, _, tag, _, _ = [cell.strip() for cell in row.strip("| ").split("|")]
                self.assertIn(name, text)
                if tag != "none":
                    self.assertIn(tag.strip("`"), text)
            self.assertNotIn("&lt;!-- language-support-matrix --&gt;", html)

    def test_built_legacy_redirects(self):
        for prefix in ("", "zh-CN/"):
            for old, new in docs_hooks.LEGACY_PATHS.items():
                if prefix and not old.startswith("sdks/") and not (ROOT / "docs" / prefix / new).exists():
                    continue
                redirect = ROOT / "site" / prefix / old.removesuffix(".md")
                redirect = redirect.with_suffix(".html") if old.endswith("/index.md") else redirect / "index.html"
                self.assertTrue(redirect.is_file(), str(redirect))
                html = redirect.read_text(encoding="utf-8")
                self.assertIn('http-equiv="refresh"', html)
                if old.startswith("sdks/"):
                    target = re.search(r'url=([^"\s]+)', html, re.IGNORECASE)
                    self.assertIsNotNone(target, str(redirect))
                    resolved = urljoin(redirect.relative_to(ROOT / "site").as_posix(), target.group(1))
                    if urlsplit(resolved).netloc:
                        resolved = urlsplit(resolved).path.removeprefix("/praxo-core/")
                    expected = prefix + new.removesuffix(".md")
                    expected = expected.removesuffix("/index") + "/" if new.endswith("/index.md") else expected + "/"
                    self.assertEqual(resolved, expected)
                    self.assertTrue((ROOT / "site" / resolved / "index.html").is_file(), resolved)

    def test_built_local_links(self):
        site = ROOT / "site"
        self.assertTrue((site / "index.html").is_file(), "Run mkdocs build --strict first")
        site = site.resolve()
        files = {path.relative_to(site).as_posix() for path in site.rglob("*") if path.is_file()}
        pages = {}
        for relative in sorted(name for name in files if name.endswith(".html")):
            parser = Links()
            parser.feed((site / relative).read_text(encoding="utf-8"))
            pages[relative] = parser
        targets = {}
        failures = []
        for path, parser in pages.items():
            for link in parser.targets:
                parts = urlsplit(link)
                if parts.scheme or parts.netloc:
                    continue
                if not parts.path:
                    target = path
                else:
                    key = (posixpath.dirname(path), parts.path)
                    if key not in targets:
                        local = unquote(parts.path)
                        if local.startswith("/"):
                            local = local.removeprefix("/praxo-core/").lstrip("/")
                        else:
                            local = posixpath.join(key[0], local)
                        local = posixpath.normpath(local)
                        if local not in files:
                            local = posixpath.normpath(posixpath.join(local, "index.html"))
                        targets[key] = local
                    target = targets[key]
                if target not in files:
                    failures.append(f"{path} -> {link}: missing path")
                    continue
                if parts.fragment and target in pages and unquote(parts.fragment) not in pages[target].ids:
                    failures.append(f"{path} -> {link}: missing fragment")
        self.assertEqual(failures, [], "\n".join(failures))

    def test_link_parser_tracks_fragments_and_headings(self):
        parser = Links()
        parser.feed('<h1 id="title">Title</h1><h2 id="section">Section</h2>'
                    '<a name="legacy"></a><a href="#missing">Broken</a>')
        self.assertEqual(parser.headings, [(1, "title"), (2, "section")])
        self.assertEqual(parser.ids, {"title", "section", "legacy"})
        self.assertNotIn(urlsplit(parser.targets[0]).fragment, parser.ids)

    def test_bilingual_articles_and_built_heading_order(self):
        docs = ROOT / "docs"
        english = {path.relative_to(docs) for path in docs.rglob("*.md")
                   if not path.is_relative_to(docs / "zh-CN")}
        chinese = {path.relative_to(docs / "zh-CN") for path in (docs / "zh-CN").rglob("*.md")}
        self.assertEqual(english, chinese)
        for relative in sorted(english):
            for prefix in ("", "zh-CN/"):
                target = ROOT / "site" / prefix / relative.with_suffix("")
                if relative.name == "index.md":
                    target = target.parent
                target /= "index.html"
                with self.subTest(page=prefix + relative.as_posix()):
                    parser = Links()
                    parser.feed(target.read_text(encoding="utf-8"))
                    levels = [level for level, _ in parser.headings]
                    self.assertEqual(levels.count(1), 1)
                    self.assertEqual(levels[0], 1)
                    for previous, current in zip(levels, levels[1:]):
                        self.assertLessEqual(current, previous + 1)
                    ids = [anchor for _, anchor in parser.headings if anchor]
                    self.assertEqual(len(ids), len(set(ids)))

    def test_bilingual_home_and_sdk_content(self):
        for prefix in ("", "zh-CN/"):
            home = (ROOT / "site" / prefix / "index.html").read_text(encoding="utf-8")
            parser = Links()
            parser.feed(home)
            self.assertTrue(any(item.get("hreflang") == "en" for item in parser.alternates))
            self.assertTrue(any(item.get("hreflang") == "zh-CN" for item in parser.alternates))
            self.assertIn('name="viewport"', home)
            sdk = (ROOT / "site" / prefix / "languages/python/index.html").read_text(encoding="utf-8")
            content = Links()
            content.feed(sdk)
            self.assertIn("pip install", "".join(content.text))
            self.assertIn("Contract Surface", sdk)
            self.assertIn(docs_hooks.REPOSITORY + "language/python/API.md", sdk)


if __name__ == "__main__":
    unittest.main()
