"""Run V SPEC 0.4.0 suites locally without creating any .exe (shared DLL + ctypes)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]


def find_v() -> str:
    candidates = [
        os.environ.get("V"),
        shutil.which("v"),
        r"D:\dev\v\v\v.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("V compiler not found; set V or put v on PATH")


def clean_env(v: str) -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PATH"] = str(Path(v).parent) + os.pathsep + env.get("PATH", "")
    if os.name == "nt" and Path(r"D:\dev\winlibs\mingw64\bin").is_dir():
        env["PATH"] = r"D:\dev\winlibs\mingw64\bin;" + env["PATH"]
    return env


def main() -> int:
    v = find_v()
    env = clean_env(v)
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-v-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        dll = temp / ("spec04.dll" if os.name == "nt" else "libspec04.so")
        paths = ["@vlib|" + str(PACKAGE).replace("\\", "/"),
                 "@vlib|" + str(PACKAGE / "tests").replace("\\", "/")]
        cmd = [v, "-shared", "-enable-globals", "-gc", "none"]
        if os.name == "nt":
            cmd += ["-cc", "tcc"]
        cmd += ["-path", "|".join(paths), "-o", str(dll), str(PACKAGE / "tests" / "spec04_noexe.v")]
        build = subprocess.run(cmd, cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
                               timeout=420, capture_output=True, text=True, errors="replace")
        if build.returncode != 0:
            sys.stderr.write((build.stdout + build.stderr)[-5000:])
            raise RuntimeError("V spec04 shared library build failed")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "if os.name == 'nt' and len(sys.argv) > 2 and os.path.isdir(sys.argv[2]):\n"
            "    os.add_dll_directory(sys.argv[2])\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "lib.praxo_v_spec04_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.praxo_v_spec04_run())\n",
            encoding="utf-8",
        )
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        run_env = dict(env)
        if os.name == "nt":
            run_env["PATH"] = r"D:\dev\winlibs\mingw64\bin;" + run_env.get("PATH", "")
        run = subprocess.run([sys.executable, "-u", str(host), str(dll),
                              r"D:\dev\winlibs\mingw64\bin" if os.name == "nt" else ""],
                             cwd=str(temp), env=run_env, stdin=subprocess.DEVNULL,
                             timeout=300, capture_output=True, text=True, errors="replace")
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            raise RuntimeError(f"V spec04 local run failed rc={run.returncode}")
        for marker in ("SPEC04-V-PASS", "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
                       "config lifecycle/strictness tests=5", "legacy-isolation=1",
                       "token=spec04-v-all-suites-passed"):
            if marker not in run.stdout:
                raise RuntimeError(f"missing marker {marker!r}")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("V spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
