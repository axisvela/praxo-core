from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent.parent


def environment() -> dict[str, str]:
    env = os.environ.copy()
    portable = [r"D:\dev\Elixir\bin", r"D:\dev\Erlang OTP\bin"]
    env["PATH"] = os.pathsep.join([p for p in portable if Path(p).is_dir()] + [env["PATH"]])
    return env


def run(command: list[str], cwd: Path, env: dict[str, str] | None = None) -> str:
    result = subprocess.run(
        command, cwd=cwd, env=env or environment(), stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
        encoding="utf-8", errors="replace", timeout=240,
    )
    if result.returncode:
        print(result.stdout)
        raise RuntimeError(f"exit {result.returncode}: {command[0]}")
    return result.stdout


def executable(name: str) -> str:
    found = shutil.which(name, path=environment()["PATH"])
    if not found:
        raise RuntimeError(f"missing tool: {name}")
    return found


def compile_library(root: Path, beams: Path) -> None:
    beams.mkdir(parents=True, exist_ok=True)
    sources = [str(path) for path in sorted((root / "lib").rglob("*.ex"))]
    output = run([executable("elixirc"), "-o", str(beams), *sources], root)
    if "Compilation error" in output:
        raise RuntimeError(output)


def main() -> int:
    beams = ROOT / "build" / "spec04-ebin"
    compile_library(ROOT, beams)
    for script in ["tests/run_tests.exs", "conformance/run.exs", "tests/run_spec04.exs"]:
        print(run([executable("elixir"), "-pa", str(beams), str(ROOT / script)], REPO), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
