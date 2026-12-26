"""Isolated packaged-artifact consumer acceptance for Swift SPEC 0.4.0.

Default mode (GitHub CI): compiles and executes a native consumer executable.
--no-exe / PRAXO_NO_EXE=1: compiles shared libraries and runs via ctypes locally,
asserting that no .exe is created on the workstation.
"""
from __future__ import annotations

import argparse
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PACKAGE = HERE.parent
REPO = PACKAGE.parents[1]
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(REPO))

import spec04_build as build  # noqa: E402
from scripts.languages.split_package import payload, stage  # noqa: E402

MARKERS = [
    "SPEC04-SWIFT-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17",
    "config lifecycle/strictness tests=8",
    "MCP real scenarios=10",
    "legacy-isolation=1",
    "token=spec04-swift-all-suites-passed",
]

REQUIRED_FILES = [
    "Sources/PraxoCore/Contract04/Contract04ConfigAssembly.swift",
    "Sources/PraxoCore/Contract04/Contract04ConfigLifecycle.swift",
    "Sources/PraxoCore/Contract04/Contract04Delegation.swift",
    "Sources/PraxoCore/Contract04/Contract04DelegationAgent.swift",
    "Sources/PraxoCore/Contract04/Contract04Version.swift",
    "Sources/PraxoCore/Contract04/Contract04Json.swift",
    "Tests/PraxoCoreTests/Spec04Support.swift",
    "Tests/PraxoCoreTests/Spec04GovernanceTests.swift",
    "Tests/PraxoCoreTests/Spec04ConfigurationTests.swift",
    "Tests/PraxoCoreTests/Spec04LifecycleTests.swift",
    "Tests/PraxoCoreTests/Spec04McpTests.swift",
    "Tests/PraxoCoreTests/Spec04DelegationTests.swift",
    "Tests/PraxoCoreTests/Spec04DelegationAgentTests.swift",
    "Tests/PraxoCoreTests/Spec04Runner.swift",
    "Package.swift",
    "VERSION",
    "spec/contract-0.4.0/governance.json",
    "spec/contract-0.4.0/configuration.json",
    "spec/contract-0.4.0/config-manifest.json",
    "spec/contract-0.4.0/delegation.json",
    "spec/portable-config/fixtures/manifest.json",
    "spec/portable-config/fixtures/fake_mcp_server.py",
    "spec/portable-config/fixtures/fake_mcp_http_server.py",
]


def run_case(installed: Path, consumer_dir: Path, temp: Path,
             mode: str, label: str, expect_pass: bool) -> None:
    work = temp / f"work-{label}"
    run_cwd = temp / f"run-{label}"
    run_cwd.mkdir(parents=True, exist_ok=True)
    env = build.toolchain_environment(work)
    env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
    env["PYTHON"] = sys.executable
    env["PYTHONPATH"] = str(work)
    env["PRAXO_TEST_TEMP"] = str(temp)
    log: list[str] = []
    try:
        runtime, _ = build.compile_runtime(installed, work, env, log)
        if mode == "no-exe":
            library = build.compile_consumer_library(
                installed, consumer_dir, work, env, log)
        else:
            library = build.compile_consumer_executable(
                installed, consumer_dir, work, env, log)
        for line in log:
            repo_text = str(REPO).replace("\\", "/").lower()
            if repo_text in line.replace("\\", "/").lower():
                raise RuntimeError(f"{label}: build referenced repository checkout")
            if label != "omit-delegation":
                installed_text = str(installed).replace("\\", "/").lower()
                if installed_text not in line.replace("\\", "/").lower():
                    raise RuntimeError(f"{label}: build did not use staged package")
    except Exception as error:
        if expect_pass:
            raise
        combined = str(error)
        if "delegation" not in combined.lower() and "contract04" not in combined.lower():
            raise RuntimeError(f"{label}: omission failed for unexpected reason: {combined[-2000:]}")
        print(f"negative control [{label}] failed as expected at build", flush=True)
        return
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly built")
    if mode == "no-exe":
        if os.name == "nt" and list(temp.rglob("*.exe")):
            raise RuntimeError("unexpected .exe created before consumer run")
        host = temp / "host.py"
        host.write_text(build.HOST_LOADER, encoding="utf-8")
        proc = subprocess.run(
            [sys.executable, "-u", str(host), str(runtime), str(library)],
            cwd=str(run_cwd), env=env, stdin=subprocess.DEVNULL,
            timeout=300, capture_output=True, text=True, errors="replace")
    else:
        proc = subprocess.run(
            [str(library)], cwd=str(run_cwd), env=env,
            stdin=subprocess.DEVNULL, timeout=300,
            capture_output=True, text=True, errors="replace")
    combined = proc.stdout + "\n" + proc.stderr
    if proc.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={proc.returncode}:\n{combined[-4000:]}")
    for marker in MARKERS:
        if marker not in proc.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n{proc.stdout[-3000:]}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in proc.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    origin = installed / "Sources" / "PraxoCore" / "Contract04" / "Contract04Version.swift"
    if not origin.is_file():
        raise RuntimeError(f"{label}: staged runtime origin missing")
    print(f"artifact consumer [{label}] passed: origin={origin.as_posix()}", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true")
    args = parser.parse_args()
    mode = "no-exe" if (args.no_exe or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    version, files, _ = payload("swift")
    expected_version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if version != expected_version:
        raise RuntimeError("canonical package version mismatch")
    if files["VERSION"].decode("utf-8").strip() != expected_version:
        raise RuntimeError("staged package VERSION mismatch")
    for relative in REQUIRED_FILES:
        if relative not in files:
            raise RuntimeError(f"canonical staged package missing {relative}")
    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    with tempfile.TemporaryDirectory(prefix="swift-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        stage(installed, files)
        for relative in REQUIRED_FILES:
            if not (installed / relative).is_file():
                raise RuntimeError(f"staged artifact missing {relative}")
        consumer = temp / "consumer"
        consumer.mkdir()
        entry_name = "Entry.swift" if mode == "no-exe" else "main.swift"
        (consumer / entry_name).write_text(
            build.DLL_ENTRY if mode == "no-exe" else build.EXE_ENTRY,
            encoding="utf-8")
        run_case(installed, consumer, temp, mode, "baseline", True)
        delegation = installed / "Sources" / "PraxoCore" / "Contract04" / "Contract04Delegation.swift"
        saved = delegation.with_suffix(".swift.omitted")
        delegation.rename(saved)
        try:
            run_case(installed, consumer, temp, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        run_case(installed, consumer, temp, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executables: {exes}")
        print("SPEC04 Swift artifact consumer passed: "
              "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 "
              f"concurrency=1 MCP=10 lifecycle=8 mode={mode} "
              "omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
