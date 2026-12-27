import json
import tempfile
import unittest
from pathlib import Path

from scripts.release.release_plan import (
    check_plan,
    load_plan,
    manifest_version,
    validate_entry,
    ReleaseEntry,
)

ROOT = Path(__file__).resolve().parents[2]
PLAN = ROOT / "release/plan-2026-12-13.json"


class ReleasePlanTests(unittest.TestCase):
    def test_plan_covers_semantic_change_languages(self):
        entries = load_plan(PLAN)
        self.assertEqual(len(entries), 27)
        names = {entry.name for entry in entries}
        for name in ("Go", "Python", "TypeScript", "Java", "C#", "Rust", "C",
                     "C++", "PHP", "Ruby", "Lua", "Dart", "Zig", "D", "Perl",
                     "Elixir", "Erlang", "Julia", "R", "MATLAB", "GNU Octave",
                     "Nim", "OCaml", "Objective-C", "Swift", "Delphi / Free Pascal",
                     "V"):
            self.assertIn(name, names)
        for entry in entries:
            if entry.bump == "patch":
                self.assertEqual(entry.target.split(".")[:2], entry.current.split(".")[:2])
                self.assertGreater(int(entry.target.split(".")[2]),
                                   int(entry.current.split(".")[2]))
            else:
                self.assertGreater(int(entry.target.split(".")[1]),
                                   int(entry.current.split(".")[1]))
            self.assertTrue(entry.source_tag.endswith(entry.target))
            self.assertTrue(entry.mirror_tag.endswith(entry.target))
            self.assertTrue(entry.mirror_repo.startswith("axisvela/"))

    def test_manifest_versions_match_current_or_target(self):
        latest = {}
        for plan in sorted((ROOT / "release").glob("plan-*.json")):
            for entry in load_plan(plan):
                if entry.sample:
                    continue
                latest[entry.name] = entry
        entries = list(latest.values())
        self.assertEqual(check_plan(ROOT, entries), [])
        for entry in entries:
            self.assertIn(manifest_version(ROOT, entry.name),
                          (entry.current, entry.target))

    def test_tag_styles(self):
        entries = {entry.name: entry for entry in load_plan(PLAN)}
        self.assertEqual(entries["Go"].source_tag, "v2.17.0")
        self.assertEqual(entries["Julia"].mirror_tag, "0.15.0")
        self.assertEqual(entries["Swift"].mirror_tag, "0.15.0")
        self.assertEqual(entries["Python"].mirror_tag, "v0.18.0")

    def test_accepts_tag_only_sample_mirror_plan(self):
        path = ROOT / "release/plan-2026-12-27-sample-mirrors.json"
        entries = load_plan(path)
        self.assertEqual({entry.name for entry in entries}, {"JavaScript", "Kotlin", "Clojure", "Groovy", "Scala"})
        self.assertTrue(all(entry.sample for entry in entries))
        self.assertTrue(all(entry.registry_workflow is None for entry in entries))
        self.assertEqual(check_plan(ROOT, entries), [])
        self.assertEqual({entry.mirror_tag for entry in entries}, {"v0.9.0", "v0.11.0"})

    def test_rejects_sample_mirror_with_registry_workflow_or_wrong_tags(self):
        for changes in (
            {"registry_workflow": "release-java.yml"},
            {"mirror_tag": "v0.12.0"},
            {"source_tag": "kotlin/v0.10.0"},
        ):
            with self.subTest(changes=changes):
                values = {
                    "name": "Kotlin",
                    "current": "0.10.0",
                    "target": "0.11.0",
                    "source_tag": "kotlin/v0.11.0",
                    "mirror_repo": "axisvela/praxo-core-kotlin",
                    "mirror_tag": "v0.11.0",
                    "registry_workflow": None,
                    "bump": "minor",
                    "sample": True,
                }
                values.update(changes)
                with self.assertRaises(ValueError):
                    validate_entry(ReleaseEntry(**values))

    def test_accepts_prefixed_go_source_tag_with_unprefixed_mirror_tag(self):
        validate_entry(ReleaseEntry(
            name="Go", current="2.20.0", target="2.21.0",
            source_tag="go/v2.21.0",
            mirror_repo="axisvela/praxo-core-go",
            mirror_tag="v2.21.0", registry_workflow="release-go.yml",
        ))

    def test_rejects_prefixed_go_mirror_tag(self):
        with self.assertRaises(ValueError):
            validate_entry(ReleaseEntry(
                name="Go", current="2.20.0", target="2.21.0",
                source_tag="go/v2.21.0",
                mirror_repo="axisvela/praxo-core-go",
                mirror_tag="go/v2.21.0", registry_workflow="release-go.yml",
            ))

    def test_accepts_patch_target(self):
        validate_entry(ReleaseEntry(
            name="Python", current="0.17.0", target="0.17.1",
            source_tag="python/v0.17.1",
            mirror_repo="axisvela/praxo-core-python",
            mirror_tag="v0.17.1", registry_workflow="release-python.yml",
            bump="patch",
        ))

    def test_rejects_same_version_target(self):
        with self.assertRaises(ValueError):
            validate_entry(ReleaseEntry(
                name="Python", current="0.17.0", target="0.17.0",
                source_tag="python/v0.17.0",
                mirror_repo="axisvela/praxo-core-python",
                mirror_tag="v0.17.0", registry_workflow="release-python.yml",
            ))

    def test_rejects_unknown_language(self):
        document = json.loads(PLAN.read_text(encoding="utf-8"))
        document["languages"]["Unknown"] = document["languages"]["Python"]
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False,
                                         encoding="utf-8") as handle:
            json.dump(document, handle)
            path = Path(handle.name)
        try:
            with self.assertRaises(ValueError):
                load_plan(path)
        finally:
            path.unlink(missing_ok=True)


if __name__ == "__main__":
    unittest.main()
