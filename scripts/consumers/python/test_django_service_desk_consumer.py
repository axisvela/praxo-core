from pathlib import Path
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import venv


ROOT = Path(__file__).resolve().parents[3]
FIXTURE = Path(__file__).resolve().parent / "service_desk"


class DjangoServiceDeskConsumerTests(unittest.TestCase):
    def test_published_packages_review_and_deny_without_effects(self):
        env = {
            key: value for key, value in os.environ.items()
            if key not in {"PYTHONPATH", "PYTHONHOME"} and not key.startswith("PIP_")
        }
        env["PIP_CONFIG_FILE"] = os.devnull
        with tempfile.TemporaryDirectory(prefix="praxo-django-desk-") as directory:
            app = Path(directory)
            for name in ("service_desk.py", "requirements.txt"):
                shutil.copy2(FIXTURE / name, app)
            environment = app / ".venv"
            venv.create(environment, with_pip=True)
            python = environment / ("Scripts/python.exe" if sys.platform == "win32" else "bin/python")
            commands = [
                ["-m", "pip", "install", "--disable-pip-version-check", "--only-binary=:all:",
                 "--index-url", "https://pypi.org/simple", "-r", "requirements.txt"],
                ["-m", "pip", "check"],
                ["service_desk.py"],
            ]
            for args in commands:
                result = subprocess.run(
                    [str(python), "-I", *args], cwd=app, env=env,
                    capture_output=True, text=True, timeout=300,
                )
                self.assertEqual(result.returncode, 0, str(args) + "\n" + result.stdout + result.stderr)
                if args == ["service_desk.py"]:
                    lines = [line.strip() for line in result.stdout.splitlines()
                             if line.strip().startswith(("allow:", "deny:"))]
                    self.assertEqual(lines[-2:], [
                        "allow: draft=review_only; state=approved; effects=0",
                        "deny: policy rejected; effects=0",
                    ])


if __name__ == "__main__":
    unittest.main()
