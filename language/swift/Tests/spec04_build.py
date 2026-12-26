"""Shared no-exe/native Swift build helpers for SPEC 0.4.0 local and artifact tests."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess


def find_swiftc() -> str:
    candidates = [os.environ.get("SWIFTC"), shutil.which("swiftc")]
    local = os.environ.get("LOCALAPPDATA")
    roots = []
    if local:
        roots.append(Path(local) / "Programs" / "Swift" / "Toolchains")
    roots.append(Path.home() / "AppData" / "Local" / "Programs" / "Swift" / "Toolchains")
    roots.append(Path(r"D:\dev\Swift\Toolchains"))
    for root in roots:
        if root.is_dir():
            for toolchain in sorted(root.glob("*")):
                for candidate in (toolchain / "usr" / "bin" / "swiftc.exe",
                                  toolchain / "usr" / "bin" / "swiftc"):
                    if candidate.is_file():
                        candidates.append(str(candidate))
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("swiftc not found; set SWIFTC or put swiftc on PATH")


def _first_existing(*paths: str) -> str | None:
    for path in paths:
        if path and Path(path).exists():
            return path
    return None


def toolchain_environment(work_dir: Path | None = None) -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    swiftc = Path(find_swiftc())
    swift_bin = swiftc.parent
    env["PATH"] = str(swift_bin) + os.pathsep + env.get("PATH", "")
    if os.name == "nt":
        base = swift_bin.parents[3]
        version = swift_bin.parents[1].name.split("+")[0]
        platform = base / "Platforms" / version / "Windows.platform"
        sdk = platform / "Developer" / "SDKs" / "Windows.sdk"
        if sdk.is_dir():
            env["SDKROOT"] = str(sdk)
            env.setdefault("PRAXO_SWIFT_SDK", str(sdk))
        runtime_libs = [base / "Runtimes" / version / "usr" / "bin"]
        library = platform / "Library"
        if library.is_dir():
            seen: set[str] = set()
            for dll in library.rglob("*.dll"):
                if any(part in dll.as_posix().lower()
                       for part in ("bin32", "bin64a", "aarch64", "i686")):
                    continue
                if str(dll.parent) not in seen:
                    seen.add(str(dll.parent))
                    runtime_libs.append(dll.parent)
        runtime_path = os.pathsep.join(str(p) for p in runtime_libs if p.is_dir())
        if runtime_path:
            env["PATH"] = runtime_path + os.pathsep + env["PATH"]
        winsdk_include = _first_existing(
            r"D:\dev\winsdk\include\ucrt",
            r"C:\Program Files (x86)\Windows Kits\10\Include",
        )
        msvc_include = _first_existing(
            r"D:\dev\msvc\crt-headers-base\Contents\VC\Tools\MSVC\14.44.35207\include",
        )
        if winsdk_include and msvc_include and sdk.is_dir():
            include = [winsdk_include,
                       r"D:\dev\winsdk\include\um",
                       r"D:\dev\winsdk\include\shared",
                       msvc_include,
                       str(sdk / "usr" / "include")]
            env["INCLUDE"] = os.pathsep.join(include)
        crt = _first_existing(
            r"D:\dev\msvc\Microsoft_VC_14_29_16_11_CRT_x64_OneCore_Desktop_base_version_14_29_30156\Contents\VC\Tools\MSVC\14.29.30133\lib\onecore\x64",
        )
        if crt and Path(r"D:\dev\winsdk\lib\ucrt\x64").is_dir():
            env["LIB"] = os.pathsep.join([
                crt,
                r"D:\dev\winsdk\lib\ucrt\x64",
                r"D:\dev\winsdk\lib\um\x64",
            ])
    if work_dir is not None:
        env["PATH"] = str(work_dir) + os.pathsep + env.get("PATH", "")
    return env


def runtime_sources(installed: Path) -> list[str]:
    files = sorted(str(p) for p in (installed / "Sources" / "PraxoCore").rglob("*.swift"))
    if not files:
        raise RuntimeError("staged package missing runtime sources")
    return files


def test_sources(installed: Path) -> list[str]:
    files = sorted(str(p) for p in (installed / "Tests" / "PraxoCoreTests").glob("Spec04*.swift"))
    if not files:
        raise RuntimeError("staged package missing SPEC04 test sources")
    return files


def base_flags(env: dict[str, str]) -> list[str]:
    flags: list[str] = []
    if os.name == "nt":
        flags.append("-use-ld=lld")
        sdk = env.get("PRAXO_SWIFT_SDK") or env.get("SDKROOT")
        if sdk:
            flags += ["-sdk", sdk]
    return flags


def library_name(module: str) -> str:
    if os.name == "nt":
        return f"{module}.dll"
    if sys_platform() == "darwin":
        return f"lib{module}.dylib"
    return f"lib{module}.so"


def sys_platform() -> str:
    import sys
    return sys.platform


def compile_runtime(installed: Path, work: Path, env: dict[str, str],
                    log: list[str]) -> tuple[Path, Path]:
    work.mkdir(parents=True, exist_ok=True)
    swiftc = find_swiftc()
    out = work / library_name("PraxoCore")
    module_path = work / "PraxoCore.swiftmodule"
    cmd = [swiftc, *base_flags(env), "-emit-library", "-emit-module",
           "-enable-testing", "-module-name", "PraxoCore",
           "-emit-module-path", str(module_path), "-o", str(out),
           *runtime_sources(installed)]
    log.append(" ".join(cmd))
    proc = subprocess.run(cmd, cwd=str(work), env=env, stdin=subprocess.DEVNULL,
                          capture_output=True, text=True, errors="replace",
                          timeout=300)
    if proc.returncode != 0:
        raise RuntimeError(f"swiftc runtime build failed rc={proc.returncode}\n"
                           f"{proc.stdout[-4000:]}\n{proc.stderr[-4000:]}")
    return out, module_path


def compile_consumer_library(installed: Path, consumer_dir: Path, work: Path,
                             env: dict[str, str], log: list[str],
                             entry_name: str = "Entry.swift") -> Path:
    swiftc = find_swiftc()
    out = work / library_name("PraxoSpec04")
    module_path = work / "PraxoSpec04.swiftmodule"
    cmd = [swiftc, *base_flags(env), "-emit-library", "-emit-module",
           "-enable-testing", "-D", "PRAXO_NO_XCTEST",
           "-module-name", "PraxoSpec04",
           "-I", str(work), "-L", str(work), "-lPraxoCore",
           "-emit-module-path", str(module_path), "-o", str(out)]
    if os.name == "nt":
        cmd += ["-Xlinker", "/EXPORT:praxo_spec04_run"]
    else:
        cmd += ["-Xlinker", "-rpath", "-Xlinker", str(work)]
    cmd += [str(consumer_dir / entry_name), *test_sources(installed)]
    log.append(" ".join(cmd))
    proc = subprocess.run(cmd, cwd=str(consumer_dir), env=env,
                          stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, errors="replace", timeout=300)
    if proc.returncode != 0:
        raise RuntimeError(f"swiftc test library build failed rc={proc.returncode}\n"
                           f"{proc.stdout[-4000:]}\n{proc.stderr[:12000]}")
    return out


def compile_consumer_executable(installed: Path, consumer_dir: Path, work: Path,
                                env: dict[str, str], log: list[str],
                                entry_name: str = "main.swift") -> Path:
    swiftc = find_swiftc()
    out = work / ("consumer.exe" if os.name == "nt" else "consumer")
    module_path = work / "PraxoSpec04.swiftmodule"
    cmd = [swiftc, *base_flags(env), "-emit-executable",
           "-enable-testing", "-D", "PRAXO_NO_XCTEST",
           "-module-name", "PraxoSpec04",
           "-I", str(work), "-L", str(work), "-lPraxoCore",
           "-emit-module-path", str(module_path), "-o", str(out)]
    if os.name != "nt":
        cmd += ["-Xlinker", "-rpath", "-Xlinker", str(work)]
    cmd += [str(consumer_dir / entry_name), *test_sources(installed)]
    log.append(" ".join(cmd))
    proc = subprocess.run(cmd, cwd=str(consumer_dir), env=env,
                          stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, errors="replace", timeout=300)
    if proc.returncode != 0:
        raise RuntimeError(f"swiftc consumer executable build failed rc={proc.returncode}\n"
                           f"{proc.stdout[-4000:]}\n{proc.stderr[-4000:]}")
    return out


DLL_ENTRY = """import Foundation
@testable import PraxoCore

