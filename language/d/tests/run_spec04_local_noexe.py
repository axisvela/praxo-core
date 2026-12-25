"""Run D SPEC 0.4.0 native suites locally without creating any .exe (DLL + ctypes)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]


def find_dmd() -> str:
    candidates = [
        os.environ.get("DMD"),
        shutil.which("dmd"),
        r"D:\dev\DMD\D\dmd2\windows\bin64\dmd.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("dmd compiler not found; set DMD or put dmd on PATH")


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def main() -> int:
    dmd = find_dmd()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-d-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        sources = sorted(str(p) for p in (PACKAGE / "source" / "praxo").rglob("*.d"))
        sources += sorted(str(p) for p in (PACKAGE / "source" / "spec04").rglob("*.d"))
        obj_dir = temp / "obj"
        obj_dir.mkdir()
        dll = temp / "d_spec04.dll" if os.name == "nt" else temp / "libd_spec04.so"
        cmd = [dmd, "-shared", "-of=" + str(dll), "-I" + str(PACKAGE / "source"),
               "-od=" + str(obj_dir), *sources]
        if os.name == "nt":
            cmd += ["-Lmsvcrt.lib", "-Lvcruntime.lib", "-Loldnames.lib",
                    "-Llegacy_stdio_definitions.lib", "-Lucrt.lib"]
        build = subprocess.run(cmd, cwd=str(PACKAGE), stdin=subprocess.DEVNULL, timeout=240,
                               capture_output=True, text=True, errors="replace")
        if build.returncode != 0:
            sys.stderr.write(build.stdout[-3000:] + "\n" + build.stderr[-3000:])
            raise RuntimeError("D spec04 DLL build failed")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "lib.praxo_d_spec04_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.praxo_d_spec04_run())\n",
            encoding="utf-8",
        )
        env = clean_env()
        if os.name == "nt":
            env["PATH"] = r"D:\dev\winlibs\mingw64\bin;" + env.get("PATH", "")
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        run = subprocess.run([sys.executable, "-u", str(host), str(dll)],
                             cwd=str(temp), env=env, stdin=subprocess.DEVNULL, timeout=300,
                             capture_output=True, text=True, errors="replace")
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            raise RuntimeError(f"D spec04 local run failed rc={run.returncode}")
        if "SPEC04-D-PASS" not in run.stdout or "token=spec04-d-all-suites-passed" not in run.stdout:
            raise RuntimeError("D spec04 local run missing pass markers")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("D spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
