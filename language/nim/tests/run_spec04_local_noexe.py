"""Run Nim SPEC 0.4.0 native suites locally without creating any .exe (DLL + ctypes)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
WINLIBS = Path(r"D:\dev\winlibs\mingw64\bin")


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


def nim_lib_dir(nim: str) -> Path:
    exe = Path(nim)
    candidates = [exe.parent.parent / "lib"]
    env_lib = os.environ.get("PRAXO_NIM_LIB")
    if env_lib:
        candidates.insert(0, Path(env_lib))
    for candidate in candidates:
        if candidate.is_dir():
            return candidate
    raise RuntimeError("Nim standard library directory not found")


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


def base_command(nim: str, package: Path, temp: Path) -> list[str]:
    cmd = [
        nim,
        "c",
        "--mm:atomicArc",
        "--hints:off",
        "--nimcache:" + str(temp / "nimcache"),
        "--path:" + str(nim_lib_dir(nim)),
        "--path:" + str(package / "src"),
        "--path:" + str(package / "tests"),
    ]
    if os.name == "nt":
        gcc = WINLIBS / "gcc.exe"
        if gcc.is_file():
            cmd.append("--gcc.exe:" + str(gcc))
            cmd.append("--gcc.linkerexe:" + str(gcc))
        cmd.append("--passL:-static")
    return cmd


def run_library(cmd: list[str], cwd: Path, env: dict[str, str]) -> None:
    build = subprocess.run(cmd, cwd=str(cwd), env=env, stdin=subprocess.DEVNULL,
                           timeout=300, capture_output=True, text=True, errors="replace")
    if build.returncode != 0:
        sys.stderr.write(build.stdout[-3000:] + "\n" + build.stderr[-3000:])
        raise RuntimeError("Nim spec04 DLL build failed")


def main() -> int:
    nim = find_nim()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-nim-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        dll = temp / ("spec04.dll" if os.name == "nt" else "libspec04.so")
        cmd = base_command(nim, PACKAGE, temp) + [
            "--app:lib", "-o:" + str(dll),
            str(PACKAGE / "tests" / "spec04_run.nim"),
        ]
        env = clean_env()
        run_library(cmd, temp, env)
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "if os.name == 'nt':\n"
            "    d = sys.argv[2]\n"
            "    if os.path.isdir(d):\n"
            "        os.add_dll_directory(d)\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "lib.praxo_nim_spec04_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.praxo_nim_spec04_run())\n",
            encoding="utf-8",
        )
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        run = subprocess.run([sys.executable, "-u", str(host), str(dll),
                              str(WINLIBS if os.name == "nt" else "")],
                             cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
                             timeout=300, capture_output=True, text=True, errors="replace")
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            raise RuntimeError(f"Nim spec04 local run failed rc={run.returncode}")
        if "SPEC04-NIM-PASS" not in run.stdout or \
                "token=spec04-nim-all-suites-passed" not in run.stdout:
            raise RuntimeError("Nim spec04 local run missing pass markers")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("Nim spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
