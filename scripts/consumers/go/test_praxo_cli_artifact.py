from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
PROPOSAL = ROOT / "spec/proposals/portable-config"


class GoCLIArtifactTests(unittest.TestCase):
    def test_isolated_binary_config_validate_and_check(self):
        env = {
            key: value
            for key, value in os.environ.items()
            if key not in {"PYTHONPATH", "PYTHONHOME"}
        }
        env["GOWORK"] = "off"
        go = shutil.which("go") or r"D:\dev\Go\bin\go.exe"
        with tempfile.TemporaryDirectory(prefix="praxo-go-cli-artifact-") as directory:
            app = Path(directory)
            binary = app / ("praxo.exe" if os.name == "nt" else "praxo")
            build = subprocess.run(
                [go, "build", "-o", str(binary), "./cmd/praxo"],
                cwd=ROOT / "language/go", env=env,
                capture_output=True, text=True, timeout=300,
            )
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            self.assertTrue(binary.is_file())
            digest = hashlib.sha256(binary.read_bytes()).hexdigest()
            shutil.copy2(PROPOSAL / "example.catalog-read.json", app / "valid.json")
            shutil.copy2(PROPOSAL / "invalid/null-field.json", app / "invalid.json")
            shutil.copy2(PROPOSAL / "valid/with-extensions.json", app / "extensions.json")

            def run(*args):
                return subprocess.run(
                    [str(binary), *args], cwd=app, env=env,
                    capture_output=True, text=True, timeout=60,
                )

            valid = run("config", "validate", "--file", "valid.json", "--json")
            self.assertEqual(valid.returncode, 0, valid.stdout + valid.stderr)
            self.assertTrue(json.loads(valid.stdout)["valid"])
            invalid = run("config", "validate", "--file", "invalid.json", "--json")
            self.assertEqual(invalid.returncode, 1, invalid.stdout + invalid.stderr)
            self.assertFalse(json.loads(invalid.stdout)["valid"])
            check = run("config", "check", "--file", "valid.json",
                        "--implementation", "go", "--json")
            self.assertEqual(check.returncode, 0, check.stdout + check.stderr)
            self.assertTrue(json.loads(check.stdout)["supported"])
            extension = run("config", "check", "--file", "extensions.json",
                            "--implementation", "go", "--json")
            self.assertEqual(extension.returncode, 1, extension.stdout + extension.stderr)
            self.assertIn("required extension", json.loads(extension.stdout)["reason"])
            unknown = run("config", "check", "--file", "valid.json",
                          "--implementation", "ruby", "--json")
            self.assertEqual(unknown.returncode, 1, unknown.stdout + unknown.stderr)
            self.assertIn("unknown implementation", json.loads(unknown.stdout)["reason"])
            print("praxo-cli-artifact sha256:", digest)


if __name__ == "__main__":
    unittest.main()
