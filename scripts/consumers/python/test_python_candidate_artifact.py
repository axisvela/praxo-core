import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[3]
SPEC04 = ROOT / "spec" / "proposals" / "0.4.0"
PORTABLE = ROOT / "spec" / "proposals" / "portable-config"
CONSUMER_SCRIPT = Path(__file__).resolve().with_name("candidate_artifact_consumer.py")


def _clean_env(python: Path, work: Path) -> dict:
    env = {
        "PATH": os.pathsep.join([str(python.parent), r"C:\Windows\System32"] if os.name == "nt" else [str(python.parent), "/usr/bin", "/bin"]),
        "TEMP": str(work),
        "TMP": str(work),
    }
    if os.name == "nt":
        env["SystemRoot"] = os.environ.get("SystemRoot", r"C:\Windows")
    return env


class PythonCandidateArtifactTests(unittest.TestCase):
    def test_wheel_installs_isolated_and_fails_closed_when_candidate_files_omitted(self):
        temp_root = r"D:\Users\hanhw1\AppData\Local\Temp\opencode" if os.name == "nt" and Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode").is_dir() else None
        with tempfile.TemporaryDirectory(prefix="praxo-py-candidate-artifact-", dir=temp_root) as directory:
            work = Path(directory)
            pkg_src = work / "pkg-src"
            pkg_src.mkdir()
            source_pkg = ROOT / "language" / "python"
            shutil.copytree(source_pkg / "praxo", pkg_src / "praxo", ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
            for name in ("pyproject.toml", "README.md"):
                shutil.copy2(source_pkg / name, pkg_src / name)
            if (source_pkg / "LICENSE").is_file():
                shutil.copy2(source_pkg / "LICENSE", pkg_src / "LICENSE")

            wheel_dir = work / "dist"
            build = subprocess.run(
                [sys.executable, "-m", "pip", "wheel", "--no-deps", "--no-build-isolation",
                 "--disable-pip-version-check", "--wheel-dir", str(wheel_dir), str(pkg_src)],
                cwd=str(work), capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL,
            )
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            wheels = list(wheel_dir.glob("*.whl"))
            self.assertEqual(len(wheels), 1, wheels)

            def install(name):
                venv = work / name
                subprocess.run([sys.executable, "-m", "venv", str(venv)], check=True, timeout=120, stdin=subprocess.DEVNULL)
                python = venv / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
                subprocess.run([str(python), "-m", "pip", "install", "--no-index", "--no-deps",
                                "--disable-pip-version-check", str(wheels[0])],
                               check=True, capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
                return python

            python = install("venv-good")
            consumer = work / "consumer"
            consumer.mkdir()
            for name in ("delegation.json", "configuration.json", "config-manifest.json"):
                shutil.copy2(SPEC04 / name, consumer / name)
            shutil.copy2(ROOT / "spec/proposals/governance/v1.json", consumer / "governance-v1.json")
            shutil.copy2(PORTABLE / "example.catalog-read.json", consumer / "example.catalog-read.json")
            shutil.copytree(PORTABLE, consumer / "portable-fixtures", ignore=shutil.ignore_patterns("*.py", "__pycache__"))

            positive = subprocess.run(
                [str(python), str(CONSUMER_SCRIPT)], cwd=str(consumer), env=_clean_env(python, work),
                capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL,
            )
            self.assertEqual(positive.returncode, 0, positive.stdout + positive.stderr)
            self.assertIn("python-candidate-artifact-ok", positive.stdout)

            python_md = install("venv-missing-delegation")
            candidates = list(work.rglob("_delegation_candidate.py"))
            self.assertTrue(candidates)
            for target in candidates:
                target.unlink()
                for pyc in target.parent.glob("__pycache__/_delegation_candidate*.pyc"):
                    pyc.unlink()
            result = subprocess.run(
                [str(python_md), "-c", "import praxo._delegation_candidate"],
                cwd=str(consumer), env=_clean_env(python_md, work), capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("ModuleNotFoundError", result.stderr)

            python_host = install("venv-missing-host")
            host_files = list(work.rglob("venv-missing-host/**/_candidate_host.py"))
            self.assertEqual(len(host_files), 1, host_files)
            host_files[0].unlink()
            for pyc in host_files[0].parent.glob("__pycache__/_candidate_host*.pyc"):
                pyc.unlink()
            host_missing = subprocess.run(
                [str(python_host), "-c", (
                    "import importlib\n"
                    "try:\n"
                    "    importlib.import_module('praxo._candidate_host')\n"
                    "except ModuleNotFoundError:\n"
                    "    print('host-omission-fail-closed-ok')\n"
                    "else:\n"
                    "    raise SystemExit(3)\n"
                )],
                cwd=str(consumer), env=_clean_env(python_host, work), capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL,
            )
            self.assertEqual(host_missing.returncode, 0, host_missing.stdout + host_missing.stderr)
            self.assertIn("host-omission-fail-closed-ok", host_missing.stdout)

            python_mr = install("venv-missing-resources")
            res_files = list(work.rglob("venv-missing-resources/**/_candidate_resources.py"))
            self.assertEqual(len(res_files), 1, res_files)
            res_files[0].unlink()
            for pyc in res_files[0].parent.glob("__pycache__/_candidate_resources*.pyc"):
                pyc.unlink()
            fallback_script = (
                "import json, sys; "
                "from praxo.portable_config import load_with_report, Bindings, PortableConfigError; "
                "doc = json.loads(open('example.catalog-read.json', encoding='utf-8').read()); "
                "doc['contractVersion'] = '0.4.0'; "
                "rejected = False\n"
                "try:\n"
                "    load_with_report(json.dumps(doc), bindings=Bindings(model=lambda a, n: None, tool=lambda n, b: None))\n"
                "except PortableConfigError:\n"
                "    rejected = True\n"
                "assert rejected, 'legacy loader accepted 0.4.0'\n"
                "try:\n"
                "    import praxo._portable_candidate\n"
                "except ModuleNotFoundError:\n"
                "    print('omission-fail-closed-ok')\n"
                "    sys.exit(0)\n"
                "sys.exit(2)\n"
            )
            missing_res = subprocess.run(
                [str(python_mr), "-c", fallback_script],
                cwd=str(consumer), env=_clean_env(python_mr, work), capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL,
            )
            self.assertEqual(missing_res.returncode, 0, missing_res.stdout + missing_res.stderr)
            self.assertIn("omission-fail-closed-ok", missing_res.stdout)


if __name__ == "__main__":
    unittest.main()
