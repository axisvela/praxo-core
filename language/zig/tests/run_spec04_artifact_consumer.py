"""Isolated packaged-artifact consumer acceptance for Zig SPEC 0.4.0.

Default mode (GitHub CI): builds and runs a native consumer executable from the
staged package. --no-exe / PRAXO_NO_EXE=1: builds a shared library and runs via
ctypes, asserting that no .exe is created on the workstation.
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
EXPECTED_VERSION = "0.22.0"

MARKERS = [
    "SPEC04-ZIG-PASS governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "governance common=11 skipped=1",
    "config manifest=40",
    "config scenarios=8",
    "config lifecycle/strictness tests=8",
    "delegation traces=17",
    "SPEC04 real Agent tests=11",
    "legacy-0.3.0-isolation=1",
    "sdk=0.22.0",
    "spec=0.4.0",
    "token=spec04-zig-all-suites-passed",
]

REQUIRED_FILES = [
    "src/contract04/spec.zig",
    "src/contract04/strict_json.zig",
    "src/contract04/schema.zig",
    "src/contract04/portable.zig",
    "src/contract04/delegation.zig",
    "src/spec04_test.zig",
    "src/conformance.zig",
    "VERSION",
    "CANDIDATE.md",
    "README.md",
    "CHANGELOG.md",
    "spec/contract-0.4.0/governance.json",
    "spec/contract-0.4.0/configuration.json",
    "spec/contract-0.4.0/config-manifest.json",
    "spec/contract-0.4.0/delegation.json",
    "spec/portable-config/fixtures/manifest.json",
    "spec/portable-config/fixtures/mcp-manifest.json",
    "spec/portable-config/strict-numeric/manifest.json",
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


def ignore_package_junk(_directory: str, names: list[str]) -> set[str]:
    return {
        name
        for name in names
        if name in {"__pycache__", ".pytest_cache"} or name.endswith((".pyc", ".pyo"))
    }


def stage_package(installed: Path) -> None:
    if installed.exists():
        raise RuntimeError(f"refusing to overwrite staged package: {installed}")
    installed.mkdir(parents=True)
    source = PACKAGE
    shutil.copytree(source / "src", installed / "src", ignore=ignore_package_junk)
    for name in ("VERSION", "CANDIDATE.md", "CANDIDATE_VERSION", "README.md",
                 "CHANGELOG.md", "llms.md", "llms.txt", "LICENSE"):
        item = source / name
        if item.is_file():
            shutil.copy2(item, installed / name)
    for relative in ("spec/contract-0.4.0", "spec/portable-config"):
        shutil.copytree(REPO / relative, installed / relative, ignore=ignore_package_junk)
    for relative in ("spec/contract-versions.json", "spec/SPEC_VERSION"):
        item = REPO / relative
        target = installed / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(item, target)
    for relative in REQUIRED_FILES:
        if not (installed / relative).is_file():
            raise RuntimeError(f"staged package missing {relative}")
    version = (installed / "VERSION").read_text(encoding="utf-8").strip()
    if version != EXPECTED_VERSION:
        raise RuntimeError(f"staged package VERSION {version!r} != {EXPECTED_VERSION!r}")
    src_text = (installed / "src" / "contract04" / "spec.zig").read_text(encoding="utf-8")
    if 'SPEC_VERSION = "0.4.0"' not in src_text or 'SDK_VERSION = "0.22.0"' not in src_text:
        raise RuntimeError("staged package version constants are stale")


def write_consumer(consumer_dir: Path) -> None:
    consumer_dir.mkdir(parents=True, exist_ok=True)
    (consumer_dir / "main.zig").write_text(
        'const std = @import("std");\n'
        'const spec04 = @import("spec04");\n'
        "pub fn main(init: std.process.Init) !void {\n"
        "    const allocator = init.arena.allocator();\n"
        "    const argv = try init.minimal.args.toSlice(allocator);\n"
        "    if (argv.len < 2) return error.Usage;\n"
        "    spec04.runAll(allocator, argv[1]) catch |err| {\n"
        '        std.debug.print("SPEC04 ZIG consumer failed: {s}\\n", .{@errorName(err)});\n'
        "        return err;\n"
        "    };\n"
        "}\n",
        encoding="utf-8",
    )
    (consumer_dir / "noexe.zig").write_text(
        'const std = @import("std");\n'
        'const spec04 = @import("spec04");\n'
        "export fn praxo_zig_consumer_run(spec_root: [*:0]const u8) c_int {\n"
        "    spec04.runAllWithRoot(std.mem.span(spec_root)) catch |err| {\n"
        '        std.debug.print("SPEC04 ZIG consumer failed: {s}\\n", .{@errorName(err)});\n'
        "        return 1;\n"
        "    };\n"
        "    return 0;\n"
        "}\n",
        encoding="utf-8",
    )


def build_consumer(zig: str, installed: Path, consumer_dir: Path, work: Path, mode: str):
    work.mkdir(parents=True, exist_ok=True)
    module = "spec04=" + str(installed / "src" / "spec04_test.zig")
    cache_dir = work / "zig-cache"
    if mode == "no-exe":
        out = work / ("consumer.dll" if os.name == "nt" else "libconsumer.so")
        cmd = [
            zig, "build-lib", "-dynamic",
            "--dep", "spec04",
            "-Mroot=" + str(consumer_dir / "noexe.zig"),
            "-M" + module,
            "-femit-bin=" + str(out),
            "-fno-emit-implib",
            "--cache-dir", str(cache_dir),
            "-j2",
        ]
    else:
        out = work / ("consumer.exe" if os.name == "nt" else "consumer")
        cmd = [
            zig, "build-exe",
            "--dep", "spec04",
            "-Mroot=" + str(consumer_dir / "main.zig"),
            "-M" + module,
            "-femit-bin=" + str(out),
            "--cache-dir", str(cache_dir),
            "-j2",
        ]
    result = subprocess.run(
        cmd,
        cwd=str(consumer_dir),
        env=clean_env(),
        stdin=subprocess.DEVNULL,
        timeout=300,
        capture_output=True,
        text=True,
        errors="replace",
    )
    return result, out


def assert_output(label: str, output: str, installed: Path, mode: str) -> None:
    for marker in MARKERS:
        if marker not in output:
            raise RuntimeError(f"{label}: output missing marker {marker!r}:\n{output[-4000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    module_lines = [line for line in output.splitlines() if "SPEC04 ZIG module=" in line]
    if not module_lines or installed_norm not in module_lines[0].replace("\\", "/").lower():
        raise RuntimeError(f"{label}: module origin is not the staged package: {module_lines}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in output.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references the repository checkout")
    if mode == "no-exe" and os.name == "nt" and ".exe" in output.lower():
        raise RuntimeError(f"{label}: no-exe output unexpectedly mentions executable files")


def run_case(zig: str, installed: Path, consumer_dir: Path, temp: Path, mode: str,
             label: str, expect_pass: bool) -> None:
    work = temp / f"work-{label}"
    run_cwd = temp / f"run-{label}"
    run_cwd.mkdir(parents=True, exist_ok=True)
    build, out = build_consumer(zig, installed, consumer_dir, work, mode)
    if build.returncode != 0:
        combined = build.stdout + "\n" + build.stderr
        if expect_pass:
            sys.stderr.write(combined[-6000:])
            raise RuntimeError(f"{label}: consumer build failed rc={build.returncode}")
        lowered = combined.lower()
        if not any(token in lowered for token in ("delegation", "contract04", "import", "file not found")):
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-3000:]}")
        print(f"negative control [{label}] failed as expected at compile", flush=True)
        return
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly built")
    env = clean_env()
    if mode == "no-exe":
        if os.name == "nt" and list(temp.rglob("*.exe")):
            raise RuntimeError("unexpected .exe created before consumer run")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, sys\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if sys.platform == 'win32' else 0)\n"
            "lib.praxo_zig_consumer_run.argtypes = [ctypes.c_char_p]\n"
            "lib.praxo_zig_consumer_run.restype = ctypes.c_int\n"
            "raise SystemExit(lib.praxo_zig_consumer_run(sys.argv[2].encode('utf-8')))\n",
            encoding="utf-8",
        )
        run = subprocess.run(
            [sys.executable, "-u", str(host), str(out), str(installed / "spec")],
            cwd=str(run_cwd),
            env=env,
            stdin=subprocess.DEVNULL,
            timeout=300,
            capture_output=True,
            text=True,
            errors="replace",
        )
    else:
        run = subprocess.run(
            [str(out), str(installed / "spec")],
            cwd=str(run_cwd),
            env=env,
            stdin=subprocess.DEVNULL,
            timeout=300,
            capture_output=True,
            text=True,
            errors="replace",
        )
    combined = run.stdout + "\n" + run.stderr
    if run.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={run.returncode}:\n{combined[-5000:]}")
    assert_output(label, combined, installed, mode)
    print(f"artifact consumer [{label}] passed mode={mode}", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true")
    args = parser.parse_args()
    mode = "no-exe" if (args.no_exe or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    zig = find_zig()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-zig-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp directory must be outside the repository checkout")
        installed = temp / "installed"
        stage_package(installed)
        consumer_dir = temp / "consumer"
        write_consumer(consumer_dir)
        run_case(zig, installed, consumer_dir, temp, mode, "baseline", True)
        delegation_artifact = installed / "src" / "contract04" / "delegation.zig"
        omitted = delegation_artifact.with_suffix(".zig.omitted")
        delegation_artifact.rename(omitted)
        try:
            run_case(zig, installed, consumer_dir, temp, mode, "omit-delegation", False)
        finally:
            omitted.rename(delegation_artifact)
        run_case(zig, installed, consumer_dir, temp, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(
            "SPEC04 ZIG artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 "
            f"realAgent=11 mode={mode} omission=1 restoration=1 generatedExe=0"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
