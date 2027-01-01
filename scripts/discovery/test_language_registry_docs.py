import importlib.util
import io
import json
import re
import sys
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
from scripts.checks import check_language_releases as RELEASES
SPEC = importlib.util.spec_from_file_location(
    "sync_language_registry_docs", ROOT / "scripts/discovery/sync_language_registry_docs.py"
)
SYNC = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(SYNC)

SAMPLE_ONLY = {
    "clojure",
    "fsharp",
    "groovy",
    "javascript",
    "kotlin",
    "opencl",
    "scala",
}
NON_REGISTRY = SAMPLE_ONLY | {"go"}


class LanguageRegistryDocsTests(unittest.TestCase):
    def test_source_versions_match_manifests_and_seed_matches_metadata(self):
        disk_meta = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        self.assertEqual(SYNC.manifest_data(), disk_meta)
        self.assertEqual(set(disk_meta), {entry["name"] for entry in SYNC.LANGUAGES})
        checked_manifests = 0
        for entry in SYNC.LANGUAGES:
            with self.subTest(language=entry["name"]):
                source = entry["source_version"]
                self.assertTrue(source)
                manifest = RELEASES.MANIFESTS.get(entry["name"])
                if manifest is not None:
                    checked_manifests += 1
                    text = (ROOT / manifest[0]).read_text(encoding="utf-8")
                    match = re.search(manifest[1], text)
                    self.assertIsNotNone(match, manifest[0])
                    self.assertEqual(RELEASES._normalize(match.group(1)), RELEASES._normalize(source))
                for part in RELEASES._tag_parts(entry.get("tag", "")):
                    tag_match = RELEASES.TAG_VERSION.search(part) or re.fullmatch(r"v(\d+\.\d+\.\d+(?:-\d+)?)", part)
                    self.assertIsNotNone(tag_match, part)
                    self.assertEqual(
                        RELEASES._base_version(tag_match.group(1)),
                        RELEASES._base_version(source),
                    )
                if SYNC.published_available(entry):
                    self.assertTrue(entry["published_version"])
                    self.assertIn(entry["published_version"], entry["status"])
                else:
                    self.assertEqual(entry["published_version"], "")
        self.assertGreater(checked_manifests, 20)
        agent_map = json.loads((ROOT / "docs/getting-started/agent-integration.json").read_text(encoding="utf-8"))
        by_name = {row["language"]: row for row in agent_map["languages"]}
        for entry in SYNC.LANGUAGES:
            if entry["name"] in by_name:
                self.assertEqual(by_name[entry["name"]]["version"], SYNC.recommended_version(entry))
                self.assertEqual(by_name[entry["name"]]["sourceVersion"], entry["source_version"].removeprefix("v"))

    def test_status_matches_published_version(self):
        for entry in SYNC.LANGUAGES:
            if not entry["published_version"]:
                continue
            with self.subTest(language=entry["name"]):
                self.assertIn(entry["published_version"], entry["status"])

    def test_released_minor_versions_use_unpinned_install_commands(self):
        for name in ("Go", "Python", "TypeScript", "Java", "Rust", "C#", "Haskell"):
            entry = next(item for item in SYNC.LANGUAGES if item["name"] == name)
            with self.subTest(language=name):
                self.assertTrue(SYNC.published_available(entry))
                self.assertTrue(entry["tag"])
                self.assertTrue(entry["status"].startswith("published"))
                self.assertIn(entry["published_version"], entry["status"])
                self.assertNotIn(entry["published_version"], entry["install"])
                self.assertNotIn("==", entry["install"])
                if name == "Go":
                    self.assertEqual(entry["tag"], f"go/{entry['source_version']}")
                    self.assertIn(f"source tag {entry['tag']}", entry["status"])
                if entry["dir"] != ".":
                    text = SYNC.render_registry(entry, ROOT / entry["dir"])
                    self.assertIn(f"| Source tag | `{entry['tag']}` |", text)

    def test_php_published_artifact_correction(self):
        entry = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "PHP")
        self.assertTrue(SYNC.published_available(entry))
        pub = entry["published_version"]
        self.assertTrue(pub)
        self.assertIn(f"published {pub} on Packagist", entry["status"])
        self.assertIn(f"source tag {entry['tag']}", entry["status"])
        directory = ROOT / entry["dir"]
        registry = SYNC.render_registry(entry, directory)
        self.assertIn("published on Packagist", registry)
        self.assertIn(f"| Version | `{entry['source_version']}` |", registry)
        if pub != entry["source_version"]:
            self.assertNotIn(pub, registry)
        self.assertEqual(SYNC.manifest_data()["PHP"]["status"], entry["status"])
        self.assertIn("0.10.1 is broken", (directory / "PUBLISHING.md").read_text(encoding="utf-8"))

    def test_perl_release_records_published_version(self):
        entry = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Perl")
        rel, pattern = RELEASES.MANIFESTS["Perl"]
        match = re.search(pattern, (ROOT / rel).read_text(encoding="utf-8"))
        self.assertIsNotNone(match)
        self.assertEqual(RELEASES._normalize(entry["source_version"]), RELEASES._normalize(match.group(1)))
        self.assertTrue(entry["tag"].startswith("perl/v"))
        self.assertEqual(entry["tag"].removeprefix("perl/v"), entry["source_version"])
        self.assertTrue(entry["published_version"])
        self.assertEqual(entry["install"], "cpanm Praxo::Core")
        self.assertIn(f"published {entry['published_version']} on CPAN", entry["status"])
        self.assertIn(f"source tag {entry['tag']}", entry["status"])

    def test_java_install_uses_published_not_source_version(self):
        entry = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Java")
        text = (ROOT / entry["dir"] / "README.md").read_text(encoding="utf-8")
        install = text.split("## Install\n", 1)[1].split("\n## ", 1)[0]
        self.assertIn(f"<version>{entry['published_version']}</version>", install)
        if entry["source_version"] != entry["published_version"]:
            self.assertNotIn(f"<version>{entry['source_version']}</version>", install)

    def test_java_gradle_and_release_jar_docs(self):
        from scripts.discovery import jvm_install

        entry = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Java")
        directory = ROOT / entry["dir"]
        jar_ver = jvm_install.jar_version(entry)
        self.assertEqual(jvm_install.jar_version({"source_version": "9.9.9"}), "9.9.9")
        self.assertEqual(
            jvm_install.jar_version({"source_version": "9.9.9", "release_jar_version": "v1.2.3"}),
            "1.2.3",
        )
        self.assertEqual(SYNC.manifest_data()["Java"]["release_jar_version"], entry["release_jar_version"])
        jar_name = f"praxo-core-{jar_ver}.jar"
        release_url = f"https://github.com/axisvela/praxo-core/releases/tag/java/v{jar_ver}"
        readme = (directory / "README.md").read_text(encoding="utf-8")
        install = readme.split("## Install\n", 1)[1].split("\n## ", 1)[0]
        self.assertIn(f'implementation("com.axisvela:praxo-core:{entry["published_version"]}")', install)
        self.assertIn(f"implementation 'com.axisvela:praxo-core:{entry['published_version']}'", install)
        self.assertNotIn(f"praxo-core-{entry['source_version']}.jar", install)
        self.assertIn(jar_name, readme)
        self.assertIn(release_url, readme)
        self.assertIn(f'implementation(files("libs/{jar_name}"))', readme)
        self.assertIn("flatDir { dirs(\"libs\") }", readme)
        if jar_ver == entry["published_version"]:
            self.assertNotIn("not on Maven Central", readme)
            self.assertNotIn("until Maven Central catches up", readme)
            self.assertIn("Maven Central", readme)
        if jar_ver != entry["source_version"]:
            self.assertNotIn(f"praxo-core-{entry['source_version']}.jar", readme)
            self.assertNotIn(f"releases/tag/java/v{entry['source_version']}", readme)
        registry = (directory / "REGISTRY.md").read_text(encoding="utf-8")
        self.assertIn(
            '| Gradle (Kotlin DSL) | `implementation("com.axisvela:praxo-core:<version>")` |',
            registry,
        )
        self.assertIn(
            "| Gradle (Groovy DSL) | `implementation 'com.axisvela:praxo-core:<version>'` |",
            registry,
        )
        self.assertIn(
            f"| Release JAR | [GitHub Release `java/v{jar_ver}`]({release_url}) |",
            registry,
        )
        for name in ("llms.txt", "llms.md"):
            text = (directory / name).read_text(encoding="utf-8")
            self.assertIn(
                '- install_gradle: `implementation("com.axisvela:praxo-core:<version>")`',
                text,
            )
            self.assertIn(
                f"- source_release_jar: [java/v{jar_ver}]({release_url}) (`{jar_name}`)",
                text,
            )
        python = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Python")
        self.assertNotIn("Gradle (Kotlin DSL)", SYNC.render_registry(python, ROOT / python["dir"]))
        self.assertNotIn("install_gradle", SYNC.render_llms(python, ROOT / python["dir"], False))

    def test_publication_requires_positive_evidence(self):
        entry = {"status": "published", "published_version": "0.1.0", "url": "https://example.com/package"}
        self.assertTrue(SYNC.published_available(entry))
        for change in (
            {"published_version": ""}, {"url": ""}, {"status": "prepared"},
            {"status": "pending registry merge"}, {"status": "not published"},
            {"status": "source-only"}, {"status": "shared implementation"},
            {"status": "published; source-only"},
        ):
            with self.subTest(change=change):
                self.assertFalse(SYNC.published_available(entry | change))
                self.assertEqual(SYNC.published_install_label(entry | change), "not published")
                self.assertEqual(SYNC.published_version_label(entry | change), "not published")

    def test_unpublished_entries_have_no_published_claim(self):
        for entry in SYNC.LANGUAGES:
            if SYNC.published_available(entry):
                continue
            with self.subTest(language=entry["name"]):
                self.assertEqual(entry["published_version"], "")
                self.assertEqual(entry["install"], "")
                self.assertTrue(entry["source_install"])
                directory = ROOT / entry["dir"]
                registry = SYNC.render_registry(entry, directory)
                self.assertIn(f"| Version | `{entry['source_version']}` |", registry)
                self.assertIn("| Install | not published |", registry)
                self.assertNotIn("| Published registry version |", registry)
                for markdown in (False, True):
                    text = SYNC.render_llms(entry, directory, markdown)
                    self.assertIn(f"- version: `{entry['source_version']}`", text)
                    self.assertIn("- install: not published", text)
                    self.assertNotIn("published_version", text)
                if entry["tier"] != "Shared":
                    row = next(row for row in SYNC.root_language_rows() if row[0] == entry["name"])
                    self.assertEqual(row[3], f"`{entry['source_version']}`")

    def test_unpublished_entries_use_checkout_paths(self):
        for name in ("OCaml", "Julia"):
            entry = next(entry for entry in SYNC.LANGUAGES if entry["name"] == name)
            with self.subTest(language=name):
                self.assertIn(entry["dir"], entry["source_install"])
                self.assertFalse(SYNC.published_available(entry))
        ocaml = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "OCaml")
        self.assertIn("replacement submission pending", ocaml["status"])
        julia = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Julia")
        self.assertIn("withdrawn", julia["status"])
        self.assertIn("not registered", julia["registry"])
        self.assertNotIn("pending", julia["status"])

    def test_readme_install_commands_match_current_registry(self):
        for entry in SYNC.LANGUAGES:
            if not SYNC.published_available(entry) or entry["name"] in {
                "Go", "PowerShell", "MATLAB", "Delphi / Free Pascal",
            }:
                continue
            with self.subTest(language=entry["name"]):
                text = (ROOT / entry["dir"] / "README.md").read_text(encoding="utf-8")
                if "registry verification pending" in entry["status"]:
                    self.assertIn(f"axisvela/praxo-core:{entry['source_version']}", text)
                    self.assertNotIn(f"axisvela/praxo-core:{entry['published_version']}", text)
                    continue
                self.assertIn(entry["install"], text)
                for command in re.findall(r"```[^\n]*\n(.*?)```", text, re.DOTALL):
                    for line in command.splitlines():
                        prefix = " ".join(entry["install"].split()[:2]) + " "
                        if line.startswith(prefix) and entry["package"] in line:
                            self.assertIn(entry["install"], line)

    def test_release_archive_installation_is_not_index_publication(self):
        octave = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "GNU Octave")
        self.assertEqual(octave["install"], "pkg install -forge praxo-core")
        self.assertIn("gnu-octave.github.io/packages/praxo-core", octave["url"])
        delphi = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Delphi / Free Pascal")
        self.assertIn("GitHub", delphi["registry"])
        self.assertIn("OPM VersionAsString 0.15.0.0", delphi["status"])
        self.assertNotIn("OPM listing unverified", delphi["status"])
        self.assertIn("github.com/axisvela/praxo-core/releases", delphi["install"])

    def test_delphi_packaging_release_records_published_opm(self):
        entry = next(entry for entry in SYNC.LANGUAGES if entry["name"] == "Delphi / Free Pascal")
        rel, pattern = RELEASES.MANIFESTS["Delphi / Free Pascal"]
        match = re.search(pattern, (ROOT / rel).read_text(encoding="utf-8"))
        self.assertIsNotNone(match)
        self.assertEqual(entry["source_version"], match.group(1))
        self.assertEqual(entry["tag"], f"delphi/v{entry['source_version']}")
        self.assertEqual(entry["spec_version"], (ROOT / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip())
        pub = entry["published_version"]
        self.assertTrue(pub)
        self.assertEqual(entry["url"], "https://github.com/axisvela/praxo-core/releases")
        for marker in (f"published {pub} on OPM", "OPM VersionAsString",
                       "Lazarus IDE/widgetsets unverified"):
            self.assertIn(marker, entry["status"])
        self.assertIn("github.com/axisvela/praxo-core/releases", entry["install"])

    def test_corrected_example_links(self):
        rust = (ROOT / "language/rust/README.md").read_text(encoding="utf-8")
        self.assertNotIn("language/go/examples", rust)
        self.assertNotIn("## Runnable Examples", rust)
        typescript = (ROOT / "language/typescript/README.md").read_text(encoding="utf-8")
        self.assertNotIn("https://github.com/axisvela/praxo-core/tree/main/examples", typescript)

    def test_check_rejects_stale_manifest(self):
        with TemporaryDirectory() as temporary:
            manifest = Path(temporary) / "registry-metadata.json"
            manifest.write_text("{}", encoding="utf-8")
            with (
                patch.object(SYNC, "MANIFEST", manifest),
                patch.object(SYNC, "ROOT", Path(temporary)),
                patch.object(SYNC, "LANGUAGES", []),
                patch.object(SYNC, "coding_agent_files", return_value={}),
                patch.object(SYNC, "manifest_data", return_value={"expected": {}}),
                patch("sys.argv", ["sync_language_registry_docs.py", "--check"]),
                patch("sys.stdout", new_callable=io.StringIO) as output,
            ):
                self.assertEqual(SYNC.main(), 1)
                self.assertIn("stale registry metadata", output.getvalue())
            manifest.write_text('{"expected": {}}', encoding="utf-8")
            with (
                patch.object(SYNC, "MANIFEST", manifest),
                patch.object(SYNC, "LANGUAGES", []),
                patch.object(SYNC, "coding_agent_files", return_value={}),
                patch.object(SYNC, "manifest_data", return_value={"expected": {}}),
                patch("sys.argv", ["sync_language_registry_docs.py", "--check"]),
            ):
                self.assertEqual(SYNC.main(), 0)

    def test_coding_agent_sync_repairs_drift_and_preserves_custom_fields(self):
        metadata = SYNC.manifest_data()
        original = json.loads((ROOT / "docs/getting-started/agent-integration.json").read_text(encoding="utf-8"))
        with TemporaryDirectory() as temporary:
            root = Path(temporary)
            for relative in (
                "docs/getting-started/agent-integration.json",
                "docs/getting-started/coding-agents.md",
                "docs/zh-CN/getting-started/coding-agents.md",
            ):
                target = root / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text((ROOT / relative).read_text(encoding="utf-8"), encoding="utf-8")
            manifest = root / "registry-metadata.json"
            with (
                patch.object(SYNC, "ROOT", root),
                patch.object(SYNC, "MANIFEST", manifest),
                patch.object(SYNC, "LANGUAGES", []),
                patch.object(SYNC, "manifest_data", return_value=metadata),
                patch("sys.stdout", new_callable=io.StringIO) as output,
            ):
                with patch("sys.argv", ["sync_language_registry_docs.py"]):
                    self.assertEqual(SYNC.main(), 0)
                path = root / "docs/getting-started/agent-integration.json"
                synced = json.loads(path.read_text(encoding="utf-8"))
                self.assertEqual(synced.keys(), original.keys())
                for key in original.keys() - {"languages"}:
                    self.assertEqual(synced[key], original[key])
                for before, after in zip(original["languages"], synced["languages"], strict=True):
                    published = metadata[after["language"]]
                    self.assertEqual(after["version"], SYNC.recommended_version(published))
                    self.assertEqual(
                        after["sourceVersion"],
                        published["source_version"].removeprefix("v"),
                    )
                    for field, canonical in (("install", "install"), ("registryPage", "url"), ("package", "package")):
                        self.assertEqual(after[field], published[canonical])
                    for key in before.keys() - {"version", "sourceVersion", "install", "registryPage", "package"}:
                        self.assertEqual(after[key], before[key])
                self.assertEqual(metadata["Go"]["source_version"], "v2.27.0")
                go = next(entry for entry in synced["languages"] if entry["language"] == "Go")
                self.assertEqual(go["version"], "2.27.0")
                self.assertEqual(go["install"], "go get github.com/axisvela/praxo-core-go/v2")
                for field in ("version", "install", "registryPage", "package"):
                    with self.subTest(field=field):
                        value = go[field]
                        go[field] = "9.9.9" if field == "version" else "stale"
                        path.write_text(json.dumps(synced, indent=2) + "\n", encoding="utf-8")
                        with patch("sys.argv", ["sync_language_registry_docs.py", "--check"]):
                            self.assertEqual(SYNC.main(), 1)
                        self.assertIn("agent-integration.json: stale", output.getvalue())
                        with patch("sys.argv", ["sync_language_registry_docs.py"]):
                            self.assertEqual(SYNC.main(), 0)
                        repaired = json.loads(path.read_text(encoding="utf-8"))
                        self.assertEqual(next(entry for entry in repaired["languages"] if entry["language"] == "Go")[field], value)
                        go[field] = value
                for prefix in ("", "zh-CN/"):
                    page = root / "docs" / prefix / "getting-started/coding-agents.md"
                    source = (ROOT / page.relative_to(root)).read_text(encoding="utf-8")
                    strip_versions = lambda text: re.sub(
                        r"(\| `[^`]+` \| )`[^`]+`( \| )`[^`]+`( \|)", r"\1VERSION\2VERSION\3", text
                    )
                    self.assertEqual(strip_versions(page.read_text(encoding="utf-8")), strip_versions(source))
                    page.write_text(
                        page.read_text(encoding="utf-8").replace(
                            f"`{SYNC.recommended_version(metadata['Go'])}`", "`9.9.9`"
                        ),
                        encoding="utf-8",
                    )
                    with patch("sys.argv", ["sync_language_registry_docs.py", "--check"]):
                        self.assertEqual(SYNC.main(), 1)
                    with patch("sys.argv", ["sync_language_registry_docs.py"]):
                        self.assertEqual(SYNC.main(), 0)
                with patch("sys.argv", ["sync_language_registry_docs.py", "--check"]):
                    self.assertEqual(SYNC.main(), 0)

    def test_every_registry_directory_is_indexed(self):
        language_dirs = sorted(
            path.name
            for path in (ROOT / "language").iterdir()
            if path.is_dir() and path.name not in NON_REGISTRY
        )
        indexed = sorted(
            Path(entry["dir"]).name
            for entry in SYNC.LANGUAGES
            if entry["dir"] != "."
        )
        self.assertEqual(language_dirs, indexed)
        index = (ROOT / "language/REGISTRY-INDEX.md").read_text(encoding="utf-8")
        for entry in SYNC.LANGUAGES:
            if entry["dir"] == ".":
                continue
            relative = Path(entry["dir"]).relative_to("language").as_posix()
            with self.subTest(language=entry["name"]):
                self.assertIn(f"{relative}/REGISTRY.md", index)
                self.assertIn(f"{relative}/llms.txt", index)
                self.assertIn(f"{relative}/llms.md", index)

    def test_example_links_match_example_directories(self):
        index = (ROOT / "language/REGISTRY-INDEX.md").read_text(encoding="utf-8")
        for entry in SYNC.LANGUAGES:
            if entry["dir"] == ".":
                continue
            relative = Path(entry["dir"]).relative_to("language").as_posix()
            directory = ROOT / entry["dir"]
            with self.subTest(language=entry["name"]):
                if (directory / "examples").is_dir():
                    self.assertIn(f"[examples]({relative}/examples/)", index)
                elif entry["name"] == "GNU Octave":
                    self.assertIn("[shared examples](matlab/examples/)", index)

    def test_sample_only_directories_are_indexed(self):
        index = (ROOT / "language/REGISTRY-INDEX.md").read_text(encoding="utf-8")
        for name in SAMPLE_ONLY:
            with self.subTest(language=name):
                self.assertIn(f"[examples]({name}/examples/)", index)

    def test_entries_exist_and_cover_package_metadata(self):
        for entry in SYNC.LANGUAGES:
            directory = ROOT / entry["dir"]
            with self.subTest(language=entry["name"]):
                registry = directory / "REGISTRY.md"
                llms_md = directory / "llms.md"
                llms_txt = directory / "llms.txt"
                readme = directory / "README.md"
                for path in (registry, llms_md, readme):
                    self.assertTrue(path.is_file(), path)
                if entry["dir"] == ".":
                    self.assertTrue((ROOT / "llms.txt").is_file())
                else:
                    self.assertTrue(llms_txt.is_file(), llms_txt)
                registry_text = registry.read_text(encoding="utf-8")
                if entry["dir"] == ".":
                    self.assertIn("## Languages", registry_text)
                    self.assertIn("## Boundaries", registry_text)
                    self.assertIn(entry["package"], registry_text)
                    self.assertIn(entry["source_version"], registry_text)
                    if entry["published_version"] and entry["published_version"] != entry["source_version"]:
                        self.assertNotIn(entry["published_version"], registry_text.replace(entry["install"], ""))
                else:
                    self.assertIn("## Package", registry_text)
                    self.assertIn("## Boundaries", registry_text)
                    self.assertIn(entry["package"], registry_text)
                    self.assertIn(entry["source_version"], registry_text)
                    if SYNC.published_available(entry):
                        self.assertIn(entry["install"], registry_text)
                    if entry["published_version"] and entry["published_version"] != entry["source_version"]:
                        self.assertNotIn(entry["published_version"], registry_text.replace(entry["install"], ""))
                    self.assertIn(entry["source_install"], registry_text)
                llms_text = llms_md.read_text(encoding="utf-8")
                if entry["published_version"] and entry["published_version"] != entry["source_version"]:
                    self.assertNotIn(entry["published_version"], registry_text.replace(entry["install"], ""))
                    self.assertNotIn(entry["published_version"], llms_text.replace(entry["install"], ""))
                    if SYNC.published_available(entry) and entry["dir"] != ".":
                        self.assertIn(entry["install"], llms_text)
                readme_text = readme.read_text(encoding="utf-8")
                self.assertIn(SYNC.BLOCK_START, readme_text)
                block = readme_text.split(SYNC.BLOCK_START, 1)[1].split("\n## ", 1)[0]
                base = "https://github.com/axisvela/praxo-core/blob/main"
                prefix = base if entry["dir"] == "." else f"{base}/{Path(entry['dir']).as_posix()}"
                for name in ("REGISTRY.md", "llms.txt", "llms.md"):
                    self.assertIn(f"]({prefix}/{name})", block)
                self.assertIn(
                    "](https://github.com/axisvela/praxo-core/blob/main/docs/getting-started/coding-agents.md)",
                    block,
                )
                self.assertNotIn("](REGISTRY.md)", block)
                self.assertTrue(llms_md.read_text(encoding="utf-8").startswith("# PRAXO-CORE"))
                if entry["dir"] != ".":
                    self.assertTrue(
                        llms_txt.read_text(encoding="utf-8").startswith("# PRAXO-CORE")
                    )

    def test_community_links_are_present(self):
        for entry in SYNC.LANGUAGES:
            directory = ROOT / entry["dir"]
            with self.subTest(language=entry["name"]):
                for name in ("REGISTRY.md", "llms.md", "README.md"):
                    text = (directory / name).read_text(encoding="utf-8")
                    self.assertIn("https://x.com/axisvela", text)
                    repository = SYNC.discovery(entry)["repository"]
                    if repository:
                        self.assertIn(f"https://github.com/{repository}", text)
            self.assertIn("https://weibo.com/u/1936025761", text)
            self.assertIn("https://www.linkedin.com/company/axisvela/", text)
            self.assertIn("https://www.facebook.com/profile.php?id=61596905732406", text)
            self.assertIn("https://www.youtube.com/@axisvela", text)
            self.assertIn("https://discord.com/channels/1575163993767809064/1575164343148875977", text)
            self.assertIn("https://github.com/axisvela/praxo-core/discussions", text)
            self.assertIn("https://github.com/axisvela/praxo-core/issues", text)
            self.assertIn("https://axisvela.github.io/praxo-core/", text)
            self.assertIn("https://axisvela.architect.pub", text)
        root_registry = (ROOT / "REGISTRY.md").read_text(encoding="utf-8")
        root_llms = (ROOT / "llms.md").read_text(encoding="utf-8")
        for text in (root_registry, root_llms):
            self.assertIn("https://x.com/axisvela", text)
            self.assertIn("https://weibo.com/u/1936025761", text)
            self.assertIn("https://www.linkedin.com/company/axisvela/", text)
            self.assertIn("https://www.facebook.com/profile.php?id=61596905732406", text)
            self.assertIn("https://www.youtube.com/@axisvela", text)
            self.assertIn("https://discord.com/channels/1575163993767809064/1575164343148875977", text)
            self.assertIn("https://github.com/axisvela/praxo-core/discussions", text)
            self.assertIn("https://github.com/axisvela/praxo-core/issues", text)
            self.assertIn("https://axisvela.github.io/praxo-core/", text)
            self.assertIn("https://axisvela.architect.pub", text)

    def test_machine_readable_manifest_matches_entries(self):
        manifest = json.loads((ROOT / "language/registry-metadata.json").read_text(encoding="utf-8"))
        for entry in SYNC.LANGUAGES:
            with self.subTest(language=entry["name"]):
                data = manifest[entry["name"]]
                self.assertEqual(data["source_version"], entry["source_version"])
                self.assertEqual(data["published_version"], entry["published_version"])
                self.assertEqual(data["install"], entry["install"])
                self.assertEqual(data["source_install"], entry["source_install"])

    def test_root_llms_points_to_language_entries(self):
        text = (ROOT / "llms.txt").read_text(encoding="utf-8")
        self.assertIn("language/REGISTRY-INDEX.md", text)
        for language in ("python", "typescript", "java", "rust", "csharp"):
            self.assertIn(f"language/{language}/llms.txt", text)

    def test_packaging_manifests_include_entries(self):
        checks = {
            "language/typescript/package.json": ('"llms.txt"', '"llms.md"', '"REGISTRY.md"'),
            "language/python/MANIFEST.in": ("llms.txt", "llms.md", "REGISTRY.md"),
            "language/rust/Cargo.toml": ('llms.txt', 'llms.md', 'REGISTRY.md'),
            "language/csharp/Praxo.Core/Praxo.Core.csproj": (
                "../llms.txt", "../llms.md", "../REGISTRY.md"
            ),
            "language/ruby/praxo-core.gemspec": ("llms.txt", "llms.md", "REGISTRY.md"),
            "language/elixir/mix.exs": ("llms.txt", "llms.md", "REGISTRY.md"),
            "language/perl/MANIFEST": ("llms.txt", "llms.md", "REGISTRY.md"),
            "language/haskell/praxo-core.cabal": ("llms.txt", "llms.md", "REGISTRY.md"),
            "language/java/pom.xml": ("llms.txt", "llms.md", "REGISTRY.md"),
        }
        for relative, terms in checks.items():
            text = (ROOT / relative).read_text(encoding="utf-8")
            for term in terms:
                with self.subTest(file=relative, term=term):
                    self.assertIn(term, text)


if __name__ == "__main__":
    unittest.main()