@_cdecl("praxo_spec04_run")
public func praxoSpec04Run() -> Int32 {
    do {
        _ = try Spec04Suites.runAll()
        return 0
    } catch {
        FileHandle.standardError.write(Data("SPEC04 SWIFT FAILURE: \\(error)\\n".utf8))
        return 1
    }
}
"""

EXE_ENTRY = """import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(WinSDK)
import WinSDK
#endif

do {
    _ = try Spec04Suites.runAll()
} catch {
    FileHandle.standardError.write(Data("SPEC04 SWIFT FAILURE: \\(error)\\n".utf8))
    exit(1)
}
"""

HOST_LOADER = """import ctypes
import os
import sys

symbol = sys.argv[3] if len(sys.argv) > 3 else "praxo_spec04_run"
if os.name == "nt":
    ctypes.CDLL(sys.argv[1], winmode=0)
    lib = ctypes.CDLL(sys.argv[2], winmode=0)
    fn = getattr(lib, symbol)
    fn.restype = ctypes.c_int
    raise SystemExit(fn())
else:
    ctypes.CDLL(sys.argv[1], mode=ctypes.RTLD_GLOBAL)
    lib = ctypes.CDLL(sys.argv[2])
    fn = getattr(lib, symbol)
    fn.restype = ctypes.c_int
    raise SystemExit(fn())
