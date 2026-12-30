import contextlib
import io
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from scripts.languages.julia import build_julia_package as package


class JuliaPackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.version, cls.files = package.payload()

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.output = self.root / "standalone"

    def stage(self):
        with patch.object(package, "payload", return_value=(self.version, self.files)):
            return package.stage(self.output)

    def test_complete_standalone_payload(self):
        self.stage()
        expected = (package.ROOT / "language/julia/VERSION").read_text(encoding="utf-8").strip()
        self.assertEqual(self.version, expected)
        actual = {p.relative_to(self.output).as_posix(): p.read_bytes()
                  for p in self.output.rglob("*") if p.is_file()}
        self.assertEqual(actual, self.files)
        sdk = package.ROOT / "language/julia"
        for directory in ("src", "test", "conformance"):
            for source in (sdk / directory).rglob("*"):
                if source.is_file():
                    name = source.relative_to(sdk).as_posix()
                    expected = package.portable(source.read_bytes())
                    if name in package.RELOCATED:
                        expected = expected.replace(package.ROOT_LOOKUP, b'joinpath(@__DIR__, "..")')
                    self.assertEqual(self.files[name], expected, name)
        for name in ("Project.toml", "VERSION", "LICENSE"):
            self.assertEqual(self.files[name], package.portable((sdk / name).read_bytes()))
        self.assertNotIn("Manifest.toml", self.files)
        self.assertFalse(any(name.endswith((".exe", ".dll", ".so", ".ji")) for name in self.files))

    def test_fixture_dependencies_are_local_and_complete(self):
        for name in ("spec/execution/errors.json", "spec/parity/julia.md",
                     "spec/SPEC_VERSION", "spec/contract-versions.json",
                     "spec/contract-0.4.0/governance.json",
                     "spec/contract-0.4.0/configuration.json",
                     "spec/contract-0.4.0/delegation.json",
                     "spec/contract-0.4.0/config-manifest.json"):
            self.assertIn(name, self.files)
        catalog = json.loads(self.files["spec/contract-versions.json"])
        for entry in catalog["versions"].values():
            directory = "spec/" + entry["vectors"]
            for source in (package.ROOT / directory).rglob("*"):
                if source.is_file():
                    self.assertEqual(self.files[source.relative_to(package.ROOT).as_posix()],
                                     package.portable(source.read_bytes()))
        for name in package.RELOCATED:
            self.assertNotIn(package.ROOT_LOOKUP, self.files[name])
        provenance = json.loads(self.files["PROVENANCE.json"])
        self.assertEqual(provenance["relocated_fixture_roots"], list(package.RELOCATED))
        self.assertIn("not proof", provenance["note"])

    def test_public_dispatch_and_downloads_regressions_remain_in_pkg_test(self):
        entry = self.files["test/runtests.jl"].decode()
        for name in ("publication.jl", "http_transport.jl"):
            self.assertIn(f'include("{name}")', entry)
            self.assertIn("test/" + name, self.files)
        publication = self.files["test/publication.jl"].decode()
        for guard in ("PraxoCore.put! === Base.put!", "register!(tools, tool)", "run_agent("):
            self.assertIn(guard, publication)
        transport = self.files["test/http_transport.jl"].decode()
        for guard in ('ip"127.0.0.1"', "PraxoCore.PraxoHttp.post", "openai_compatible",
                      "anthropic", "gemini", "harmovela_sink", "otel_sink"):
            self.assertIn(guard, transport)

    def test_readme_installation_quickstart_and_limits(self):
        readme = self.files["README.md"].decode()
        readme_zh = self.files["README.zh-CN.md"].decode()
        self.assertIn(self.version, readme_zh)
        self.assertIn("PRAXO-CORE", readme_zh)
        for text in (self.version, "PRAXO-CORE (also written praxocore)",
                     'Pkg.add(url="https://github.com/axisvela/PraxoCore.jl.git", rev=',
                     'AgentOptions(StaticModel("Hello from Julia"))', "run_agent(",
                     "registers no tools", "fail-closed", "not live-provider quality"):
            self.assertIn(text, readme)
        self.assertNotIn('Pkg.develop(path="language/', readme)
        self.assertNotIn("__VERSION__", readme)
        verifier = (package.ROOT / "scripts/languages/julia/verify_consumer.jl").read_text()
        for text in ("mktempdir()", "cd(consumer)", "Pkg.activate(consumer)",
                     "Pkg.develop(path=package)", 'Pkg.test("PraxoCore"',
                     "pathof(PraxoCore)", "quickstart = joinpath(consumer",
                     "Base.julia_cmd()", "--project=$consumer"):
            self.assertIn(text, verifier)

    def test_check_managed_accepts_lf_crlf_and_unrelated_metadata(self):
        self.stage()
        for name, data in self.files.items():
            (self.output / name).write_bytes(data.replace(b"\n", b"\r\n"))
        (self.output / ".git").mkdir()
        (self.output / ".git/config").write_bytes(b"untouched")
        (self.output / "local-notes").write_bytes(b"unmanaged")
        before = {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
        package.check_managed(self.output)
        self.assertEqual(before, {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()})

    def test_missing_modified_and_stale_files_reported_without_writes(self):
        self.stage()
        (self.output / "Project.toml").unlink()
        (self.output / "README.md").write_bytes(b"modified")
        for name in ("src/stale.jl", "test/stale.jl", "conformance/stale.jl", "spec/stale.json"):
            (self.output / name).write_bytes(b"stale")
        before = {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
        with self.assertRaises(ValueError) as error:
            package.check_managed(self.output)
        for message in ("missing: Project.toml", "modified: README.md", "stale: src/stale.jl",
                        "stale: test/stale.jl", "stale: conformance/stale.jl", "stale: spec/stale.json"):
            self.assertIn(message, str(error.exception))
        self.assertEqual(before, {p: p.read_bytes() for p in self.output.rglob("*") if p.is_file()})

    def test_existing_output_is_never_adopted_or_overwritten(self):
        self.output.mkdir()
        sentinel = self.output / "Project.toml"
        sentinel.write_bytes(b'version = "0.11.0"\n')
        with self.assertRaisesRegex(ValueError, "already exists"):
            self.stage()
        self.assertEqual(sentinel.read_bytes(), b'version = "0.11.0"\n')
        self.assertEqual(list(self.output.iterdir()), [sentinel])

    def test_source_version_mismatch_and_changed_root_lookup_fail_before_writes(self):
        source = self.root / "canonical"
        provenance = json.loads(self.files["PROVENANCE.json"])
        for name in provenance["inputs_lf_sha256"]:
            target = source / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(package.ROOT / name, target)
        version = source / "language/julia/VERSION"
        version.write_bytes(b"0.11.0\n")
        with self.assertRaisesRegex(ValueError, "must agree"):
            package.stage(self.output, root=source)
        self.assertFalse(self.output.exists())
        version.write_bytes(self.files["VERSION"])
        target = source / "language/julia/test/candidate_errors.jl"
        target.write_bytes(target.read_bytes().replace(package.ROOT_LOOKUP, b'"changed"'))
        with self.assertRaisesRegex(ValueError, "root relocation"):
            package.stage(self.output, root=source)
        self.assertFalse(self.output.exists())

    def test_missing_fixture_and_portable_source_inputs(self):
        source = self.root / "canonical"
        provenance = json.loads(self.files["PROVENANCE.json"])
        for name in provenance["inputs_lf_sha256"]:
            target = source / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(package.portable((package.ROOT / name).read_bytes()).replace(b"\n", b"\r\n"))
        self.assertEqual(package.payload(source), (self.version, self.files))
        (source / "spec/execution/errors.json").unlink()
        with self.assertRaisesRegex(ValueError, "Missing regular source file"):
            package.stage(self.output, root=source)
        self.assertFalse(self.output.exists())

    def test_ci_keeps_builder_and_isolated_consumer_in_existing_job(self):
        workflow = (package.ROOT / ".github/workflows/ci-optional.yml").read_text()
        job = workflow.split("  julia-conformance:\n", 1)[1].split("\n  r-conformance:", 1)[0]
        for command in ("python -m unittest scripts.languages.julia.test_julia_package -v",
                        "python -m scripts.languages.julia.build_julia_package",
                        "--check-managed", "scripts/languages/julia/verify_consumer.jl",
                        'JULIA_LOAD_PATH: "@:@stdlib"'):
            self.assertIn(command, job)
        self.assertLess(job.index("build_julia_package --output"), job.index("verify_consumer.jl"))

    def test_linked_output_rejected(self):
        destination = self.root / "elsewhere"
        destination.mkdir()
        try:
            self.output.symlink_to(destination, target_is_directory=True)
        except OSError:
            self.skipTest("Symlink creation is not permitted")
        with self.assertRaisesRegex(ValueError, "linked path"):
            self.stage()
        self.assertEqual(list(destination.iterdir()), [])

    def test_cli_check_managed_is_read_only(self):
        self.stage()
        with patch.object(sys, "argv", ["builder", "--output", str(self.output), "--check-managed"]):
            with contextlib.redirect_stdout(io.StringIO()) as output:
                package.main()
        self.assertIn("Checked", output.getvalue())

    def split_git_runner(self, toplevel, remote="https://github.com/axisvela/PraxoCore.jl.git", status=""):
        def run(args, **kwargs):
            command = tuple(args[4:])
            values = {
                ("rev-parse", "--show-toplevel"): str(toplevel),
                ("remote", "get-url", "origin"): remote,
                ("status", "--porcelain", "--untracked-files=all", "--ignored"): status,
            }
            return subprocess.CompletedProcess(args, 0, stdout=values[command] + "\n", stderr="")
        return run

    def test_sync_checkout_replaces_managed_payload_and_preserves_root_files_and_git(self):
        self.stage()
        (self.output / ".git").mkdir()
        (self.output / ".git/config").write_bytes(b"split git config")
        (self.output / "src/removed.jl").write_bytes(b"stale source")
        (self.output / "spec/removed.json").write_bytes(b"stale fixture")
        (self.output / "notes.txt").write_bytes(b"unmanaged root note")
        before_git = (self.output / ".git/config").read_bytes()
        with patch.object(package.subprocess, "run", side_effect=self.split_git_runner(self.output)):
            result = package.sync_checkout(self.output)
        self.assertEqual(result, self.files)
        package.check_managed(self.output)
        self.assertFalse((self.output / "src/removed.jl").exists())
        self.assertFalse((self.output / "spec/removed.json").exists())
        self.assertEqual((self.output / "notes.txt").read_bytes(), b"unmanaged root note")
        self.assertEqual((self.output / ".git/config").read_bytes(), before_git)

    def test_sync_checkout_rejects_wrong_remote_dirty_tree_or_wrong_root_without_writes(self):
        self.stage()
        (self.output / ".git").mkdir()
        (self.output / ".git/config").write_bytes(b"split git config")
        (self.output / "notes.txt").write_bytes(b"before")
        cases = [
            (self.split_git_runner(self.output, remote="https://github.com/other/PraxoCore.jl.git"), "unexpected split remote"),
            (self.split_git_runner(self.output, status=" M Project.toml"), "dirty split checkout"),
            (self.split_git_runner(self.output, status="?? extra.jl"), "dirty split checkout"),
            (self.split_git_runner(self.root), "exact git top-level"),
        ]
        for runner, message in cases:
            with self.subTest(message=message):
                before = {p.relative_to(self.output): p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
                with patch.object(package.subprocess, "run", side_effect=runner):
                    with self.assertRaisesRegex(ValueError, message):
                        package.sync_checkout(self.output)
                after = {p.relative_to(self.output): p.read_bytes() for p in self.output.rglob("*") if p.is_file()}
                self.assertEqual(after, before)

    def test_cli_sync_split_requires_explicit_checkout_output(self):
        with patch.object(sys, "argv", ["builder", "--sync-split"]):
            with contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit):
                    package.main()
        with patch.object(package, "sync_checkout", return_value=self.files) as sync, \
             patch.object(sys, "argv", ["builder", "--sync-split", "--output", str(self.root / "split")]):
            with contextlib.redirect_stdout(io.StringIO()) as output:
                package.main()
        sync.assert_called_once_with(self.root / "split")
        self.assertIn("Synchronized", output.getvalue())


if __name__ == "__main__":
    unittest.main()
