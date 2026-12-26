"""Isolated packaged-artifact consumer acceptance for Nim SPEC 0.4.0.

Default mode (GitHub CI): compiles and executes a native consumer executable.
--no-exe / PRAXO_NO_EXE=1: compiles a shared library and runs via ctypes locally,
asserting that no .exe is created on the workstation.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
sys.path.insert(0, str(REPO))
WINLIBS = Path(r"D:\dev\winlibs\mingw64\bin")

from scripts.languages.split_package import payload, stage  # noqa: E402

MARKERS = [
    "SPEC04-NIM-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "manifest allow/deny runs=6 legacy-isolation=1",
    "config lifecycle/strictness tests=8",
    "delegation traces=17 steps=46",
    "delegation root/reservation edges=17",
    "real Agent tests=12",
    "token=spec04-nim-all-suites-passed",
]


def find_nim() -> str:
    candidates = [
        os.environ.get("NIM"),
        shutil.which("nim"),
        shutil.which("nimtool"),
        r"D:\dev\nim-2.2.12_x64\nim-2.2.12\bin\nimtool.exe",
    ]
    seen: set[str] = set()
    for candidate in candidates:
        if not candidate:
            continue
        path = Path(candidate)
        if str(path).lower() in seen:
            continue
        seen.add(str(path).lower())
        if not path.is_file():
            continue
        if path.name.lower() == "nim.exe":
            tool = path.with_name("nimtool.exe")
            if tool.is_file():
                return str(tool)
            continue
        return str(path)
    raise RuntimeError("Nim compiler not found; set NIM or put nim on PATH")


def nim_lib_dir(nim: str) -> Path | None:
    candidates = [Path(nim).parent.parent / "lib"]
    env_lib = os.environ.get("PRAXO_NIM_LIB")
    if env_lib:
        candidates.insert(0, Path(env_lib))
    for candidate in candidates:
        if candidate.is_dir():
            return candidate
    return None


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    if os.name == "nt" and WINLIBS.is_dir():
        env["PATH"] = str(WINLIBS) + ";" + env.get("PATH", "")
    return env


def compiler_base(nim: str, installed: Path) -> list[str]:
    cmd = [
        nim,
        "c",
        "--mm:atomicArc",
        "--hints:off",
        "--path:" + str(installed / "src"),
        "--path:" + str(installed / "tests"),
    ]
    lib_dir = nim_lib_dir(nim)
    if lib_dir is not None:
        cmd.append("--path:" + str(lib_dir))
    if os.name == "nt":
        gcc = WINLIBS / "gcc.exe"
        if gcc.is_file():
            cmd.append("--gcc.exe:" + str(gcc))
            cmd.append("--gcc.linkerexe:" + str(gcc))
        cmd.append("--passL:-static")
    return cmd


def build_consumer(nim: str, installed: Path, consumer_dir: Path, work: Path,
                   mode: str) -> tuple[subprocess.CompletedProcess[str], Path]:
    work.mkdir(parents=True, exist_ok=True)
    if mode == "no-exe":
        out = work / ("consumer.dll" if os.name == "nt" else "libconsumer.so")
        cmd = compiler_base(nim, installed) + [
            "--app:lib", "-d:praxo_consumer_lib",
            "--nimcache:" + str(work / "nimcache"),
            "-o:" + str(out), str(consumer_dir / "consumer.nim"),
        ]
    else:
        out = work / ("consumer.exe" if os.name == "nt" else "consumer")
        cmd = compiler_base(nim, installed) + [
            "--nimcache:" + str(work / "nimcache"),
            "-o:" + str(out), str(consumer_dir / "consumer.nim"),
        ]
    proc = subprocess.run(cmd, cwd=str(consumer_dir), stdin=subprocess.DEVNULL,
                          timeout=300, capture_output=True, text=True, errors="replace")
    return proc, out


def run_case(nim: str, installed: Path, consumer_dir: Path, temp: Path,
             env: dict[str, str], mode: str, label: str, expect_pass: bool) -> None:
    work = temp / ("work-" + label)
    run_cwd = temp / ("run-" + label)
    run_cwd.mkdir(parents=True, exist_ok=True)
    proc, out = build_consumer(nim, installed, consumer_dir, work, mode)
    if proc.returncode != 0:
        if expect_pass:
            sys.stderr.write(proc.stdout[-3000:] + "\n" + proc.stderr[-3000:])
            raise RuntimeError(f"{label}: consumer build failed rc={proc.returncode}")
        combined = proc.stdout + "\n" + proc.stderr
        lowered = combined.lower()
        if not ("delegation" in lowered or "contract04" in lowered or
                "cannot open file" in lowered):
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n"
                               f"{combined[-2000:]}")
        print(f"negative control [{label}] failed as expected at compile", flush=True)
        return
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly built")
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
    if mode == "no-exe":
        if os.name == "nt" and list(temp.rglob("*.exe")):
            raise RuntimeError("unexpected .exe created before consumer run")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "if os.name == 'nt' and os.path.isdir(sys.argv[2]):\n"
            "    os.add_dll_directory(sys.argv[2])\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "lib.nim_consumer_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.nim_consumer_run())\n",
            encoding="utf-8",
        )
        r = subprocess.run([sys.executable, "-u", str(host), str(out),
                            str(WINLIBS if os.name == "nt" else "")],
                           cwd=str(run_cwd), env=run_env, stdin=subprocess.DEVNULL,
                           timeout=300, capture_output=True, text=True, errors="replace")
    else:
        r = subprocess.run([str(out)], cwd=str(run_cwd), env=run_env,
                           stdin=subprocess.DEVNULL, timeout=300,
                           capture_output=True, text=True, errors="replace")
    combined = r.stdout + "\n" + r.stderr
    if r.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={r.returncode}:\n"
                           f"{combined[-4000:]}")
    for marker in MARKERS:
        if marker not in r.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n"
                               f"{r.stdout[-3000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    module_lines = [line for line in r.stdout.splitlines()
                    if "SPEC04 Nim module=" in line]
    if not module_lines or installed_norm not in module_lines[0].replace("\\", "/").lower():
        raise RuntimeError(f"{label}: module origin is not staged package: {module_lines}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in r.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    print(f"artifact consumer [{label}] passed: origin={module_lines[0].strip()}", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true")
    args = parser.parse_args()
    mode = "no-exe" if (args.no_exe or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    nim = find_nim()
    version, files, _ = payload("nim")
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if version != "0.21.0":
        raise RuntimeError("unexpected Nim VERSION")
    required_files = [
        "src/praxo/contract04/delegation.nim",
        "src/praxo/contract04/delegation_agent.nim",
        "src/praxo/contract04/config_assembly.nim",
        "src/praxo/version.nim",
        "tests/spec04_run.nim",
        "tests/spec04_support.nim",
        "praxo_core.nimble",
        "VERSION",
        "spec/contract-0.4.0/governance.json",
        "spec/contract-0.4.0/configuration.json",
        "spec/contract-0.4.0/config-manifest.json",
        "spec/contract-0.4.0/delegation.json",
        "spec/portable-config/fixtures/manifest.json",
    ]
    for rel in required_files:
        if rel not in files:
            raise RuntimeError(f"canonical staged package missing {rel}")
    if files["VERSION"].decode("utf-8").strip() != "0.21.0":
        raise RuntimeError("staged package VERSION mismatch")
    if b'version = "0.21.0"' not in files["praxo_core.nimble"]:
        raise RuntimeError("staged package nimble version mismatch")
    env = clean_env()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-nim-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        stage(installed, files)
        consumer_dir = temp / "consumer"
        consumer_dir.mkdir()
        (consumer_dir / "consumer.nim").write_text(
            "import spec04_run\n\n"
            "proc nim_consumer_run(): c_int {.cdecl, exportc, dynlib.} =\n"
            "  return praxo_nim_spec04_run()\n\n"
            "when not defined(praxo_consumer_lib):\n"
            "  quit(int(praxo_nim_spec04_run()))\n",
            encoding="utf-8",
        )
        run_case(nim, installed, consumer_dir, temp, env, mode, "baseline", True)
        delegation = installed / "src" / "praxo" / "contract04" / "delegation.nim"
        saved = delegation.with_suffix(".nim.omitted")
        delegation.rename(saved)
        try:
            run_case(nim, installed, consumer_dir, temp, env, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        run_case(nim, installed, consumer_dir, temp, env, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(f"SPEC04 Nim artifact consumer passed: governance=11 manifest=40 scenarios=8 "
              f"traces=17 realAgent=12 mode={mode} omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
