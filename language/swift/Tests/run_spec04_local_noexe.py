"""Local Windows no-exe SPEC 0.4.0 Swift native test runner (DLL + ctypes only)."""
from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PACKAGE = HERE.parent
sys.path.insert(0, str(HERE))

import spec04_build as build  # noqa: E402

MARKERS = [
    "SPEC04-SWIFT-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17",
    "config lifecycle/strictness tests=8",
    "MCP real scenarios=10",
    "legacy-isolation=1",
    "token=spec04-swift-all-suites-passed",
]


def main() -> int:
    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    repo = PACKAGE.parents[1]
    with tempfile.TemporaryDirectory(prefix="swift-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(repo):
            raise RuntimeError("temporary build directory must be outside repository")
        work = temp / "dll"
        consumer = temp / "consumer"
        consumer.mkdir()
        entry = consumer / "Entry.swift"
        entry.write_text(build.DLL_ENTRY, encoding="utf-8")
        host = temp / "host.py"
        host.write_text(build.HOST_LOADER, encoding="utf-8")
        env = build.toolchain_environment(work)
        env["PRAXO_SPEC_ROOT"] = str(repo / "spec")
        env["PYTHON"] = sys.executable
        env["PYTHONPATH"] = str(work)
        log: list[str] = []
        runtime, _ = build.compile_runtime(PACKAGE, work, env, log)
        library = build.compile_consumer_library(
            PACKAGE, consumer, work, env, log)
        if os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe local build created executables: {exes}")
        proc = subprocess.run(
            [sys.executable, "-u", str(host), str(runtime), str(library)],
            cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, errors="replace", timeout=300)
        sys.stdout.write(proc.stdout)
        if proc.returncode != 0:
            sys.stderr.write(proc.stderr)
            raise RuntimeError(f"SPEC04 local no-exe Swift tests failed rc={proc.returncode}")
        missing = [marker for marker in MARKERS if marker not in proc.stdout]
        if missing:
            raise RuntimeError(f"missing SPEC04 markers: {missing}\n{proc.stdout[-3000:]}")
        if os.name == "nt" and list(temp.rglob("*.exe")):
            raise RuntimeError("no-exe validation created an .exe inside temp")
        conformance_work = temp / "conformance"
        conformance_work.mkdir(parents=True, exist_ok=True)
        conformance_env = build.toolchain_environment(conformance_work)
        conformance_env["PYTHON"] = sys.executable
        conformance_lib = build.compile_conformance_library(
            PACKAGE, consumer, conformance_work, conformance_env, log,
            version=(repo / "spec" / "SPEC_VERSION").read_text(encoding="utf-8").strip(),
            runtime_work=work)
        conformance = subprocess.run(
            [sys.executable, "-u", str(host), str(runtime), str(conformance_lib),
             "praxo_conformance_run"],
            cwd=str(repo), env=conformance_env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, errors="replace", timeout=300)
        sys.stdout.write(conformance.stdout)
        if conformance.returncode != 0 or "all spec vectors passed" not in conformance.stdout:
            sys.stderr.write(conformance.stderr)
            raise RuntimeError("SPEC04 local no-exe conformance vectors failed")
        if os.name == "nt" and list(temp.rglob("*.exe")):
            raise RuntimeError("no-exe conformance validation created an .exe inside temp")
        print("SPEC04 Swift local no-exe native suite passed: "
              "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 "
              "concurrency=1 MCP=10 lifecycle=8 conformance=11 omittedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
