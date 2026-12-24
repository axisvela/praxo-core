import io
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from scripts.release import csharp_artifact_consumer as consumer


def nuspec(version="0.15.1", package_id="Praxo.Core", license_name="MIT"):
    return (
        '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://schemas.microsoft.com/packaging/2012/06/nuspec.xsd">'
        "<metadata>"
        f"<id>{package_id}</id><version>{version}</version>"
        f'<license type="expression">{license_name}</license>'
        "<licenseUrl>https://licenses.nuget.org/MIT</licenseUrl>"
        "</metadata></package>"
    )


class CSharpArtifactConsumerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def nupkg(self, name="candidate.nupkg", version="0.15.1", package_id="Praxo.Core",
              license_name="MIT", omitted=None):
        target = self.root / name
        with zipfile.ZipFile(target, "w") as archive:
            for entry in consumer.REQUIRED_FILES:
                if entry == omitted:
                    continue
                payload = nuspec(version, package_id, license_name) if entry == "Praxo.Core.nuspec" else entry
                archive.writestr(entry, payload)
        return target

    def test_required_files_are_checked_before_dotnet(self):
        for omitted in consumer.REQUIRED_FILES:
            with self.subTest(omitted=omitted), patch.object(consumer.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "missing required files"):
                    consumer.main([str(self.nupkg(omitted=omitted))])
                run.assert_not_called()

    def test_package_identity_version_and_license_are_checked(self):
        for kwargs, message in (
            ({"version": "0.14.0"}, "version does not match"),
            ({"package_id": "Other"}, "unexpected package id"),
            ({"license_name": "Apache-2.0"}, "MIT license"),
        ):
            with self.subTest(**kwargs):
                with self.assertRaisesRegex(ValueError, message):
                    consumer.main([str(self.nupkg(**kwargs)), "--expected-version", "0.15.1"])

    def test_isolated_consumer_uses_local_source_and_closed_stdin(self):
        candidate = self.nupkg()
        calls = []

        def run(command, **kwargs):
            calls.append((command, kwargs))
            self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
            self.assertEqual(kwargs["timeout"], 180)
            self.assertNotEqual(Path(kwargs["cwd"]).resolve(), consumer.ROOT)
            self.assertEqual(kwargs["env"]["PRAXO_EXPECTED_VERSION"], "0.15.1")
            return subprocess.CompletedProcess(
                command,
                0,
                "nupkg consumer governed allow/deny passed\n"
                "nupkg consumer config assembly passed\n"
                "nupkg consumer delegation passed\n",
                "",
            )

        with patch.object(consumer.subprocess, "run", side_effect=run):
            consumer.main([str(candidate), "--expected-version", "0.15.1"])
        self.assertEqual(len(calls), 1)
        self.assertEqual(calls[0][0][1:], ["run", "-c", "Release"])

    def test_baseline_starter_uses_published_consumer_source(self):
        candidate = self.nupkg()
        baseline = self.nupkg("baseline.nupkg", version="0.14.0")
        calls = []

        def run(command, **kwargs):
            calls.append((command, kwargs))
            output = (
                "nupkg consumer governed allow/deny passed\n"
                "nupkg consumer config assembly passed\n"
                "nupkg consumer delegation passed\n"
                if "PRAXO_EXPECTED_VERSION" in kwargs["env"]
                else "allow: recorded; effects=1\ndeny: policy rejected; effects=0\n"
            )
            return subprocess.CompletedProcess(command, 0, output, "")

        with patch.object(consumer.subprocess, "run", side_effect=run):
            consumer.main([str(candidate), "--baseline-nupkg", str(baseline)])
        self.assertEqual(len(calls), 2)
        self.assertNotEqual(calls[0][1]["cwd"], calls[1][1]["cwd"])
        self.assertNotIn("PRAXO_EXPECTED_VERSION", calls[1][1]["env"])

    def test_failure_and_identical_baseline_fail(self):
        candidate = self.nupkg()
        with patch.object(consumer.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "dotnet")):
            with self.assertRaises(subprocess.CalledProcessError):
                consumer.main([str(candidate)])
        with self.assertRaisesRegex(ValueError, "distinct baseline"):
            consumer.main([str(candidate), "--baseline-nupkg", str(candidate)])

    def test_release_workflow_uses_the_isolated_consumer(self):
        workflow = (consumer.ROOT / ".github/workflows/release-csharp.yml").read_text(encoding="utf-8")
        self.assertIn("scripts.release.csharp_artifact_consumer", workflow)
        self.assertIn("--expected-version", workflow)
        self.assertLess(
            workflow.index("scripts.release.csharp_artifact_consumer"),
            workflow.index("dotnet nuget push"),
        )
        program = (consumer.ROOT / "scripts/release/CSharpArtifactConsumer.cs").read_text(encoding="utf-8")
        self.assertIn("nupkg consumer governed allow/deny passed", program)


@unittest.skipUnless(os.environ.get("PRAXO_CSHARP_NUPKG"), "set PRAXO_CSHARP_NUPKG for real nupkg acceptance")
class CSharpArtifactRegressionTests(unittest.TestCase):
    def test_actual_nupkg_and_optional_baseline(self):
        args = [os.environ["PRAXO_CSHARP_NUPKG"]]
        if os.environ.get("PRAXO_CSHARP_BASELINE_NUPKG"):
            args += ["--baseline-nupkg", os.environ["PRAXO_CSHARP_BASELINE_NUPKG"]]
        consumer.main(args)

    def test_actual_nupkg_missing_dll_is_rejected(self):
        source = Path(os.environ["PRAXO_CSHARP_NUPKG"]).resolve(strict=True)
        omitted = "lib/net8.0/Praxo.Core.dll"
        with tempfile.TemporaryDirectory() as directory:
            broken = Path(directory) / "broken.nupkg"
            with zipfile.ZipFile(source) as original, zipfile.ZipFile(broken, "w") as archive:
                self.assertIn(omitted, original.namelist())
                for entry in original.infolist():
                    if entry.filename != omitted:
                        archive.writestr(entry, original.read(entry))
            with patch.object(consumer.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "missing required files"):
                    consumer.main([str(broken)])
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