"""


def compile_conformance_library(installed: Path, consumer_dir: Path, work: Path,
                                env: dict[str, str], log: list[str],
                                version: str, runtime_work: Path | None = None) -> Path:
    swiftc = find_swiftc()
    runtime_work = runtime_work or work
    out = work / library_name("PraxoConformanceLocal")
    module_path = work / "PraxoConformanceLocal.swiftmodule"
    (consumer_dir / "Constants.swift").write_text(
        f"let praxoSpecVersion = \"{version}\"\n", encoding="utf-8")
    (consumer_dir / "ConformanceEntry.swift").write_text(
        """import Foundation
import PraxoCore

@_cdecl("praxo_conformance_run")
public func praxoConformanceRun() -> Int32 {
    let failures = runAll()
    if failures.isEmpty {
        print("all spec vectors passed")
        return 0
    }
    for failure in failures {
        FileHandle.standardError.write(Data((failure + "\\n").utf8))
    }
    return 1
}
""", encoding="utf-8")
    cmd = [swiftc, *base_flags(env), "-emit-library", "-emit-module",
           "-enable-testing", "-module-name", "PraxoConformanceLocal",
           "-I", str(runtime_work), "-L", str(runtime_work), "-lPraxoCore",
           "-emit-module-path", str(module_path), "-o", str(out)]
    if os.name == "nt":
        cmd += ["-Xlinker", "/EXPORT:praxo_conformance_run"]
    else:
        cmd += ["-Xlinker", "-rpath", "-Xlinker", str(runtime_work)]
    cmd += [
        str(installed / "Sources" / "PraxoConformance" / "CoreConformance.swift"),
        str(installed / "Sources" / "PraxoConformance" / "ConformanceRunner.swift"),
        str(consumer_dir / "Constants.swift"),
        str(consumer_dir / "ConformanceEntry.swift"),
    ]
    log.append(" ".join(cmd))
    proc = subprocess.run(cmd, cwd=str(consumer_dir), env=env,
                          stdin=subprocess.DEVNULL, capture_output=True,
                          text=True, errors="replace", timeout=300)
    if proc.returncode != 0:
        raise RuntimeError(f"swiftc conformance library build failed rc={proc.returncode}\n"
                           f"{proc.stdout[-4000:]}\n{proc.stderr[:12000]}")
    return out
