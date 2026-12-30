import contextlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts.languages.ocaml import build_ocaml_package as package


class OcamlSplitSyncTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.version, cls.files = package.payload()

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.output = self.root / "package"

    def stage(self, archive=None, sync_split=False):
        with patch.object(package, "payload", return_value=(self.version, self.files)):
            with contextlib.redirect_stdout(io.StringIO()):
                return package.stage(self.output, archive, sync_split=sync_split)

    def split_fixture(self):
        self.output.mkdir()
        (self.output / ".git").mkdir()
        (self.output / ".git/config").write_bytes(b"untouched git metadata")
        (self.output / "README.md").write_bytes(b"existing tracked readme")
        (self.output / "unrelated.txt").write_bytes(b"unrelated tracked file")
        return {
            ("rev-parse", "--show-toplevel"): str(self.output),
            ("remote", "get-url", "--all", "origin"): "git@" + "github.com:axisvela/praxo-core-ocaml.git",
            ("status", "--porcelain", "--untracked-files=all"): "",
            ("ls-files", "--stage", "-z"): "100644 abc 0\tREADME.md\0" + "100644 def 0\tunrelated.txt\0",
        }

    def snapshot(self):
        return {p.relative_to(self.output): p.read_bytes() for p in self.output.rglob("*") if p.is_file()}

    def test_sync_clean_split_preserves_unrelated_tracked_and_git(self):
        responses = self.split_fixture()
        for origin in ("git@" + "github.com:axisvela/praxo-core-ocaml.git",
                       "https://github.com/axisvela/praxo-core-ocaml.git"):
            with self.subTest(origin=origin):
                responses[("remote", "get-url", "--all", "origin")] = origin
                with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
                    self.stage(sync_split=True)
                self.assertEqual((self.output / "README.md").read_bytes(), self.files["README.md"])
                self.assertEqual((self.output / "unrelated.txt").read_bytes(), b"unrelated tracked file")
                self.assertEqual((self.output / ".git/config").read_bytes(), b"untouched git metadata")
        for name, data in self.files.items():
            self.assertEqual((self.output / name).read_bytes(), data, name)

    def test_sync_rejects_wrong_remote_dirty_wrong_root_and_untracked_managed(self):
        responses = self.split_fixture()
        cases = [
            (("remote", "get-url", "--all", "origin"), remote, "Split origin")
            for remote in ("https://github.com/other/praxo-core-ocaml.git",
                           "https://github.com/axisvela/praxo-core-ocaml.git/extra",
                           "git@" + "github.com:axisvela/praxo-core-ocaml.git.evil",
                           "https://github.com/axisvela/praxo-core-ocaml.git\nhttps://github.com/other/repo")
        ] + [
            (("status", "--porcelain", "--untracked-files=all"), status, "entirely clean")
            for status in (" M unrelated.txt", "M  README.md", "?? untracked.txt")
        ] + [
            (("rev-parse", "--show-toplevel"), str(self.root), "exact git top-level"),
            (("ls-files", "--stage", "-z"), "", "untracked managed"),
            (("ls-files", "--stage", "-z"), "120000 abc 0\tREADME.md\0", "untracked managed"),
        ]
        before = self.snapshot()
        for command, response, message in cases:
            with self.subTest(command=command, response=response):
                changed = dict(responses)
                changed[command] = response
                with patch.object(package, "git", side_effect=lambda root, *args: changed[args]):
                    with self.assertRaisesRegex(ValueError, message):
                        self.stage(sync_split=True)
                self.assertEqual(self.snapshot(), before)

    def test_sync_accepts_clean_crlf_checkout_and_normalizes_written_bytes(self):
        responses = self.split_fixture()
        with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
            self.stage(sync_split=True)
            target = self.output / "src/praxo_core.ml"
            target.write_bytes(self.files["src/praxo_core.ml"].replace(b"\n", b"\r\n"))
            self.stage(sync_split=True)
        self.assertEqual(target.read_bytes(), self.files["src/praxo_core.ml"])
        self.assertNotIn(b"\r\n", target.read_bytes())

    def test_sync_accepts_legacy_manifest_hashes_from_lf_or_crlf_staging(self):
        responses = self.split_fixture()
        with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
            self.stage(sync_split=True)
            marker_path = self.output / package.OWNER
            manifest = json.loads(marker_path.read_bytes())
            lf_target = self.output / "src/praxo_json.ml"
            lf_bytes = self.files["src/praxo_json.ml"]
            crlf_target = self.output / "src/praxo_types.ml"
            crlf_bytes = self.files["src/praxo_types.ml"].replace(b"\n", b"\r\n")
            manifest["files"]["src/praxo_json.ml"] = package.sha256(lf_bytes.replace(b"\n", b"\r\n"))
            manifest["files"]["src/praxo_types.ml"] = package.sha256(self.files["src/praxo_types.ml"])
            lf_target.write_bytes(lf_bytes)
            crlf_target.write_bytes(crlf_bytes)
            marker_path.write_bytes(package.json_bytes(manifest))
            self.stage(sync_split=True)
        self.assertEqual(lf_target.read_bytes(), self.files["src/praxo_json.ml"])
        self.assertEqual(crlf_target.read_bytes(), self.files["src/praxo_types.ml"])

    def test_sync_retains_stale_owned_files_for_historical_api_snapshots(self):
        responses = self.split_fixture()
        old_name = "api/0.23.0.txt"
        initial = dict(self.files)
        initial[old_name] = b"historical api snapshot\n"
        manifest = json.loads(initial[package.OWNER])
        manifest["files"][old_name] = package.sha256(initial[old_name])
        initial[package.OWNER] = package.json_bytes(manifest)
        responses[("ls-files", "--stage", "-z")] += f"100644 abc 0\t{old_name}\0"
        with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
            with patch.object(package, "payload", return_value=(self.version, initial)):
                package.stage(self.output, sync_split=True)
            self.stage(sync_split=True)
        self.assertEqual((self.output / old_name).read_bytes(), initial[old_name])

    def test_sync_does_not_readopt_edited_generated_files(self):
        responses = self.split_fixture()
        with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
            self.stage(sync_split=True)
            (self.output / "README.md").write_bytes(b"committed edits to generated file")
            before = self.snapshot()
            with self.assertRaisesRegex(ValueError, "unowned or edited"):
                self.stage(sync_split=True)
        self.assertEqual(self.snapshot(), before)

    def test_sync_rejects_linked_managed_files(self):
        responses = self.split_fixture()
        readme = self.output / "README.md"
        elsewhere = self.root / "readme.md"
        try:
            os.link(readme, elsewhere)
        except OSError:
            self.skipTest("Hard link creation is not permitted")
        with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
            with self.assertRaisesRegex(ValueError, "hard-linked"):
                self.stage(sync_split=True)
        self.assertEqual(elsewhere.read_bytes(), b"existing tracked readme")

    def test_sync_rejects_symlink_managed_file(self):
        responses = self.split_fixture()
        target = self.output / "src"
        elsewhere = self.root / "elsewhere"
        elsewhere.mkdir()
        try:
            target.symlink_to(elsewhere, target_is_directory=True)
        except OSError:
            self.skipTest("Symlink creation is not permitted")
        with patch.object(package, "git", side_effect=lambda root, *args: responses[args]):
            with self.assertRaisesRegex(ValueError, "linked path"):
                self.stage(sync_split=True)
        self.assertEqual(list(elsewhere.iterdir()), [])

    def test_default_generated_refresh_does_not_require_clean_git(self):
        self.stage()
        (self.output / "untracked.txt").write_bytes(b"local notes")
        with patch.object(package, "git", side_effect=AssertionError("No split git checks in default mode")):
            self.stage()
        self.assertEqual((self.output / "untracked.txt").read_bytes(), b"local notes")


if __name__ == "__main__":
    unittest.main()
