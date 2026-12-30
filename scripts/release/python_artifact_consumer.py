import argparse
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import tomllib
import venv
import zipfile


ROOT = Path(__file__).resolve().parents[2]
REQUIRED_FILES = (
    "praxo/__init__.py", "praxo/agent.py", "praxo/classify.py",
    "praxo/plugin_process.py", "praxo/_policy_decision.py",
    "praxo/_delegation_lifecycle.py", "praxo/correlation.py",
)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Test a Python wheel outside the checkout")
    parser.add_argument("wheel", type=Path)
    parser.add_argument("--baseline-wheel", type=Path)
    parser.add_argument("--spec-root", type=Path)
    args = parser.parse_args(argv)
    wheel = args.wheel.resolve(strict=True)
    baseline = args.baseline_wheel.resolve(strict=True) if args.baseline_wheel else None
    if baseline and baseline.read_bytes() == wheel.read_bytes():
        raise ValueError("Python upgrade requires distinct baseline and candidate artifacts")
    with zipfile.ZipFile(wheel) as archive:
        missing = [name for name in REQUIRED_FILES if name not in archive.namelist()]
        if missing:
            raise ValueError("Python wheel missing required files: " + ", ".join(missing))
    env = {key: value for key, value in os.environ.items()
           if key not in {"PYTHONPATH", "PYTHONHOME"} and not key.startswith("PIP_")}
    env["PIP_CONFIG_FILE"] = os.devnull
    env["PRAXO_EXPECTED_VERSION"] = tomllib.loads(
        (ROOT / "language/python/pyproject.toml").read_text(encoding="utf-8")
    )["project"]["version"]
    env["PRAXO_EXPECTED_SPEC"] = (ROOT / "spec/SPEC_VERSION").read_text(encoding="utf-8").strip()
    with tempfile.TemporaryDirectory(prefix="praxo-wheel-consumer-") as directory:
        root = Path(directory)
        environment = root / "env"
        venv.create(environment, with_pip=True)
        python = environment / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
        smoke = root / "installed_smoke.py"
        shutil.copyfile(ROOT / "language/python/tests/installed_smoke.py", smoke)
        shutil.copyfile(ROOT / "language/python/examples/consumer/starter.py", root / "starter.py")

        def run(*command):
            subprocess.run([str(python), "-I", *command], cwd=root, env=env,
                           stdin=subprocess.DEVNULL, check=True, timeout=120)

        for artifact in ([baseline, wheel] if baseline else [wheel]):
            installed = root / artifact.name
            shutil.copyfile(artifact, installed)
            run("-m", "pip", "install", "--quiet", "--disable-pip-version-check",
                "--no-deps", "--no-index", "--force-reinstall", str(installed))
            run("starter.py")
        run(str(smoke))
        if args.spec_root:
            run("-c", "import sys; from pathlib import Path; "
                "from praxo.conformance import run_all; from praxo.parity import check_parity; "
                "root = Path(sys.argv[1]); failures = run_all(root) + check_parity(root); "
                "print('installed conformance/parity:', failures); "
                "raise SystemExit(bool(failures))", str(args.spec_root.resolve(strict=True)))
    print("validated wheel sha256=" + hashlib.sha256(wheel.read_bytes()).hexdigest())
    if baseline:
        print("unchanged starter upgrade passed; baseline sha256="
              + hashlib.sha256(baseline.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
