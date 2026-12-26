"""Run Haskell SPEC 0.4.0 suites locally without creating any .exe (runghc -fghci)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
RUNNER_TEMPLATE = r'''{-# LANGUAGE CPP #-}
module Main (main) where
import qualified Spec04Governance
import qualified Spec04Configuration
import qualified Spec04Lifecycle
import qualified Spec04Delegation
import qualified Spec04DelegationAgent
import Spec04Support (spec04ModuleOrigin, spec04SpecRoot)

main :: IO ()
main = do
  root <- spec04SpecRoot
  putStrLn ("SPEC04 Haskell module=" ++ spec04ModuleOrigin ++ " specRoot=" ++ root)
  Spec04Governance.runSpec04Governance
  Spec04Configuration.runSpec04Configuration
  Spec04Lifecycle.runSpec04Lifecycle
  Spec04Delegation.runSpec04Delegation
  Spec04DelegationAgent.runSpec04DelegationAgent
  putStrLn "SPEC04-HASKELL-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 config lifecycle/strictness tests=8 legacy-isolation=1 token=spec04-haskell-all-suites-passed"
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


def clean_env(runghc: str) -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PATH"] = str(Path(runghc).parent) + os.pathsep + env.get("PATH", "")
    return env


def main() -> int:
    runghc = find_runghc()
    env = clean_env(runghc)
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-haskell-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        script = temp / "Main.hs"
        script.write_text(RUNNER_TEMPLATE, encoding="utf-8")
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        proc = subprocess.run([runghc, "-fghci", "-isrc", "-itests", str(script)],
                              cwd=str(PACKAGE), env=env, stdin=subprocess.DEVNULL,
                              timeout=420, capture_output=True, text=True, errors="replace")
        sys.stdout.write(proc.stdout)
        if proc.returncode != 0:
            sys.stderr.write(proc.stderr)
            raise RuntimeError(f"Haskell spec04 local run failed rc={proc.returncode}")
        for marker in ("SPEC04-HASKELL-PASS", "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
                       "config lifecycle/strictness tests=8", "legacy-isolation=1",
                       "token=spec04-haskell-all-suites-passed"):
            if marker not in proc.stdout:
                raise RuntimeError(f"missing marker {marker!r}")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("Haskell spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
