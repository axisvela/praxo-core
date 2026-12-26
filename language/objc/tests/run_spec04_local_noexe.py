"""Run Objective-C SPEC 0.4.0 native suites locally without creating any .exe (DLL + ctypes)."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
MSYS = Path(r"D:\dev\msys64\mingw64")


def find_clang() -> str:
    candidates = [
        os.environ.get("CLANG"),
        shutil.which("clang"),
        str(MSYS / "bin" / "clang.exe"),
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("clang not found; set CLANG or put clang on PATH")


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    if os.name == "nt" and (MSYS / "bin").is_dir():
        env["PATH"] = str(MSYS / "bin") + ";" + env.get("PATH", "")
    return env


def main() -> int:
    clang = find_clang()
    c_build = REPO / "language" / "c" / "build"
    c_lib = c_build / "libpraxo_core.a"
    if not c_lib.is_file():
        raise RuntimeError("build language/c first: cmake -S language/c -B language/c/build")
    env = clean_env()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-objc-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        dll = temp / ("objc_spec04.dll" if os.name == "nt" else "libobjc_spec04.so")
        sources = sorted(str(p) for p in (PACKAGE / "src").glob("*.m"))
        sources += [str(PACKAGE / "tests" / "spec04.m"), str(PACKAGE / "tests" / "spec04_lib.m")]
        c_src = REPO / "language" / "c" / "src"
        sources += sorted(str(p) for p in c_src.glob("config04_*.c"))
        sources += sorted(str(p) for p in c_src.glob("delegation04_*.c"))
        cmd = [clang, "-shared", "-fobjc-arc", "-fblocks",
               "-fobjc-runtime=gnustep-2.0", "-fuse-ld=lld",
               "-I", str(PACKAGE / "src"), "-I", str(REPO / "language" / "c" / "include"),
               "-I", str(c_src), "-I", str(REPO / "language" / "c" / "include"),
               "-o", str(dll), *sources,
               "-L", str(c_build), "-lpraxo_core",
               "-lgnustep-base", "-lobjc", "-lstdc++"]
        if os.name == "nt":
            cmd += ["-lws2_32", "-lbcrypt"]
        build = subprocess.run(cmd, cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
                               timeout=420, capture_output=True, text=True, errors="replace")
        if build.returncode != 0:
            sys.stderr.write(build.stdout[-3000:] + "\n" + build.stderr[-5000:])
            raise RuntimeError("Objective-C spec04 DLL build failed")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "if os.name == 'nt':\n"
            "    for d in sys.argv[2:]:\n"
            "        if d and os.path.isdir(d):\n"
            "            os.add_dll_directory(d)\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "fn = lib.praxo_objc_spec04_run\n"
            "fn.argtypes = [ctypes.c_char_p]\n"
            "fn.restype = ctypes.c_int\n"
            "raise SystemExit(fn(os.environ['PRAXO_SPEC_ROOT'].encode('utf-8')))\n",
            encoding="utf-8",
        )
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        run_env = dict(env)
        if os.name == "nt":
            run_env["PATH"] = str(MSYS / "bin") + ";" + run_env.get("PATH", "")
        run = subprocess.run([sys.executable, "-u", str(host), str(dll), str(MSYS / "bin")],
                             cwd=str(temp), env=run_env, stdin=subprocess.DEVNULL,
                             timeout=300, capture_output=True, text=True, errors="replace")
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            raise RuntimeError(f"Objective-C spec04 local run failed rc={run.returncode}")
        if "SPEC04-OBJC-PASS" not in run.stdout or \
                "token=spec04-objc-all-suites-passed" not in run.stdout:
            raise RuntimeError("Objective-C spec04 local run missing pass markers")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("Objective-C spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
