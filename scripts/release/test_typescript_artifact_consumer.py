import io
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from scripts.release import typescript_artifact_consumer as consumer


class TypeScriptArtifactConsumerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def tarball(self, name="candidate.tgz", version="0.14.0", omitted=None,
                package_name="@axisvela/praxo-core", license_name="MIT"):
        target = self.root / name
        with tarfile.open(target, "w:gz") as archive:
            for entry in consumer.REQUIRED_FILES:
                if entry == omitted:
                    continue
                payload = (
                    json.dumps({
                        "name": package_name,
                        "version": version,
                        "license": license_name,
                    }).encode()
                    if entry == "package/package.json"
                    else entry.encode()
                )
                info = tarfile.TarInfo(entry)
                info.size = len(payload)
                archive.addfile(info, io.BytesIO(payload))
        return target

    def test_required_files_are_checked_before_install(self):
        for omitted in consumer.REQUIRED_FILES:
            with self.subTest(omitted=omitted), patch.object(consumer.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "missing required files"):
                    consumer.main([str(self.tarball(omitted=omitted))])
                run.assert_not_called()

    def test_identity_version_and_license_are_checked(self):
        for kwargs, message in (
            ({"version": "0.13.0"}, "version does not match"),
            ({"package_name": "other"}, "unexpected package name"),
            ({"license_name": "Apache-2.0"}, "MIT license"),
        ):
            with self.subTest(**kwargs):
                with self.assertRaisesRegex(ValueError, message):
                    consumer.main([str(self.tarball(**kwargs)), "--expected-version", "0.14.0"])

    def test_offline_install_and_upgrade_use_closed_stdin(self):
        candidate, baseline = self.tarball(), self.tarball("baseline.tgz", version="0.13.2")
        calls = []

        def run(command, **kwargs):
            calls.append((command, kwargs))
            self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
            self.assertIn(kwargs["timeout"], (120, 180))
            self.assertNotEqual(Path(kwargs["cwd"]).resolve(), consumer.ROOT)
            self.assertNotIn("npm_config_registry", kwargs["env"])
            return subprocess.CompletedProcess(command, 0, "ok", "")

        with patch.dict(os.environ, {"npm_config_registry": "https://example.com"}), \
                patch.object(consumer.subprocess, "run", side_effect=run):
            consumer.main([str(candidate), "--baseline-tarball", str(baseline),
                           "--expected-version", "0.14.0"])

        self.assertTrue(all("--offline" in command for command, _ in calls if "install" in command))
        smoke = next((command, kwargs) for command, kwargs in calls
                     if command[-1] == "installed-smoke.js")
        self.assertEqual(
            Path(smoke[1]["env"]["PRAXO_CONSUMER_ROOT"]).resolve(),
            Path(smoke[1]["cwd"]).resolve(),
        )
        starters = [command for command, _ in calls if command[-1] == "starter.js"]
        self.assertEqual(len(starters), 2)

    def test_smoke_failure_and_identical_baseline_fail(self):
        candidate = self.tarball()
        with patch.object(consumer.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "node")):
            with self.assertRaises(subprocess.CalledProcessError):
                consumer.main([str(candidate)])
        with self.assertRaisesRegex(ValueError, "distinct baseline"):
            consumer.main([str(candidate), "--baseline-tarball", str(candidate)])

    def test_workflow_runs_the_isolated_consumer(self):
        workflow = (consumer.ROOT / ".github/workflows/release-typescript.yml").read_text(encoding="utf-8")
        self.assertIn("Verify packed tarball", workflow)
        self.assertIn("scripts.release.typescript_artifact_consumer", workflow)
        self.assertIn("--expected-version", workflow)
        self.assertIn("rm -rf build", workflow)


@unittest.skipUnless(os.environ.get("PRAXO_TS_TARBALL"), "set PRAXO_TS_TARBALL for real tarball acceptance")
class TypeScriptArtifactRegressionTests(unittest.TestCase):
    def test_actual_tarball_and_optional_baseline(self):
        args = [os.environ["PRAXO_TS_TARBALL"]]
        if os.environ.get("PRAXO_TS_BASELINE_TARBALL"):
            args += ["--baseline-tarball", os.environ["PRAXO_TS_BASELINE_TARBALL"]]
        consumer.main(args)

    def test_actual_tarball_missing_runtime_file_is_rejected(self):
        source = Path(os.environ["PRAXO_TS_TARBALL"]).resolve(strict=True)
        omitted = "package/dist/index.js"
        with tempfile.TemporaryDirectory() as directory:
            broken = Path(directory) / "broken.tgz"
            with tarfile.open(source, "r:gz") as original, tarfile.open(broken, "w:gz") as archive:
                self.assertIn(omitted, original.getnames())
                for member in original.getmembers():
                    if member.name == omitted:
                        continue
                    data = original.extractfile(member) if member.isfile() else None
                    archive.addfile(member, data)
            with patch.object(consumer.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, "missing required files"):
                    consumer.main([str(broken)])
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
