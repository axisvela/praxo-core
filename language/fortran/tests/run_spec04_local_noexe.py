"""Run Fortran SPEC 0.4.0 native suites locally without creating any .exe (DLL + ctypes)."""
from __future__ import annotations

import ctypes
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1].resolve()

BASE_NAMES = (
    "types", "lifecycle", "unicode", "interfaces", "json", "openai", "anthropic", "gemini",
    "pattern", "schema", "context", "stream", "middleware", "agent_types", "agent_hooks", "agent",
    "candidate_errors", "candidate", "execution", "execution_helpers",
    "execution_batch", "execution_run", "runtime", "checkpoint", "toolcall", "policy", "sse", "plugin",
    "harmovela", "kelivela_types", "kelivela_ops", "kelivela", "mcp", "otel",
    "retriever", "delegation",
)
C04_ORDER = (
    "praxo_contract04_sha256", "praxo_contract04_diag", "praxo_contract04_json_parse",
    "praxo_contract04_json", "praxo_contract04_schema_util", "praxo_contract04_schema",
    "praxo_contract04_validate", "praxo_contract04_config_types",
    "praxo_contract04_config_lifecycle", "praxo_contract04_config_support",
    "praxo_contract04_config_preflight", "praxo_contract04_config",
    "praxo_contract04_delegation_types", "praxo_contract04_delegation_util",
    "praxo_contract04_delegation_state", "praxo_contract04_delegation",
    "praxo_contract04_delegation_agent",
)
FLAGS = [
    "-std=f2008", "-Wall", "-Wextra", "-Werror", "-fcheck=all",
    "-ffree-line-length-none", "-fbacktrace", "-O0",
]


def find_fc() -> str:
    candidates = [os.environ.get("FC"), shutil.which("gfortran"),
                  r"D:\dev\winlibs\mingw64\bin\gfortran.exe"]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("gfortran not found; set FC or put gfortran on PATH")


def clean_env(fc: str) -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    env["PATH"] = str(Path(fc).parent) + os.pathsep + env.get("PATH", "")
    return env


def package_sources(package_root: Path) -> list[Path]:
    sources = [package_root / "src" / f"praxo_{n}.f90" for n in BASE_NAMES]
    sources += [package_root / "src" / f"{n}.f90" for n in C04_ORDER]
    sources += [package_root / "src" / "adapters" / f"praxo_{n}.f90" for n in (
        "otel_w3c", "otel_lifecycle_payload", "otel_lifecycle")]
    return sources


def compile_dll(sources: list[Path], output: Path, work: Path,
                env: dict[str, str], fc: str, extra_libs: list[str]) -> None:
    work.mkdir(parents=True, exist_ok=True)
    mod_dir = work / "mod"
    mod_dir.mkdir(parents=True, exist_ok=True)
    objects: list[str] = []
    for index, source in enumerate(sources):
        target = work / f"obj_{index:03d}_{source.stem}.o"
        cmd = [fc, *FLAGS, "-c", "-fPIC", "-J", str(mod_dir), "-I", str(mod_dir),
               "-o", str(target), str(source)]
        proc = subprocess.run(cmd, cwd=str(work), env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, errors="replace", timeout=180)
        if proc.returncode != 0:
            raise RuntimeError(f"compile failed for {source.name}:\n{proc.stdout}\n{proc.stderr}")
        if (proc.stdout + proc.stderr).strip():
            raise RuntimeError(f"compiler diagnostics under -Werror for {source.name}:\n{proc.stderr}")
        objects.append(str(target))
    link = [fc, "-shared", "-o", str(output), *objects, *extra_libs]
    proc = subprocess.run(link, cwd=str(work), env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace", timeout=180)
    if proc.returncode != 0:
        raise RuntimeError(f"shared library link failed:\n{proc.stdout}\n{proc.stderr}")


def re2_paths(fc: str) -> tuple[str, Path]:
    prefix = PACKAGE / "build" / "re2-install"
    lib_dir = prefix / "lib"
    if not lib_dir.is_dir():
        raise RuntimeError(f"prebuilt RE2 bridge not found at {lib_dir}; build it with run-tests.py --re2-only")
    bin_dir = prefix / "bin"
    if os.name == "nt":
        dll = bin_dir / "libpraxo_re2.dll"
        return str(dll.resolve()), bin_dir.resolve()
    candidates = sorted(lib_dir.glob("libpraxo_re2*.so*"))
    if not candidates:
        raise RuntimeError("libpraxo_re2 shared library not found in re2-install/lib")
    return str(candidates[0].resolve()), lib_dir.resolve()


def run_dll_entry(dll: Path, entry: str, env: dict[str, str], fc: str, work: Path) -> subprocess.CompletedProcess[str]:
    re2_lib, re2_dir = re2_paths(fc)
    search_dirs = [str(Path(fc).parent), str(re2_dir), str(work)]
    host = work / "ctypes_host.py"
    host.write_text(
        "import ctypes, os, sys\n"
        "dll, entry, re2_lib = sys.argv[1], sys.argv[2], sys.argv[3]\n"
        "dirs = sys.argv[4:]\n"
        "if os.name == 'nt':\n"
        "    for d in dirs:\n"
        "        os.add_dll_directory(d)\n"
        "    os.environ['PATH'] = ';'.join(dirs) + ';' + os.environ.get('PATH', '')\n"
        "ctypes.CDLL(re2_lib, winmode=0 if os.name == 'nt' else 0)\n"
        "lib = ctypes.CDLL(dll, winmode=0 if os.name == 'nt' else 0)\n"
        "fn = getattr(lib, entry)\n"
        "fn.restype = ctypes.c_int\n"
        "rc = fn()\n"
        "sys.stdout.flush()\n"
        "sys.stderr.flush()\n"
        "raise SystemExit(rc)\n",
        encoding="utf-8",
    )
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
    if os.name == "nt":
        run_env["PATH"] = ";".join(search_dirs) + ";" + run_env.get("PATH", "")
    else:
        run_env["LD_LIBRARY_PATH"] = ":".join([str(re2_dir), str(Path(fc).parent)]) + ":" + run_env.get("LD_LIBRARY_PATH", "")
    return subprocess.run(
        [sys.executable, "-u", str(host), str(dll), entry, re2_lib, *search_dirs],
        cwd=str(work), env=run_env, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, errors="replace", timeout=300,
    )


def main() -> int:
    fc = find_fc()
    env = clean_env(fc)
    extra_libs = ["-L", str((PACKAGE / "build" / "re2-install" / "lib").resolve()), "-lpraxo_re2"]
    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    with tempfile.TemporaryDirectory(prefix="praxo-fortran-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        dll = temp / ("fortran_spec04.dll" if os.name == "nt" else "libfortran_spec04.so")
        sources = package_sources(PACKAGE) + [
            PACKAGE / "tests" / "doubles.f90",
            PACKAGE / "tests" / "portable_config.f90",
            PACKAGE / "tests" / "spec04.f90",
        ]
        compile_dll(sources, dll, temp, env, fc, extra_libs)
        run = run_dll_entry(dll, "praxo_fortran_spec04_run", env, fc, temp)
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            raise RuntimeError(f"Fortran spec04 local run failed rc={run.returncode}")
        for marker in ("SPEC04-FORTRAN-PASS", "governance=11 manifest=40 scenarios=8 traces=17",
                       "token=spec04-fortran-all-suites-passed"):
            if marker not in run.stdout:
                raise RuntimeError(f"missing marker {marker!r}")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
    print("Fortran spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
