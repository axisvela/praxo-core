from .docs_test_support import *


class ConsumerDocumentationTests(unittest.TestCase):
    def test_ruby_elixir_lua_guides_use_published_pins(self):
        registry = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        for language, slug, pin in (
            ("Ruby", "ruby", "gem 'praxo-core', '{version}'"),
            ("Elixir", "elixir", '{{:praxo_core, \"~> {version}\"}}'),
            ("Lua", "lua", "luarocks install praxo-core {version}"),
        ):
            version = registry[language]["published_version"]
            for prefix in ("", "zh-CN/"):
                with self.subTest(language=language, prefix=prefix):
                    guide = (ROOT / "docs" / prefix / f"getting-started/consumer-{slug}.md").read_text(encoding="utf-8")
                    self.assertIn(pin.format(version=version), guide)
                    self.assertIn(version, guide.split("\n\n", 2)[1])
            if language == "Ruby":
                source = (ROOT / "language/ruby/examples/consumer/test_starter.rb").read_text(encoding="utf-8")
                self.assertIn(f"version.to_s == '{version}'", source)

    def test_java_consumer_version_and_sources(self):
        namespace = {"m": "http://maven.apache.org/POM/4.0.0"}
        source = ElementTree.parse(ROOT / "language/java/pom.xml").getroot()
        source_version = source.find("m:version", namespace).text
        registry = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(registry["Java"]["source_version"], source_version)
        version = registry["Java"]["published_version"]
        consumer = ElementTree.parse(ROOT / "language/java/examples/consumer/pom.xml").getroot()
        dependencies = [
            dependency for dependency in consumer.findall(".//m:dependency", namespace)
            if dependency.findtext("m:groupId", namespaces=namespace) == "com.axisvela"
            and dependency.findtext("m:artifactId", namespaces=namespace) == "praxo-core"
        ]
        self.assertEqual(len(dependencies), 1)
        self.assertEqual(dependencies[0].findtext("m:version", namespaces=namespace), version)
        page = SimpleNamespace(meta={})
        for filename in ("App.java", "AppTest.java"):
            marker = "<!-- java-consumer-source: " + filename + " -->"
            source_text = (ROOT / "language/java/examples/consumer/src" / ("main" if filename == "App.java" else "test")
                           / "java/starter" / filename).read_text(encoding="utf-8")
            self.assertEqual(docs_hooks.on_page_markdown(marker, page, None, None), "```java\n" + source_text.rstrip() + "\n```")
            for prefix in ("", "zh-CN/"):
                guide = (ROOT / "docs" / prefix / "getting-started/consumer-java.md").read_text(encoding="utf-8")
                self.assertIn(marker, guide)
                self.assertIn("<version>" + version + "</version>", guide)

    def test_java_gradle_and_release_jar_guides(self):
        java_meta = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))["Java"]
        published = java_meta["published_version"]
        jar_ver = java_meta.get("release_jar_version") or java_meta["source_version"]
        jar_name = f"praxo-core-{jar_ver}.jar"
        release_ref = f"java/v{jar_ver}"
        for prefix in ("", "zh-CN/"):
            guide = (ROOT / "docs" / prefix / "getting-started/consumer-java.md").read_text(encoding="utf-8")
            self.assertIn(f'implementation("com.axisvela:praxo-core:{published}")', guide)
            self.assertIn(f"implementation 'com.axisvela:praxo-core:{published}'", guide)
            self.assertIn(jar_name, guide)
            self.assertIn(f"https://github.com/axisvela/praxo-core/releases/tag/{release_ref}", guide)
            self.assertIn(f'implementation(files("libs/{jar_name}"))', guide)
            self.assertIn("SHA256.json", guide)
        for sample in ("kotlin", "scala", "groovy", "clojure"):
            with self.subTest(sample=sample):
                readme = (ROOT / "language" / sample / "README.md").read_text(encoding="utf-8")
                self.assertIn("## Gradle", readme)
                self.assertIn(f"com.axisvela:praxo-core:{published}", readme)
                self.assertIn(jar_name, readme)
                self.assertIn(f"releases/tag/{release_ref}", readme)
                self.assertIn("not a separate", readme.lower())
                examples = (ROOT / "language" / sample / "examples" / "README.md").read_text(encoding="utf-8")
                self.assertIn("## Gradle", examples)
                self.assertIn(jar_name, examples)

    def test_built_java_consumer_source(self):
        for prefix in ("", "zh-CN/"):
            html = (ROOT / "site" / prefix / "getting-started/consumer-java/index.html").read_text(encoding="utf-8")
            parser = Links()
            parser.feed(html)
            text = "".join(parser.text)
            self.assertIn("static Built buildAgent(", text)
            self.assertIn("void deniedToolHasNoEffect(", text)
            self.assertNotIn("java-consumer-source:", html)

    def test_typescript_consumer_version_and_sources(self):
        metadata = json.loads((ROOT / "language/typescript/package.json").read_text(encoding="utf-8"))
        registry = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(registry["TypeScript"]["source_version"], metadata["version"])
        version = registry["TypeScript"]["published_version"]
        package = json.loads((ROOT / "language/typescript/examples/consumer/package.json").read_text(encoding="utf-8"))
        lockfile = json.loads((ROOT / "language/typescript/examples/consumer/package-lock.json").read_text(encoding="utf-8"))
        self.assertEqual(package["dependencies"]["@axisvela/praxo-core"], version)
        self.assertEqual(lockfile["packages"][""]["dependencies"]["@axisvela/praxo-core"], version)
        self.assertEqual(lockfile["packages"]["node_modules/@axisvela/praxo-core"]["version"], version)
        page = SimpleNamespace(meta={})
        for filename in ("starter.js", "test_starter.test.js"):
            marker = "<!-- typescript-consumer-source: " + filename + " -->"
            source = (ROOT / "language/typescript/examples/consumer" / filename).read_text(encoding="utf-8")
            self.assertEqual(docs_hooks.on_page_markdown(marker, page, None, None), "```javascript\n" + source.rstrip() + "\n```")
            for prefix in ("", "zh-CN/"):
                guide = (ROOT / "docs" / prefix / "getting-started/consumer-typescript.md").read_text(encoding="utf-8")
                self.assertIn(marker, guide)
                self.assertIn("@axisvela/praxo-core@" + version, guide)

    def test_built_typescript_consumer_source(self):
        for prefix in ("", "zh-CN/"):
            html = (ROOT / "site" / prefix / "getting-started/consumer-typescript/index.html").read_text(encoding="utf-8")
            parser = Links()
            parser.feed(html)
            text = "".join(parser.text)
            self.assertIn("function buildAgent(", text)
            self.assertIn('test("denied tool has no effect"', text)
            self.assertNotIn("typescript-consumer-source:", html)

    def test_python_consumer_version_and_sources(self):
        metadata = tomllib.loads((ROOT / "language/python/pyproject.toml").read_text(encoding="utf-8"))
        registry = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(registry["Python"]["source_version"], metadata["project"]["version"])
        version = registry["Python"]["published_version"]
        requirement = "praxo-core==" + version
        self.assertEqual((ROOT / "language/python/examples/consumer/requirements.txt").read_text().strip(), requirement)
        page = SimpleNamespace(meta={})
        for filename in ("starter.py", "test_starter.py"):
            marker = "<!-- python-consumer-source: " + filename + " -->"
            source = (ROOT / "language/python/examples/consumer" / filename).read_text(encoding="utf-8")
            self.assertEqual(docs_hooks.on_page_markdown(marker, page, None, None), "```python\n" + source.rstrip() + "\n```")
            for prefix in ("", "zh-CN/"):
                guide = (ROOT / "docs" / prefix / "getting-started/consumer-python.md").read_text(encoding="utf-8")
                self.assertIn(marker, guide)
                self.assertIn(requirement, guide)

    def test_built_python_consumer_source(self):
        for prefix in ("", "zh-CN/"):
            html = (ROOT / "site" / prefix / "getting-started/consumer-python/index.html").read_text(encoding="utf-8")
            parser = Links()
            parser.feed(html)
            text = "".join(parser.text)
            self.assertIn("def build_agent(", text)
            self.assertIn("def test_denied_tool_has_no_effect(", text)
            self.assertNotIn("python-consumer-source:", html)

    def test_consumer_version_matches_recommended_release(self):
        registry = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        version = registry["Go"]["published_version"].removeprefix("v")
        module = (ROOT / "language/go/examples/consumer-go/go.mod").read_text(encoding="utf-8")
        self.assertIn("require github.com/axisvela/praxo-core-go/v2 v" + version + "\n", module)
        for prefix in ("", "zh-CN/"):
            guide = (ROOT / "docs" / prefix / "getting-started/consumer-go.md").read_text(encoding="utf-8")
            self.assertIn("go get github.com/axisvela/praxo-core-go/v2@v" + version, guide)

    def test_consumer_source_uses_tested_files(self):
        page = SimpleNamespace(meta={})
        for filename in ("main.go", "main_test.go"):
            marker = "<!-- go-consumer-source: " + filename + " -->"
            source = (ROOT / "language/go/examples/consumer-go" / filename).read_text(encoding="utf-8")
            rendered = docs_hooks.on_page_markdown(marker, page, None, None)
            self.assertEqual(rendered, "```go\n" + source.rstrip() + "\n```")
            for prefix in ("", "zh-CN/"):
                text = (ROOT / "docs" / prefix / "getting-started/consumer-go.md").read_text(encoding="utf-8")
                self.assertIn(marker, text)

    def test_built_consumer_source(self):
        for prefix in ("", "zh-CN/"):
            html = (ROOT / "site" / prefix / "getting-started/consumer-go/index.html").read_text(encoding="utf-8")
            parser = Links()
            parser.feed(html)
            text = "".join(parser.text)
            self.assertIn("func runScenario(", text)
            self.assertIn("func TestDeniedToolHasNoEffect(", text)
            self.assertNotIn("go-consumer-source:", html)
