import os
import hashlib
from pathlib import Path
import subprocess
import tempfile
import tarfile
import tomllib
import unittest
from unittest.mock import patch
import zipfile

from scripts.release import python_artifact_consumer as consumer


class PythonArtifactConsumerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def wheel(self, name="candidate.whl", omitted=None):
        target = self.root / name
        with zipfile.ZipFile(target, "w") as archive:
            for entry in consumer.REQUIRED_FILES:
                if entry != omitted:
                    archive.writestr(entry, name.encode())
        return target

    def test_isolated_install_and_upgrade_use_no_source_imports_or_indexes(self):
        candidate, baseline = self.wheel(), self.wheel("baseline.whl")
        calls = []

        def run(command, **kwargs):
            calls.append(command)
            self.assertEqual(command[1], "-I")
            self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
            self.assertEqual(kwargs["timeout"], 120)
            self.assertTrue(kwargs["check"])
            self.assertFalse(Path(kwargs["cwd"]).is_relative_to(consumer.ROOT))
            self.assertNotIn("PYTHONPATH", kwargs["env"])
            self.assertNotIn("PIP_INDEX_URL", kwargs["env"])
            self.assertEqual(kwargs["env"]["PIP_CONFIG_FILE"], os.devnull)
            project = tomllib.loads(
                (consumer.ROOT / "language/python/pyproject.toml").read_text(encoding="utf-8")
            )
            self.assertEqual(kwargs["env"]["PRAXO_EXPECTED_VERSION"], project["project"]["version"])
            self.assertEqual(kwargs["env"]["PRAXO_EXPECTED_SPEC"],
                             (consumer.ROOT / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip())
            if "pip" in command:
                self.assertIn("--no-index", command)
                self.assertIn("--no-deps", command)
                self.assertEqual(Path(command[-1]).parent, kwargs["cwd"])
            self.assertTrue((kwargs["cwd"] / "installed_smoke.py").is_file())

        with patch.object(consumer.venv, "create"), patch.object(consumer.subprocess, "run", side_effect=run):
            with patch.dict(os.environ, {"PYTHONPATH": "untrusted", "PIP_INDEX_URL": "https://example.com"}):
                consumer.main([str(candidate), "--baseline-wheel", str(baseline)])
        self.assertEqual(len(calls), 5)
        self.assertEqual([call[-1] for call in (calls[1], calls[3])], ["starter.py", "starter.py"])

    def test_missing_payload_and_identical_upgrade_fail_before_execution(self):
        for missing in consumer.REQUIRED_FILES:
            with self.subTest(missing=missing), patch.object(consumer.venv, "create") as create:
                with self.assertRaisesRegex(ValueError, "missing required files"):
                    consumer.main([str(self.wheel(omitted=missing))])
                create.assert_not_called()
        candidate = self.wheel()
        with self.assertRaisesRegex(ValueError, "distinct baseline"):
            consumer.main([str(candidate), "--baseline-wheel", str(candidate)])

    def test_subprocess_failure_is_not_accepted(self):
        with patch.object(consumer.venv, "create"), patch.object(
                consumer.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "python")):
            with self.assertRaises(subprocess.CalledProcessError):
                consumer.main([str(self.wheel())])

    def test_installed_conformance_uses_isolation_and_only_fixture_root(self):
        with patch.object(consumer.venv, "create"), patch.object(consumer.subprocess, "run") as run:
            consumer.main([str(self.wheel()), "--spec-root", str(consumer.ROOT)])
        command = run.call_args.args[0]
        self.assertEqual(command[1:3], ["-I", "-c"])
        self.assertIn("from praxo.conformance import run_all", command[3])
        self.assertNotIn("sys.path", command[3])
        self.assertEqual(command[-1], str(consumer.ROOT))

    def test_python_metadata_and_installed_release_checks(self):
        project = tomllib.loads((consumer.ROOT / "language/python/pyproject.toml").read_text(encoding="utf-8"))
        self.assertEqual(project["project"]["license"], "MIT")
        self.assertIn("setuptools>=77.0.3", project["build-system"]["requires"])
        self.assertIn("packaging>=24.2", project["build-system"]["requires"])
        self.assertEqual(project["project"]["dependencies"], [])
        workflow = (consumer.ROOT / ".github/workflows/release-python.yml").read_text(encoding="utf-8")
        self.assertIn('bin/python" -I "$GITHUB_WORKSPACE/language/python/tests/installed_smoke.py"', workflow)
        self.assertIn('bin/python" -I - "$GITHUB_WORKSPACE"', workflow)
        self.assertIn("Reject incomplete final wheel", workflow)
        self.assertIn("PythonArtifactRegressionTests.test_actual_wheel_missing_runtime_file_fails_before_execution", workflow)


@unittest.skipUnless(os.environ.get("PRAXO_RELEASE_WHEEL"), "set PRAXO_RELEASE_WHEEL for real wheel acceptance")
class PythonArtifactRegressionTests(unittest.TestCase):
    def test_actual_wheel_and_optional_baseline_starter(self):
        args = [os.environ["PRAXO_RELEASE_WHEEL"], "--spec-root", str(consumer.ROOT)]
        if os.environ.get("PRAXO_BASELINE_WHEEL"):
            args += ["--baseline-wheel", os.environ["PRAXO_BASELINE_WHEEL"]]
        consumer.main(args)

    def test_actual_wheel_missing_runtime_file_fails_before_execution(self):
        wheel = Path(os.environ["PRAXO_RELEASE_WHEEL"]).resolve(strict=True)
        omitted = "praxo/plugin_process.py"
        with tempfile.TemporaryDirectory() as temp:
            broken = Path(temp) / wheel.name
            with zipfile.ZipFile(wheel) as original, zipfile.ZipFile(broken, "w") as archive:
                self.assertIn(omitted, original.namelist())
                for entry in original.infolist():
                    if entry.filename != omitted:
                        archive.writestr(entry, original.read(entry))
            with patch.object(consumer.venv, "create") as create:
                with self.assertRaisesRegex(ValueError, "missing required files"):
                    consumer.main([str(broken)])
                create.assert_not_called()

    def test_wheel_and_sdist_runtime_files_agree(self):
        if not os.environ.get("PRAXO_RELEASE_SDIST"):
            self.skipTest("set PRAXO_RELEASE_SDIST for archive runtime comparison")
        wheel = Path(os.environ["PRAXO_RELEASE_WHEEL"]).resolve(strict=True)
        sdist = Path(os.environ["PRAXO_RELEASE_SDIST"]).resolve(strict=True)
        with zipfile.ZipFile(wheel) as archive:
            wheel_files = {name: hashlib.sha256(archive.read(name)).hexdigest() for name in archive.namelist()
                           if name.startswith("praxo/") and name.endswith(".py")}
        sdist_files = {}
        with tarfile.open(sdist, "r:gz") as archive:
            for member in archive.getmembers():
                name = member.name.partition("/")[2]
                if member.isfile() and name.startswith("praxo/") and name.endswith(".py"):
                    sdist_files[name] = hashlib.sha256(archive.extractfile(member).read()).hexdigest()
        self.assertTrue(wheel_files)
        self.assertEqual(wheel_files, sdist_files)


if __name__ == "__main__":
    unittest.main()
