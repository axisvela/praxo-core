"""Isolated staged-package consumer acceptance for Haskell SPEC 0.4.0.

Default mode (GitHub CI): builds and executes a native executable with ghc.
--no-exe / PRAXO_NO_EXE=1: runs through runghc -fghci locally, asserting no
executable is created.
"""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PACKAGE = HERE.parent
REPO = PACKAGE.parents[1]
sys.path.insert(0, str(HERE))
import run_spec04_local_noexe as local  # noqa: E402

MARKERS = [
    "SPEC04-HASKELL-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "config lifecycle/strictness tests=8",
    "legacy-isolation=1",
    "token=spec04-haskell-all-suites-passed",
]


def find_ghc(runghc: str) -> str:
    candidates = [
        os.environ.get("GHC"),
        shutil.which("ghc"),
        str(Path(runghc).with_name("ghc.exe" if os.name == "nt" else "ghc")),
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("ghc not found; set GHC or put ghc on PATH")


def stage_package(installed: Path) -> None:
    (installed / "src").mkdir(parents=True)
    for source in sorted((PACKAGE / "src").rglob("*.hs")):
        target = installed / "src" / source.relative_to(PACKAGE / "src")
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
    (installed / "tests").mkdir()
    for source in sorted((PACKAGE / "tests").glob("Spec04*.hs")):
        shutil.copy2(source, installed / "tests" / source.name)
    for name in ("VERSION", "LICENSE", "README.md", "CHANGELOG.md",
                 "praxo-core.cabal", "api-snapshot.py", "run-tests.py"):
        source = PACKAGE / name
        if source.is_file():
            shutil.copy2(source, installed / name)
    api = PACKAGE / "api" / "0.22.0.txt"
    if api.is_file():
        (installed / "api").mkdir()
        shutil.copy2(api, installed / "api" / api.name)
    for relative in ("spec/contract-0.4.0", "spec/portable-config"):
        target = installed / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(REPO / relative, target)
    (installed / "spec" / "SPEC_VERSION").write_bytes(
        (REPO / "spec" / "SPEC_VERSION").read_bytes())
    shutil.copy2(REPO / "spec" / "contract-versions.json",
                 installed / "spec" / "contract-versions.json")


def compile_and_run(ghc: str, runghc: str, installed: Path, temp: Path,
                    env: dict[str, str], mode: str, label: str,
                    expect_pass: bool) -> None:
    case = temp / ("case-" + label)
    case.mkdir(parents=True)
    entry = case / "Consumer.hs"
    entry.write_text(local.RUNNER_TEMPLATE, encoding="utf-8")
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
    common = ["-i" + str(installed / "src"), "-i" + str(installed / "tests")]
    if mode == "no-exe":
        proc = subprocess.run([runghc, "-fghci", *common, str(entry)],
                              cwd=str(case), env=run_env, stdin=subprocess.DEVNULL,
                              timeout=420, capture_output=True, text=True, errors="replace")
    else:
        work = case / "work"
        work.mkdir()
        out = work / ("consumer.exe" if os.name == "nt" else "consumer")
        build = subprocess.run([ghc, "--make", "-v0", "-outputdir", str(work),
                                *common, "-o", str(out), str(entry)],
                               cwd=str(case), env=run_env, stdin=subprocess.DEVNULL,
                               timeout=420, capture_output=True, text=True, errors="replace")
        if build.returncode != 0:
            combined = build.stdout + "\n" + build.stderr
            if expect_pass:
                raise RuntimeError(f"{label}: ghc build failed:\n{combined[-5000:]}")
            low = combined.lower()
            if not ("delegation" in low or "contract04" in low or "could not find module" in low):
                raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-2500:]}")
            print(f"negative control [{label}] failed as expected at compile", flush=True)
            return
        if not expect_pass:
            raise RuntimeError(f"{label}: omitted module unexpectedly built")
        proc = subprocess.run([str(out)], cwd=str(case), env=run_env,
                              stdin=subprocess.DEVNULL, timeout=300,
                              capture_output=True, text=True, errors="replace")
    if proc.returncode != 0:
        combined = proc.stdout + "\n" + proc.stderr
        if not expect_pass:
            low = combined.lower()
            if "delegation" in low or "contract04" in low or "could not find module" in low:
                print(f"negative control [{label}] failed as expected at compile", flush=True)
                return
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-2500:]}")
        raise RuntimeError(f"{label}: consumer failed rc={proc.returncode}:\n{combined[-5000:]}")
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly passed")
    for marker in MARKERS:
        if marker not in proc.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n{proc.stdout[-3000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    lines = [line for line in proc.stdout.splitlines() if "SPEC04 Haskell module=" in line]
    if not lines or installed_norm not in lines[0].replace("\\", "/").lower():
        raise RuntimeError(f"{label}: module origin is not staged package: {lines}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in proc.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    print(f"artifact consumer [{label}] passed: origin={lines[0].strip()}", flush=True)


def main() -> int:
    mode = "no-exe" if ("--no-exe" in sys.argv or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    runghc = local.find_runghc()
    ghc = find_ghc(runghc)
    env = local.clean_env(runghc)
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if version != "0.22.0":
        raise RuntimeError("unexpected Haskell VERSION")
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-haskell-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        installed.mkdir()
        stage_package(installed)
        required = [
            "src/Praxo/Contract04/Config.hs",
            "src/Praxo/Contract04/Delegation.hs",
            "src/Praxo/Contract04/DelegationAgent.hs",
            "tests/Spec04Support.hs",
            "tests/Spec04Governance.hs",
            "tests/Spec04Configuration.hs",
            "tests/Spec04Lifecycle.hs",
            "tests/Spec04Delegation.hs",
            "tests/Spec04DelegationAgent.hs",
            "VERSION",
            "praxo-core.cabal",
            "spec/contract-0.4.0/governance.json",
            "spec/contract-0.4.0/configuration.json",
            "spec/contract-0.4.0/config-manifest.json",
            "spec/contract-0.4.0/delegation.json",
            "spec/portable-config/fixtures/manifest.json",
            "spec/contract-versions.json",
        ]
        for rel in required:
            if not (installed / rel).is_file():
                raise RuntimeError(f"canonical staged package missing {rel}")
        if 'version: 0.22.0' not in (installed / "praxo-core.cabal").read_text(encoding="utf-8"):
            raise RuntimeError("staged cabal version mismatch")
        compile_and_run(ghc, runghc, installed, temp, env, mode, "baseline", True)
        delegation = installed / "src" / "Praxo" / "Contract04" / "Delegation.hs"
        saved = delegation.with_suffix(".hs.omitted")
        delegation.rename(saved)
        try:
            compile_and_run(ghc, runghc, installed, temp, env, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        compile_and_run(ghc, runghc, installed, temp, env, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(f"SPEC04 Haskell artifact consumer passed: governance=11 manifest=40 "
              f"scenarios=8 traces=17 realAgent=11 mode={mode} omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
