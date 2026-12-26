"""Run Zig SPEC 0.4.0 native suites locally without creating any .exe (DLL + ctypes)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]

MARKERS = [
    "SPEC04-ZIG-PASS",
    "governance=11",
    "manifest=40",
    "scenarios=8",
    "traces=17",
    "realAgent=11",
    "lifecycle/strictness tests=8",
    "legacy-0.3.0-isolation=1",
    "all spec vectors passed",
    "token=spec04-zig-all-suites-passed",
]


def find_zig() -> str:
    candidates = [
        os.environ.get("ZIG"),
        shutil.which("zig"),
        r"D:\dev\zig\zig-x86_64-windows-0.17.0\zig.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("zig compiler not found; set ZIG or put zig on PATH")


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def main() -> int:
    zig = find_zig()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-zig-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("local no-exe temp directory must be outside the repository")
        dll = temp / ("spec04_zig.dll" if os.name == "nt" else "libspec04_zig.so")
        cmd = [
            zig,
            "build-lib",
            "-dynamic",
            "-femit-bin=" + str(dll),
            "-fno-emit-implib",
            "--cache-dir",
            str(temp / "zig-cache"),
            "-j2",
            str(PACKAGE / "src" / "spec04_noexe.zig"),
        ]
        build = subprocess.run(
            cmd,
            cwd=str(temp),
            env=clean_env(),
            stdin=subprocess.DEVNULL,
            timeout=300,
            capture_output=True,
            text=True,
            errors="replace",
        )
        if build.returncode != 0:
            sys.stderr.write(build.stdout[-4000:] + "\n" + build.stderr[-6000:])
            raise RuntimeError(f"Zig spec04 DLL build failed rc={build.returncode}")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if sys.platform == 'win32' else 0)\n"
            "lib.praxo_zig_spec04_run.argtypes = [ctypes.c_char_p]\n"
            "lib.praxo_zig_spec04_run.restype = ctypes.c_int\n"
            "rc = lib.praxo_zig_spec04_run(sys.argv[2].encode('utf-8'))\n"
            "if rc != 0:\n"
            "    raise SystemExit(rc)\n"
            "os.chdir(sys.argv[3])\n"
            "lib.praxo_zig_conformance_run_local.restype = ctypes.c_int\n"
            "raise SystemExit(lib.praxo_zig_conformance_run_local())\n",
            encoding="utf-8",
        )
        run = subprocess.run(
            [sys.executable, "-u", str(host), str(dll), str(REPO / "spec"), str(REPO)],
            cwd=str(temp),
            env=clean_env(),
            stdin=subprocess.DEVNULL,
            timeout=300,
            capture_output=True,
            text=True,
            errors="replace",
        )
        combined = run.stdout + "\n" + run.stderr
        sys.stdout.write(combined)
        if run.returncode != 0:
            raise RuntimeError(f"Zig spec04 local run failed rc={run.returncode}")
        for marker in MARKERS:
            if marker not in combined:
                raise RuntimeError(f"Zig spec04 local run missing marker {marker!r}")
        if os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("Zig spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
