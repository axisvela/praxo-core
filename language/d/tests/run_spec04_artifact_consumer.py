"""Isolated packaged-artifact consumer acceptance for D SPEC 0.4.0.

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

from scripts.languages.split_package import payload, stage  # noqa: E402

MARKERS = [
    "SPEC04-D-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "config lifecycle/strictness tests=8",
    "legacy-isolation=1",
    "token=spec04-d-all-suites-passed",
]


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


def runtime_sources(installed: Path) -> list[str]:
    files = sorted(str(p) for p in (installed / "source" / "praxo").rglob("*.d"))
    files += sorted(str(p) for p in (installed / "source" / "spec04").rglob("*.d"))
    if not files:
        raise RuntimeError("staged package missing runtime sources")
    return files


def build_consumer(dmd: str, installed: Path, consumer_dir: Path, work: Path, mode: str) -> Path:
    obj = work / "obj"
    obj.mkdir(parents=True, exist_ok=True)
    link_extra = []
    if os.name == "nt":
        link_extra = ["-Lmsvcrt.lib", "-Lvcruntime.lib", "-Loldnames.lib",
                      "-Llegacy_stdio_definitions.lib", "-Lucrt.lib"]
    if mode == "no-exe":
        out = work / ("consumer.dll" if os.name == "nt" else "libconsumer.so")
        cmd = [dmd, "-shared", "-of=" + str(out),
               "-I" + str(installed / "source"), "-od=" + str(obj),
               str(consumer_dir / "consumer.d"), *runtime_sources(installed), *link_extra]
    else:
        out = work / ("consumer.exe" if os.name == "nt" else "consumer")
        cmd = [dmd, "-O", "-release", "-of=" + str(out),
               "-I" + str(installed / "source"), "-od=" + str(obj),
               str(consumer_dir / "consumer.d"), *runtime_sources(installed), *link_extra]
    return subprocess.run(cmd, cwd=str(consumer_dir), stdin=subprocess.DEVNULL, timeout=300,
                          capture_output=True, text=True, errors="replace"), out


def run_case(dmd: str, installed: Path, consumer_dir: Path, temp: Path, env: dict[str, str],
             mode: str, label: str, expect_pass: bool) -> None:
    work = temp / f"work-{label}"
    run_cwd = temp / f"run-{label}"
    run_cwd.mkdir(parents=True, exist_ok=True)
    proc, out = build_consumer(dmd, installed, consumer_dir, work, mode)
    if proc.returncode != 0:
        if expect_pass:
            sys.stderr.write(proc.stdout[-3000:] + "\n" + proc.stderr[-3000:])
            raise RuntimeError(f"{label}: consumer build failed rc={proc.returncode}")
        combined = proc.stdout + "\n" + proc.stderr
        if "delegation" not in combined.lower() and "contract04" not in combined.lower():
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-2000:]}")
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
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "lib.d_consumer_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.d_consumer_run())\n",
            encoding="utf-8",
        )
        r = subprocess.run([sys.executable, "-u", str(host), str(out)],
                           cwd=str(run_cwd), env=run_env, stdin=subprocess.DEVNULL,
                           timeout=300, capture_output=True, text=True, errors="replace")
    else:
        r = subprocess.run([str(out)], cwd=str(run_cwd), env=run_env,
                           stdin=subprocess.DEVNULL, timeout=300,
                           capture_output=True, text=True, errors="replace")
    combined = r.stdout + "\n" + r.stderr
    if r.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={r.returncode}:\n{combined[-4000:]}")
    for marker in MARKERS:
        if marker not in r.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n{r.stdout[-3000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    module_lines = [l for l in r.stdout.splitlines() if "SPEC04 D module=" in l]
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
    dmd = find_dmd()
    version, files, _ = payload("d")
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    required_files = [
        "source/praxo/contract04/delegation.d",
        "source/praxo/contract04/config_assembly.d",
        "source/spec04/run.d",
        "source/contract.d",
        "dub.json",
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
    env = clean_env()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-d-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        stage(installed, files)
        consumer_dir = temp / "consumer"
        consumer_dir.mkdir()
        (consumer_dir / "consumer.d").write_text(
            "module consumer;\n"
            "import core.runtime : rt_init;\n"
            "import core.thread : thread_attachThis;\n"
            "import spec04.run : runSpec04All;\n"
            "import std.stdio : stderr;\n"
            "export extern(C) int d_consumer_run() {\n"
            "  try { rt_init(); thread_attachThis(); return runSpec04All(\"\"); }\n"
            "  catch (Throwable e) { stderr.writeln(e.toString()); stderr.flush(); return 1; }\n"
            "}\n"
            "int main(string[] args) {\n"
            "  return d_consumer_run();\n"
            "}\n",
            encoding="utf-8",
        )
        run_case(dmd, installed, consumer_dir, temp, env, mode, "baseline", True)
        delegation = installed / "source" / "praxo" / "contract04" / "delegation.d"
        saved = delegation.with_suffix(".d.omitted")
        delegation.rename(saved)
        try:
            run_case(dmd, installed, consumer_dir, temp, env, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        run_case(dmd, installed, consumer_dir, temp, env, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(f"SPEC04 D artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 "
              f"realAgent=11 mode={mode} omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
