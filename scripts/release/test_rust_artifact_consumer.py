import io
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch

from scripts.release import rust_artifact_consumer as consumer


class RustArtifactConsumerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def crate(self, name="candidate.crate", version="0.15.0", omitted=None,
              package_name="praxo-core", license_name="MIT"):
        target = self.root / name
        root = f"{package_name}-{version}"
        with tarfile.open(target, "w:gz") as archive:
            for entry in consumer.REQUIRED_FILES:
                if entry == omitted:
                    continue
                payload = (
                    (
                        "[package]\n"
                        f'name = "{package_name}"\n'
                        f'version = "{version}"\n'
                        f'license = "{license_name}"\n'
                    ).encode()
                    if entry == "Cargo.toml"
                    else entry.encode()
                )
                info = tarfile.TarInfo(f"{root}/{entry}")
                info.size = len(payload)
                archive.addfile(info, io.BytesIO(payload))
        return target

    def test_required_files_are_checked_before_cargo(self):
        for omitted in consumer.REQUIRED_FILES:
            message = "Cargo.toml" if omitted == "Cargo.toml" else "missing required files"
            with self.subTest(omitted=omitted), patch.object(consumer.subprocess, "run") as run:
                with self.assertRaisesRegex(ValueError, message):
                    consumer.main([str(self.crate(omitted=omitted))])
                run.assert_not_called()

    def test_identity_version_and_license_are_checked(self):
        for kwargs, message in (
            ({"version": "0.14.1"}, "version does not match"),
            ({"package_name": "other"}, "unexpected package name"),
            ({"license_name": "Apache-2.0"}, "MIT license"),
        ):
            with self.subTest(**kwargs):
                with self.assertRaisesRegex(ValueError, message):
                    consumer.main([str(self.crate(**kwargs)), "--expected-version", "0.15.0"])

    def test_isolated_offline_runs_and_upgrade_use_closed_stdin(self):
        candidate = self.crate()
        baseline = self.crate("baseline.crate", version="0.14.1")
        calls = []

        def run(command, **kwargs):
            calls.append((command, kwargs))
            self.assertEqual(kwargs["stdin"], subprocess.DEVNULL)
            self.assertEqual(kwargs["timeout"], 300)
            self.assertNotEqual(Path(kwargs["cwd"]).resolve(), consumer.ROOT)
            self.assertIn("--offline", command)
            self.assertEqual(kwargs["env"]["CARGO_TERM_COLOR"], "never")
            self.assertIn("CARGO_TARGET_DIR", kwargs["env"])
            stdout = (
                "config: assembled; legacy rejected\n"
                "delegation: scope-denied; child completed; usage=1/2/1\n"
                "rust artifact consumer passed\n"
                "allow: recorded; effects=1\n"
                "deny: policy rejected; effects=0\n"
            )
            return subprocess.CompletedProcess(command, 0, stdout, "")

        with patch.object(consumer.subprocess, "run", side_effect=run):
            consumer.main([str(candidate), "--expected-version", "0.15.0",
                           "--expected-spec", "0.3.0", "--baseline-crate", str(baseline),
                           "--offline"])

        governed = next(kwargs for _command, kwargs in calls if kwargs["env"].get("PRAXO_EXPECTED_SPEC"))
        self.assertEqual(governed["env"]["PRAXO_EXPECTED_VERSION"], "0.15.0")
        self.assertEqual(governed["env"]["PRAXO_EXPECTED_SPEC"], "0.3.0")
        self.assertEqual(len(calls), 3)

    def test_failure_and_identical_baseline_fail(self):
        candidate = self.crate()
        with patch.object(consumer.subprocess, "run",
                          side_effect=subprocess.CalledProcessError(1, "cargo")):
            with self.assertRaises(subprocess.CalledProcessError):
                consumer.main([str(candidate)])
        with self.assertRaisesRegex(ValueError, "distinct baseline"):
            consumer.main([str(candidate), "--baseline-crate", str(candidate)])

    def test_workflow_runs_the_isolated_consumer(self):
        workflow = (consumer.ROOT / ".github/workflows/release-rust.yml").read_text(encoding="utf-8")
        self.assertIn("Verify packaged crate", workflow)
        self.assertIn("scripts.release.rust_artifact_consumer", workflow)
        self.assertIn("--expected-version", workflow)


@unittest.skipUnless(os.environ.get("PRAXO_RUST_CRATE"), "set PRAXO_RUST_CRATE for real crate acceptance")
class RustArtifactRegressionTests(unittest.TestCase):
    def test_actual_crate_and_optional_baseline(self):
        args = [os.environ["PRAXO_RUST_CRATE"]]
        if os.environ.get("PRAXO_RUST_BASELINE_CRATE"):
            args += ["--baseline-crate", os.environ["PRAXO_RUST_BASELINE_CRATE"]]
        if os.environ.get("PRAXO_RUST_EXPECTED_VERSION"):
            args += ["--expected-version", os.environ["PRAXO_RUST_EXPECTED_VERSION"]]
        consumer.main(args)


if __name__ == "__main__":
    unittest.main()
