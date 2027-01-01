"""Run Haskell SPEC 0.5.0 correlation suites locally without creating any .exe."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
RUNNER_TEMPLATE = r'''module Main (main) where
import Spec05Correlation (runSpec05Correlation)

main :: IO ()
main = runSpec05Correlation
'''


def find_runghc() -> str:
    candidates = [
        os.environ.get("RUNGHC"),
        shutil.which("runghc"),
        r"D:\dev\ghc-9.12.2-x86_64-unknown-mingw32\bin\runghc.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("runghc not found; set RUNGHC or put runghc on PATH")


def main() -> int:
    runghc = find_runghc()
    env = os.environ.copy()
    env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-haskell-spec05-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        script = temp / "Main.hs"
        script.write_text(RUNNER_TEMPLATE, encoding="utf-8")
        proc = subprocess.run(
            [runghc, "-fghci", "-isrc", "-itests", str(script)],
            cwd=str(PACKAGE), env=env, stdin=subprocess.DEVNULL,
            timeout=300, capture_output=True, text=True, errors="replace")
        sys.stdout.write(proc.stdout)
        if proc.returncode != 0:
            sys.stderr.write(proc.stderr)
            raise RuntimeError(f"Haskell spec05 local run failed rc={proc.returncode}")
        for marker in ("SPEC05-HASKELL-PASS", "vectors=56", "cor=24"):
            if marker not in proc.stdout:
                raise RuntimeError(f"missing marker {marker!r}:\n{proc.stdout[-3000:]}")
        if os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("Haskell spec05 local no-exe passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
