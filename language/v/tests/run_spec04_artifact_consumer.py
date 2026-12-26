"""Isolated staged-package consumer acceptance for V SPEC 0.4.0.

Default mode (GitHub CI): builds and executes a native V executable from the
staged canonical package. --no-exe / PRAXO_NO_EXE=1: builds a shared library and
runs through Python ctypes locally with zero executable creation.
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
sys.path.insert(0, str(REPO))
sys.path.insert(0, str(HERE))

from scripts.languages.split_package import payload, stage  # noqa: E402
import run_spec04_local_noexe as local  # noqa: E402

MARKERS = [
    "SPEC04-V-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "config lifecycle/strictness tests=5",
    "legacy-isolation=1",
    "token=spec04-v-all-suites-passed",
]


def build_and_run(v: str, installed: Path, temp: Path, env: dict[str, str],
                  mode: str, label: str, expect_pass: bool) -> None:
    case = temp / ("case-" + label)
    case.mkdir(parents=True)
    work = case / "work"
    work.mkdir()
    paths = ["@vlib|" + str(installed).replace("\\", "/"),
             "@vlib|" + str(installed / "tests").replace("\\", "/")]
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
    if mode == "no-exe":
        out = work / ("spec04_consumer.dll" if os.name == "nt" else "libspec04_consumer.so")
        cmd = [v, "-shared", "-enable-globals", "-gc", "none"]
        if os.name == "nt":
            cmd += ["-cc", "tcc"]
        cmd += ["-path", "|".join(paths), "-o", str(out),
                str(installed / "tests" / "spec04_noexe.v")]
        proc = subprocess.run(cmd, cwd=str(case), env=env, stdin=subprocess.DEVNULL,
                              timeout=420, capture_output=True, text=True, errors="replace")
        if proc.returncode != 0:
            combined = proc.stdout + "\n" + proc.stderr
            if expect_pass:
                raise RuntimeError(f"{label}: shared library build failed:\n{combined[-5000:]}")
            if not ("delegation" in combined.lower() or "contract04" in combined.lower()):
                raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-2500:]}")
            print(f"negative control [{label}] failed as expected at compile", flush=True)
            return
        if not expect_pass:
            raise RuntimeError(f"{label}: omitted module unexpectedly built")
        host = case / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "if os.name == 'nt' and os.path.isdir(sys.argv[2]):\n"
            "    os.add_dll_directory(sys.argv[2])\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "lib.praxo_v_spec04_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.praxo_v_spec04_run())\n",
            encoding="utf-8",
        )
        run = subprocess.run([sys.executable, "-u", str(host), str(out),
                              r"D:\dev\winlibs\mingw64\bin" if os.name == "nt" else ""],
                             cwd=str(case), env=run_env, stdin=subprocess.DEVNULL,
                             timeout=300, capture_output=True, text=True, errors="replace")
    else:
        entry = case / "consumer.v"
        entry.write_text("module main\nimport spec04suite\nfn main() {\n\tspec04suite.run_all04()\n}\n",
                         encoding="utf-8")
        out = work / ("spec04_consumer.exe" if os.name == "nt" else "spec04_consumer")
        cmd = [v, "-gc", "none", "-path", "|".join(paths), "-o", str(out), str(entry)]
        proc = subprocess.run(cmd, cwd=str(case), env=env, stdin=subprocess.DEVNULL,
                              timeout=420, capture_output=True, text=True, errors="replace")
        if proc.returncode != 0:
            combined = proc.stdout + "\n" + proc.stderr
            if expect_pass:
                raise RuntimeError(f"{label}: native build failed:\n{combined[-5000:]}")
            if not ("delegation" in combined.lower() or "contract04" in combined.lower()):
                raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-2500:]}")
            print(f"negative control [{label}] failed as expected at compile", flush=True)
            return
        if not expect_pass:
            raise RuntimeError(f"{label}: omitted module unexpectedly built")
        run = subprocess.run([str(out)], cwd=str(case), env=run_env,
                             stdin=subprocess.DEVNULL, timeout=300,
                             capture_output=True, text=True, errors="replace")
    combined = run.stdout + "\n" + run.stderr
    if run.returncode != 0:
        raise RuntimeError(f"{label}: consumer failed rc={run.returncode}:\n{combined[-5000:]}")
    for marker in MARKERS:
        if marker not in run.stdout:
            raise RuntimeError(f"{label}: output missing {marker!r}:\n{run.stdout[-3000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    lines = [line for line in run.stdout.splitlines() if "SPEC04 V module=" in line]
    if not lines or installed_norm not in lines[0].replace("\\", "/").lower():
        raise RuntimeError(f"{label}: module origin is not staged package: {lines}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in run.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    print(f"artifact consumer [{label}] passed: origin={lines[0].strip()}", flush=True)


def main() -> int:
    mode = "no-exe" if ("--no-exe" in sys.argv or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    v = local.find_v()
    env = local.clean_env(v)
    version, files, _ = payload("v")
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if version != "0.21.0":
        raise RuntimeError("unexpected V VERSION")
    if files["VERSION"].decode("utf-8").strip() != version:
        raise RuntimeError("staged VERSION mismatch")
    if f"version: '{version}'" not in files["v.mod"].decode("utf-8"):
        raise RuntimeError("staged v.mod version mismatch")
    required = [
        "praxo/contract04_config.v",
        "praxo/contract04_delegation.v",
        "praxo/contract04_meta.v",
        "praxo/agent.v",
        "tests/spec04_noexe.v",
        "tests/spec04suite/spec04suite.v",
        "v.mod",
        "VERSION",
        "spec/contract-0.4.0/governance.json",
        "spec/contract-0.4.0/configuration.json",
        "spec/contract-0.4.0/config-manifest.json",
        "spec/contract-0.4.0/delegation.json",
        "spec/portable-config/fixtures/manifest.json",
    ]
    for rel in required:
        if rel not in files:
            raise RuntimeError(f"canonical staged package missing {rel}")
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-v-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        stage(installed, files)
        build_and_run(v, installed, temp, env, mode, "baseline", True)
        delegation = installed / "praxo" / "contract04_delegation.v"
        saved = delegation.with_suffix(".v.omitted")
        delegation.rename(saved)
        try:
            build_and_run(v, installed, temp, env, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        build_and_run(v, installed, temp, env, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(f"SPEC04 V artifact consumer passed: governance=11 manifest=40 "
              f"scenarios=8 traces=17 realAgent=11 mode={mode} omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
