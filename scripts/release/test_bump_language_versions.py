from __future__ import annotations

import json
from pathlib import Path
import tempfile
import unittest

from scripts.release.bump_language_versions import apply, check_applied, preflight
from scripts.release.release_plan import ReleaseEntry


class BumpLanguageVersionsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

        def write(rel: str, content: str):
            path = self.root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8", newline="\n")

        write("language/elixir/VERSION", "0.24.0\n")
        write("language/elixir/mix.exs", 'def project, do: [version: "0.24.0"]\n')
        write("language/elixir/lib/praxo/candidate.ex", 'def version, do: "0.24.0"\n')
        write("language/elixir/CANDIDATE_VERSION", "0.24.0\n")
        write("language/elixir/CHANGELOG.md", "# Changelog\n\n## Unreleased\n\n## [0.24.0] - 2026-12-24\n\n- Prior\n")
        write(
            "language/elixir/README.md",
            "Source version: `0.24.0`\nInstall: `{:praxo_core, \"~> 0.24.0\"}`\nTag shape: `elixir/v0.24.0`\n",
        )
        write("spec/languages.md", "| Elixir | `elixir/v0.24.0` |\n")
        self.metadata_before = {
            "Elixir": {
                "dir": "language/elixir",
                "source_version": "0.24.0",
                "published_version": "0.24.0",
                "tag": "elixir/v0.24.0",
                "spec_version": "0.3.0",
                "install": '{:praxo_core, "~> 0.24.0"}',
                "source_install": "Source build 0.24.0",
                "status": "published 0.24.0 on Hex; source tag elixir/v0.24.0",
            }
        }
        write("language/registry-metadata.json", json.dumps(self.metadata_before, indent=2))
        write(
            "scripts/discovery/sync_language_registry_docs.py",
            'LANGUAGES = [\n    {"dir": "language/elixir", "name": "Elixir", "version": "0.24.0", "source_version": "0.24.0", "tag": "elixir/v0.24.0", "install": \'{:praxo_core, "~> 0.24.0"}\', "status": "published 0.24.0 on Hex; source tag elixir/v0.24.0"},\n]\n',
        )
        self.bindings_before = {
            "schema": 1,
            "releaseGroups": [
                {"specVersion": "0.3.0", "releases": {"Elixir": "elixir/v0.24.0"}},
                {"specVersion": "0.4.0", "releases": {"Go": "go/v2.24.0"}},
            ],
        }
        write("spec/implementation-bindings.json", json.dumps(self.bindings_before, indent=2))
        self.entry = ReleaseEntry(
            name="Elixir", current="0.24.0", target="0.25.0",
            source_tag="elixir/v0.25.0", mirror_repo="axisvela/praxo-core-elixir",
            mirror_tag="v0.25.0", registry_workflow=None,
        )

    def test_preflight_and_safe_default_touch_only_language_files(self):
        self.assertEqual(preflight([self.entry], root=self.root, include_metadata=True), [])
        before_files = {
            p.relative_to(self.root).as_posix(): p.read_bytes()
            for p in self.root.rglob("*") if p.is_file()
        }
        errors = apply([self.entry], True, root=self.root, spec_version="0.4.0", date="2026-12-25")
        self.assertEqual(errors, [])
        after_files = {
            p.relative_to(self.root).as_posix(): p.read_bytes()
            for p in self.root.rglob("*") if p.is_file()
        }
        changed = {k for k in after_files if before_files.get(k) != after_files[k]}
        self.assertTrue(changed)
        self.assertTrue(all(k.startswith("language/elixir/") for k in changed), changed)
        self.assertEqual(self._json("spec/implementation-bindings.json"), self.bindings_before)
        self.assertEqual(self._json("language/registry-metadata.json"), self.metadata_before)
        self.assertEqual(check_applied([self.entry], root=self.root), [])

    def test_metadata_preserves_published_version_and_install_pin_and_sets_spec(self):
        errors = apply(
            [self.entry], True, root=self.root, spec_version="0.4.0", date="2026-12-25",
            include_metadata=True,
        )
        self.assertEqual(errors, [])
        meta = self._json("language/registry-metadata.json")["Elixir"]
        self.assertEqual(meta["source_version"], "0.25.0")
        self.assertEqual(meta["tag"], "elixir/v0.25.0")
        self.assertEqual(meta["published_version"], "0.24.0")
        self.assertEqual(meta["install"], '{:praxo_core, "~> 0.24.0"}')
        self.assertEqual(meta["spec_version"], "0.4.0")
        self.assertIn("published 0.24.0 on Hex", meta["status"])
        self.assertIn("source tag elixir/v0.25.0", meta["status"])
        seed = (self.root / "scripts/discovery/sync_language_registry_docs.py").read_text(encoding="utf-8")
        self.assertIn("~> 0.24.0", seed)
        self.assertIn("elixir/v0.25.0", seed)
        self.assertEqual(
            check_applied(
                [self.entry], root=self.root, include_metadata=True, spec_version="0.4.0",
                prior_published={"Elixir": "0.24.0"},
            ),
            [],
        )

    def test_additive_bindings_preserve_all_prior_pairs_and_reject_conflicts(self):
        extra = ReleaseEntry(
            name="Elixir", current="0.24.0", target="0.25.0",
            source_tag="elixir/v0.25.0", mirror_repo="axisvela/praxo-core-elixir",
            mirror_tag="v0.25.0", registry_workflow=None,
        )
        errors = apply(
            [extra], True, root=self.root, spec_version="0.4.0",
            include_bindings=True,
        )
        self.assertEqual(errors, [])
        bindings = self._json("spec/implementation-bindings.json")
        groups = {g["specVersion"]: g["releases"] for g in bindings["releaseGroups"]}
        self.assertEqual(groups["0.3.0"]["Elixir"], "elixir/v0.24.0")
        self.assertEqual(groups["0.4.0"]["Go"], "go/v2.24.0")
        self.assertEqual(groups["0.4.0"]["Elixir"], "elixir/v0.25.0")
        self.assertEqual(
            check_applied(
                [extra], root=self.root, include_bindings=True, spec_version="0.4.0",
                prior_bindings=self.bindings_before,
            ),
            [],
        )

        groups["0.4.0"]["Elixir"] = "elixir/v9.9.9"
        (self.root / "spec/implementation-bindings.json").write_text(json.dumps(bindings), encoding="utf-8")
        errs = apply([self.entry], True, root=self.root, spec_version="0.4.0", include_bindings=True)
        self.assertTrue(errs, "conflicting target group binding must fail")

    def test_readme_preserves_published_pins(self):
        path = self.root / "language/elixir/README.md"
        path.write_text(
            "Source version: `0.24.0`\nHex publishes `0.24.0`.\n`{:praxo_core, \"~> 0.24.0\"}`\n",
            encoding="utf-8",
        )
        self.assertEqual(apply([self.entry], True, root=self.root), [])
        text = path.read_text(encoding="utf-8")
        self.assertIn("Source version: `0.25.0`", text)
        self.assertIn("~> 0.24.0", text)
        self.assertNotIn("~> 0.25.0", text)

    def test_preflight_failure_writes_nothing(self):
        (self.root / "language/elixir/mix.exs").write_text('version: "0.1.0"\n', encoding="utf-8")
        before = (self.root / "language/elixir/VERSION").read_bytes()
        errors = apply([self.entry], True, root=self.root)
        self.assertTrue(errors)
        self.assertEqual((self.root / "language/elixir/VERSION").read_bytes(), before)

    def _json(self, rel: str):
        return json.loads((self.root / rel).read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
