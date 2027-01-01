import fnmatch
import json
import os
import re
import tempfile
import unittest
from pathlib import Path

from scripts.discovery import sync_language_mirrors as sync
from scripts.discovery.mirror_readme import _published, is_staged_source_tag, is_staged_source_tag


class MirrorSyncTests(unittest.TestCase):
    def test_mirror_keys_cover_newer_repositories(self):
        self.assertEqual(len(sync.MIRROR_KEYS), 27)
        self.assertEqual(
            set(sync.MIRROR_KEYS),
            {
                "go",
                "python",
                "typescript",
                "java",
                "rust",
                "csharp",
                "r",
                "elixir",
                "erlang",
                "perl",
                "haskell",
                "dart",
                "zig",
                "c",
                "cpp",
                "fortran",
                "cobol",
                "powershell",
                "matlab",
                "octave",
                "delphi",
                "objc",
                "javascript",
                "kotlin",
                "clojure",
                "groovy",
                "scala",
            },
        )

    def test_publication_sources_are_not_mirrored(self):
        for key in ("ruby", "php", "lua", "swift", "julia", "v", "ocaml", "nim", "d"):
            self.assertNotIn(key, sync.MIRROR_KEYS)

    def test_entries_come_from_registry_metadata(self):
        entries = {entry["key"]: entry for entry in sync.mirror_entries()}
        self.assertEqual(entries["python"]["package"], "praxo-core")
        self.assertEqual(entries["csharp"]["name"], "C#")
        self.assertIn("language/matlab-octave-core", entries["octave"]["source_dirs"])
        self.assertIn("language/matlab-octave-core", entries["matlab"]["source_dirs"])

    def test_sample_mirrors_are_hosted_examples_only(self):
        entries = {entry["key"]: entry for entry in sync.mirror_entries()}
        hosts = {
            "javascript": ("TypeScript", "axisvela/praxo-core-typescript", "0.9.0"),
            "kotlin": ("Java", "axisvela/praxo-core-java", "0.11.0"),
            "clojure": ("Java", "axisvela/praxo-core-java", "0.11.0"),
            "groovy": ("Java", "axisvela/praxo-core-java", "0.11.0"),
            "scala": ("Java", "axisvela/praxo-core-java", "0.11.0"),
        }
        for key, (host_name, host_repo, version) in hosts.items():
            with self.subTest(key=key):
                entry = entries[key]
                self.assertEqual(entry["mirror_kind"], "sample")
                self.assertEqual(entry["host"]["name"], host_name)
                self.assertEqual(entry["host"]["repository"], host_repo)
                self.assertEqual(entry["source_version"], version)
                self.assertEqual(entry["source_dirs"], [f"language/{key}"])
                self.assertEqual(entry["source_files"], [])
                self.assertEqual(entry["tag"], f"{key}/v{version}")
                readme = sync.sample_mirror_readme(entry, sync.ROOT)
                self.assertIn("PRAXO-CORE for ", readme)
                self.assertIn(host_repo, readme)
                self.assertIn("## Examples", readme)
                self.assertIn("## Reference Applications", readme)
                self.assertIn("does not publish mirror tags or registry packages", readme)

    def test_jvm_mirrors_document_gradle_and_release_jar(self):
        entries = {entry["key"]: entry for entry in sync.mirror_entries()}
        java = sync.mirror_readme(entries["java"], has_examples=True)
        self.assertIn("## Gradle and release JAR", java)
        host = entries["java"]
        published = host["published_version"]
        self.assertIn(f'implementation("com.axisvela:praxo-core:{published}")', java)
        self.assertIn(f"implementation 'com.axisvela:praxo-core:{published}'", java)
        jar_ver = host.get("release_jar_version") or host["source_version"]
        if jar_ver != published:
            self.assertIn(f"praxo-core-{jar_ver}.jar", java)
            self.assertIn(f"https://github.com/axisvela/praxo-core/releases/tag/java/v{jar_ver}", java)
        self.assertIn('flatDir { dirs("libs") }', java)
        if jar_ver == published:
            self.assertNotIn("not on Maven Central", java)
            self.assertIn("prefer the Maven Central coordinates", java)
            self.assertIn('excludeGroup("com.axisvela")', java)
        for key in ("kotlin", "clojure", "groovy", "scala"):
            with self.subTest(key=key):
                readme = sync.sample_mirror_readme(entries[key], sync.ROOT)
                self.assertIn(
                    f'| Host Gradle | `implementation("com.axisvela:praxo-core:{published}")` |',
                    readme,
                )
                if jar_ver != published:
                    self.assertIn(f"praxo-core-{jar_ver}.jar", readme)
                    self.assertIn(
                        f"https://github.com/axisvela/praxo-core/releases/tag/java/v{jar_ver}",
                        readme,
                    )
        javascript = sync.sample_mirror_readme(entries["javascript"], sync.ROOT)
        self.assertNotIn("Host Gradle", javascript)
        self.assertNotIn(".jar", javascript)

    def test_go_mirror_uses_root_sources(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["go"]
        self.assertEqual(entry["dir"], ".")
        self.assertEqual(entry["source_dirs"], ["language/go"])
        self.assertIn("language/go/go.mod", entry["source_files"])
        self.assertEqual(entry["readme_source"], "docs/languages/go/index.md")
        self.assertIn("language/go/examples", entry["examples_dirs"])

    def test_readme_and_gitignore_are_stable(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["python"]
        readme = sync.mirror_readme(entry)
        self.assertIn("PRAXO-CORE for Python", readme)
        self.assertIn("Canonical source:", readme)
        self.assertIn("language/python", readme)
        self.assertIn("praxo-core", readme)
        self.assertIn("## Highlights", readme)
        self.assertIn("## Quick start", readme)
        self.assertIn("## Community", readme)
        self.assertIn("https://x.com/axisvela", readme)
        self.assertIn("https://weibo.com/u/1936025761", readme)
        self.assertIn("https://www.linkedin.com/company/axisvela/", readme)
        self.assertIn("https://www.facebook.com/profile.php?id=61596905732406", readme)
        self.assertIn("https://www.youtube.com/@axisvela", readme)
        self.assertIn("https://discord.com/channels/1575163993767809064/1575164343148875977", readme)
        self.assertIn("https://github.com/axisvela/praxo-core/discussions", readme)
        self.assertIn("https://github.com/axisvela/praxo-core/issues", readme)
        self.assertIn("https://axisvela.github.io/praxo-core/", readme)
        self.assertIn("https://axisvela.architect.pub", readme)
        self.assertIn("build/", sync.mirror_gitignore())

    def test_readme_links_examples_when_present(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["python"]
        readme = sync.mirror_readme(entry, has_examples=True)
        self.assertIn("language/python/examples", readme)
        readme_zh = sync.mirror_readme_zh(entry, has_examples=True)
        self.assertIn("PRAXO-CORE Python 框架实现（中文）", readme_zh)
        self.assertIn("[English README](README.md)", readme_zh)
        self.assertIn("zh-CN/languages/python/", readme_zh)
        self.assertIn("language/python/examples", readme_zh)

    def test_sample_mirror_has_chinese_readme(self):
        entries = {entry["key"]: entry for entry in sync.mirror_entries()}
        for key in ("javascript", "kotlin", "clojure", "groovy", "scala"):
            with self.subTest(key=key):
                readme_zh = sync.sample_mirror_readme_zh(entries[key], sync.ROOT)
                self.assertIn("示例镜像（中文）", readme_zh)
                self.assertIn("[English README](README.md)", readme_zh)
                self.assertIn(entries[key]["host"]["repository"], readme_zh)
                self.assertIn("仅示例", readme_zh)

    def test_readme_uses_language_intro_and_example_catalog(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["rust"]
        readme = sync.mirror_readme(entry, has_examples=True)
        self.assertIn("Native Rust Framework", readme)
        self.assertIn("provider-fallback", readme)
        self.assertIn("## What's included", readme)
        self.assertIn("## Examples", readme)
        self.assertIn("## Scenario Tutorials", readme)

    def test_readme_lists_reference_applications(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["java"]
        readme = sync.mirror_readme(entry, has_examples=True)
        self.assertIn("## Reference Applications", readme)
        self.assertIn("language/java/application", readme)

    def test_go_mirror_readme_uses_root_layout(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["go"]
        readme = sync.mirror_readme(entry, has_examples=True)
        self.assertIn("PRAXO-CORE for Go", readme)
        self.assertIn("go get github.com/axisvela/praxo-core-go/v2", readme)
        self.assertNotIn(f"go get github.com/axisvela/praxo-core-go/v2@{entry['published_version']}", readme)
        self.assertIn(f"| Current version | `{entry['source_version']}` |", readme)
        self.assertIn("| Registry publication | published |", readme)
        self.assertIn("examples/consumer-go", readme)
        self.assertIn("examples/live-model", readme)
        self.assertIn("Tutorial", readme)
        self.assertIn("](examples)", readme)
        self.assertNotIn("Complete AI-native reference applications", readme)
        if entry["tag"]:
            self.assertIn("Canonical source tag", readme)
            if is_staged_source_tag(entry["tag"], sync.ROOT):
                self.assertIn(f"`{entry['tag']}` (staged, not created)", readme)
                self.assertNotIn(f"/tree/{entry['tag']}", readme)
            else:
                self.assertIn(f"https://github.com/axisvela/praxo-core/tree/{entry['tag']}", readme)
        else:
            self.assertNotIn("Canonical source tag", readme)
        self.assertIn("Go module publication mirror", readme)
        self.assertIn("synchronized from `language/go`", readme)

    def test_staged_source_tags_render_plain_text_not_tree_links(self):
        from scripts.discovery import mirror_readme as mr
        from scripts.discovery import mirror_readme_zh as mrzh

        staged_checked = 0
        for entry in sync.mirror_entries():
            if entry.get("tag") and entry.get("mirror_kind") != "sample":
                text = mr.mirror_readme(entry, root=sync.ROOT)
                text_zh = mrzh.mirror_readme_zh(entry, root=sync.ROOT)
                if is_staged_source_tag(entry["tag"], sync.ROOT):
                    staged_checked += 1
                    self.assertIn(f"`{entry['tag']}` (staged, not created)", text)
                    self.assertNotIn(f"/tree/{entry['tag']}", text)
                    self.assertIn("（暂存，尚未创建）", text_zh)
                    self.assertNotIn(f"/tree/{entry['tag']}", text_zh)
                else:
                    self.assertIn(f"https://github.com/axisvela/praxo-core/tree/{entry['tag']}", text)
                    self.assertIn(f"https://github.com/axisvela/praxo-core/tree/{entry['tag']}", text_zh)
        self.assertGreaterEqual(staged_checked, 0)
        self.assertFalse(is_staged_source_tag("custom/v9.9.9", sync.ROOT))
        with tempfile.TemporaryDirectory() as tmp:
            self.assertFalse(is_staged_source_tag("go/v2.26.0", Path(tmp)))
            root = Path(tmp)
            entry = {row["key"]: row for row in sync.mirror_entries()}["go"]
            inventory = root / "spec/release-records/0.4.0/runners.json"
            inventory.parent.mkdir(parents=True)
            inventory.write_text(json.dumps({"runners": [{
                "releaseTag": entry["tag"],
                "sourceTagStatus": "planned-source-tag-not-created",
            }]}), encoding="utf-8")
            self.assertTrue(is_staged_source_tag(entry["tag"], root))
            text = mr.mirror_readme(entry, root=root)
            text_zh = mrzh.mirror_readme_zh(entry, root=root)
            self.assertIn(f"`{entry['tag']}` (staged, not created)", text)
            self.assertIn("（暂存，尚未创建）", text_zh)
            self.assertNotIn(f"/tree/{entry['tag']}", text)

    def test_readme_resolves_intro_and_catalog_links_at_original_sources(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["dart"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sources = {
                "language/dart/README.md": (
                    "# Dart\n\nSee [contract](../../spec/README.md).\n\n"
                    "- Publishing setup: [PUBLISHING.md](PUBLISHING.md)\n"
                    "- [Site](https://example.com) and [mail](mailto:hello@example.com)\n"
                    "## Usage\n"
                ),
                "language/dart/examples/demo/README.md": (
                    "# Demo\n\nSee [setup](../../SETUP.md#build) and "
                    "[source](main.dart).\n"
                ),
                "language/dart/Tutorial/README.md": (
                    "# Tutorials\n\nSee [ecosystem](../ecosystem/README.md).\n"
                ),
                "language/dart/application/demo/README.md": (
                    "# Application\n\nSee [plan](../README.md) and [scope](#scope). "
                    + "Implementation in progress. " * 10 + "\n"
                ),
            }
            for relative, text in sources.items():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text, encoding="utf-8")
            readme = sync.mirror_readme(entry, has_examples=True, root=root)
            base = "https://github.com/axisvela/praxo-core/blob/main/"
            for target in (
                "spec/README.md", "language/dart/PUBLISHING.md",
                "language/dart/SETUP.md#build", "language/dart/examples/demo/main.dart",
                "language/dart/ecosystem/README.md", "language/dart/application/README.md",
                "language/dart/application/demo/README.md#scope",
            ):
                self.assertIn(f"]({base}{target})", readme)
            self.assertIn("](https://example.com)", readme)
            self.assertIn("](mailto:hello@example.com)", readme)
            self.assertIn("See each README for implementation scope and validation status.", readme)

    def test_go_catalog_links_resolve_to_canonical_ecosystem(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["go"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            path = root / "language/go/Tutorial/README.md"
            path.parent.mkdir(parents=True)
            path.write_text("# Tutorials\n\nSee [ecosystem](../ecosystem/README.md).\n", encoding="utf-8")
            readme = sync.mirror_readme(entry, root=root)
            self.assertIn(
                "](https://github.com/axisvela/praxo-core/blob/main/language/go/ecosystem/README.md)",
                readme,
            )

    def test_publication_requires_version_and_not_just_pending_registry(self):
        cases = [
            ("", "published", False),
            ("  ", "published", False),
            ("1.0.0", "source-only", False),
            ("1.0.0", "shared implementation", False),
            ("1.0.0", "pending registry merge", False),
            ("1.0.0", "split repository; registry crawler pending", False),
            ("1.0.0", "published; next upload pending", True),
            ("1.0.0", "release tarball published; package index PR pending", True),
        ]
        for version, status, expected in cases:
            with self.subTest(version=version, status=status):
                self.assertEqual(_published({"published_version": version, "status": status}), expected)

    def test_unavailable_package_readme_does_not_claim_source_only(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["dart"]
        for version, status in (("", "published"), ("1.0.0", "pending registry merge")):
            with self.subTest(version=version, status=status):
                readme = sync.mirror_readme(dict(entry, published_version=version, status=status))
                self.assertIn("| Registry publication | not published |", readme)
                self.assertNotIn("Install the package:", readme)
                self.assertIn("No published package is available.", readme)

    def test_pending_registry_archive_readme_uses_download_not_registry_install(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["octave"]
        entry = dict(entry, published_version="1.0.0", install="pkg install -forge praxo-core",
                     status="release tarball published; package index PR pending",
                     url="https://github.com/axisvela/praxo-core/releases/download/octave/v1.0.0/core.tar.gz")
        readme = sync.mirror_readme(entry)
        self.assertIn(f"| Current version | `{entry['source_version']}` |", readme)
        self.assertIn("| Download | [Release assets]", readme)
        self.assertIn("The registry listing is still pending", readme)
        self.assertNotIn("Install the package:", readme)
        self.assertNotIn("pkg install -forge praxo-core", readme)

    def test_workflow_triggers_cover_all_mirror_inputs(self):
        workflow = (sync.ROOT / ".github/workflows/language-mirrors.yml").read_text(encoding="utf-8")
        for event in ("push", "pull_request"):
            block = re.split(r"\n  \w", workflow.split(f"  {event}:\n", 1)[1], maxsplit=1)[0]
            patterns = [line.strip()[3:-1] for line in block.splitlines() if line.strip().startswith('- "')]
            for entry in sync.mirror_entries():
                inputs = [f"{source}/probe" for source in entry["source_dirs"]]
                inputs.extend(entry.get("source_files", []))
                inputs.extend([entry["readme_source"], "spec/SPEC_VERSION", "LICENSE"])
                for source in inputs:
                    with self.subTest(event=event, source=source):
                        self.assertTrue(any(fnmatch.fnmatchcase(source, pattern) for pattern in patterns))

    def test_build_mirror_copies_sources_and_ignores_artifacts(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["python"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language/python/praxo").mkdir(parents=True)
            (root / "language/python/praxo/__init__.py").write_text("x = 1\n", encoding="utf-8")
            (root / "language/python/build").mkdir()
            (root / "language/python/build/artifact.txt").write_text("no\n", encoding="utf-8")
            (root / "language/python/__pycache__").mkdir()
            (root / "language/python/__pycache__/x.pyc").write_bytes(b"no")
            (root / "spec").mkdir()
            (root / "spec/SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")

            target = root / "mirror"
            sync.build_mirror(entry, target, root)
            self.assertTrue((target / "language/python/praxo/__init__.py").is_file())
            self.assertTrue((target / "spec/SPEC_VERSION").is_file())
            self.assertTrue((target / "LICENSE").is_file())
            self.assertTrue((target / "README.md").is_file())
            self.assertTrue((target / "README.zh-CN.md").is_file())
            self.assertIn("中文", (target / "README.zh-CN.md").read_text(encoding="utf-8"))
            self.assertFalse((target / "language/python/build").exists())
            self.assertFalse((target / "language/python/__pycache__").exists())

    def test_build_mirror_keeps_git_directory_when_not_cleaning(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["python"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language/python").mkdir(parents=True)
            (root / "language/python/README.md").write_text("python\n", encoding="utf-8")
            (root / "spec").mkdir()
            (root / "spec/SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")
            target = root / "mirror"
            (target / ".git").mkdir(parents=True)
            (target / ".git/keep").write_text("keep\n", encoding="utf-8")

            sync.build_mirror(entry, target, root, clean=False)
            self.assertTrue((target / ".git/keep").is_file())
            self.assertTrue((target / "language/python/README.md").is_file())

    def test_build_mirror_ignores_local_lockfiles(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["dart"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language/dart").mkdir(parents=True)
            (root / "language/dart/pubspec.yaml").write_text("name: praxo\n", encoding="utf-8")
            (root / "language/dart/pubspec.lock").write_text("local lock\n", encoding="utf-8")
            (root / "spec").mkdir()
            (root / "spec/SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")

            target = root / "mirror"
            sync.build_mirror(entry, target, root)
            self.assertTrue((target / "language/dart/pubspec.yaml").is_file())
            self.assertFalse((target / "language/dart/pubspec.lock").exists())

    def test_build_mirror_excludes_sensitive_files(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["python"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language/python/praxo").mkdir(parents=True)
            (root / "language/python/praxo/__init__.py").write_text("x\n", encoding="utf-8")
            for name in (".env", ".env.production", "server.key", "client.pem"):
                (root / "language/python" / name).write_text("secret\n", encoding="utf-8")
            (root / "spec").mkdir()
            (root / "spec/SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")

            target = root / "mirror"
            sync.build_mirror(entry, target, root)
            self.assertTrue((target / "language/python/praxo/__init__.py").is_file())
            for name in (".env", ".env.production", "server.key", "client.pem"):
                self.assertFalse((target / "language/python" / name).exists(), name)
            self.assertIn(".env", (target / ".gitignore").read_text(encoding="utf-8"))

    def test_build_mirror_rejects_symlink(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["python"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "language/python").mkdir(parents=True)
            (root / "language/python/README.md").write_text("python\n", encoding="utf-8")
            (root / "outside").mkdir()
            (root / "outside/secret.txt").write_text("secret\n", encoding="utf-8")
            try:
                os.symlink(
                    root / "outside",
                    root / "language/python/link",
                    target_is_directory=True,
                )
            except (OSError, NotImplementedError):
                self.skipTest("symlink creation is not permitted")
            (root / "spec").mkdir()
            (root / "spec/SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")

            with self.assertRaises(SystemExit):
                sync.build_mirror(entry, root / "mirror", root)

    def test_build_mirror_includes_shared_matlab_octave_core(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["octave"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative in ("language/octave", "language/matlab-octave-core/praxo", "spec"):
                (root / relative).mkdir(parents=True)
            (root / "language/octave/README.md").write_text("octave\n", encoding="utf-8")
            (root / "language/matlab-octave-core/praxo/core.m").write_text("% core\n", encoding="utf-8")
            (root / "spec/SPEC_VERSION").write_text("0.2.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")

            target = root / "mirror"
            sync.build_mirror(entry, target, root)
            self.assertTrue((target / "language/matlab-octave-core/praxo/core.m").is_file())

    def test_build_sample_mirror_links_host_and_omits_spec(self):
        entry = {entry["key"]: entry for entry in sync.mirror_entries()}["javascript"]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for relative in (
                "language/javascript/examples/README.md",
                "language/javascript/examples/sample.mjs",
                "language/javascript/application/support-chatbot/README.md",
                "spec/SPEC_VERSION",
            ):
                (root / relative).parent.mkdir(parents=True, exist_ok=True)
            (root / "language/javascript/README.md").write_text("# JavaScript Sample\n\nSample over TypeScript.\n", encoding="utf-8")
            (root / "language/javascript/examples/README.md").write_text(
                "# Examples\n\n- [host](../../typescript/examples/representative-chain/README.md)\n",
                encoding="utf-8",
            )
            (root / "language/javascript/examples/sample.mjs").write_text("export {};\n", encoding="utf-8")
            (root / "language/javascript/application/support-chatbot/README.md").write_text(
                "# Chatbot\n\nReview-only sample.\n", encoding="utf-8"
            )
            (root / "spec/SPEC_VERSION").write_text("0.4.0\n", encoding="utf-8")
            (root / "LICENSE").write_text("MIT\n", encoding="utf-8")
            target = root / "mirror"
            sync.build_mirror(entry, target, root)
            readme = (target / "README.md").read_text(encoding="utf-8")
            self.assertIn("axisvela/praxo-core-typescript", readme)
            self.assertIn("language/javascript/examples/sample.mjs", readme)
            self.assertIn("support-chatbot", readme)
            self.assertTrue((target / "language/javascript/examples/sample.mjs").is_file())
            self.assertFalse((target / "spec").exists())
            rewritten = (target / "language/javascript/examples/README.md").read_text(encoding="utf-8")
            self.assertIn(
                "https://github.com/axisvela/praxo-core-typescript/blob/main/language/typescript/examples/representative-chain/README.md",
                rewritten,
            )

    def test_parse_only_filters_and_rejects_unknown(self):
        self.assertEqual(sync.parse_only("python,java"), ["python", "java"])
        self.assertIsNone(sync.parse_only(None))
        with self.assertRaises(SystemExit):
            sync.parse_only("python,unknown")


if __name__ == "__main__":
    unittest.main()
