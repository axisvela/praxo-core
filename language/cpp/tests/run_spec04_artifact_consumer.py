from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
WINDOWS = os.name == "nt"

SUMMARY_MARKERS = [
    "governance common=11 skipped=1",
    "config manifest=40 scenarios=8",
    "configuration lifecycle=",
    "delegation traces=17",
    "delegation real Agent tests=",
    "legacy-0.3.0-isolation=1",
    "token=contract04-all-suites-passed",
    "governance=11 manifest=40 scenarios=8 traces=17",
]

CONSUMER_CPP_NAMES = [
    "contract04_config.cpp",
    "contract04_delegation.cpp",
    "contract04_delegation_agent.cpp",
    "contract04_governance.cpp",
    "contract04_lifecycle.cpp",
    "contract04_main.cpp",
]


def resolve_program(value: str | None, names: list[str], fallbacks: list[str]) -> str:
    if value:
        found = shutil.which(value)
        if found:
            return found
        p = Path(value)
        if p.is_file():
            return str(p.resolve())
        raise RuntimeError(f"tool not found from override: {value}")
    for fb in fallbacks:
        p = Path(fb)
        if p.is_file():
            return str(p.resolve())
    for name in names:
        found = shutil.which(name)
        if found:
            return found
    raise RuntimeError(f"none of {names} found on PATH")


def find_tools() -> dict[str, str]:
    cmake = resolve_program(
        os.environ.get("PRAXO_CMAKE") or os.environ.get("CMAKE"),
        ["cmake"],
        ["D:/dev/octave-11.3.0-w64/mingw64/bin/cmake.exe", "D:/dev/winlibs/mingw64/bin/cmake.exe"]
        if WINDOWS else [])
    if WINDOWS:
        cxx = resolve_program(
            os.environ.get("CXX"), ["g++"],
            ["D:/dev/winlibs/mingw64/bin/g++.exe"])
        bin_dir = Path(cxx).resolve().parent
        cc = str(bin_dir / "gcc.exe") if (bin_dir / "gcc.exe").is_file() else resolve_program(None, ["gcc"], [])
        make = str(bin_dir / "mingw32-make.exe") if (bin_dir / "mingw32-make.exe").is_file() else resolve_program(None, ["mingw32-make"], [])
        ar = str(bin_dir / "ar.exe") if (bin_dir / "ar.exe").is_file() else resolve_program(None, ["ar"], [])
    else:
        cxx = resolve_program(os.environ.get("CXX"), ["g++", "c++"], [])
        bin_dir = Path(cxx).resolve().parent
        cc = str(bin_dir / "gcc") if (bin_dir / "gcc").is_file() else resolve_program(None, ["gcc", "cc"], [])
        make = shutil.which("make") or ""
        ar = resolve_program(os.environ.get("AR"), ["ar"], [])
    return {"cmake": cmake, "cxx": cxx, "cc": cc, "make": make, "ar": ar, "bin_dir": str(bin_dir)}


def clean_env(tools: dict[str, str]) -> dict[str, str]:
    env = os.environ.copy()
    for k in ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy",
              "CPATH", "CPLUS_INCLUDE_PATH", "LIBRARY_PATH", "CMAKE_PREFIX_PATH"):
        env.pop(k, None)
    env["NO_PROXY"] = "*"
    env["PRAXO_DLL_DIR"] = tools["bin_dir"]
    if WINDOWS:
        env["PATH"] = tools["bin_dir"] + os.pathsep + env.get("PATH", "")
    return env


def run_cmd(args: list, cwd: Path, env: dict[str, str], timeout: int = 300) -> subprocess.CompletedProcess[str]:
    cmd = [str(a) for a in args]
    result = subprocess.run(cmd, cwd=str(cwd), env=env, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, errors="replace", timeout=timeout)
    return result


def must(args: list, cwd: Path, env: dict[str, str], timeout: int = 300) -> subprocess.CompletedProcess[str]:
    result = run_cmd(args, cwd, env, timeout)
    if result.returncode != 0:
        raise RuntimeError(
            f"command failed ({result.returncode}): {args}\n{result.stdout[-3000:]}\n{result.stderr[-5000:]}")
    return result


def generator_args(tools: dict[str, str], no_exe: bool, toolchain_file: Path | None) -> list[str]:
    args: list[str] = []
    if WINDOWS:
        args += ["-G", "MinGW Makefiles", "-DCMAKE_MAKE_PROGRAM=" + tools["make"]]
    if toolchain_file is not None:
        args.append("-DCMAKE_TOOLCHAIN_FILE=" + toolchain_file.as_posix())
    elif WINDOWS:
        args += ["-DCMAKE_CXX_COMPILER=" + tools["cxx"], "-DCMAKE_C_COMPILER=" + tools["cc"]]
    return args


def write_noexe_toolchain(path: Path, tools: dict[str, str], env: dict[str, str]) -> Path:
    ver_result = run_cmd([tools["cxx"], "-dumpfullversion"], path.parent, env)
    version = ver_result.stdout.strip() or "16.0.0"
    lines = []
    if WINDOWS:
        lines.append("set(CMAKE_SYSTEM_NAME Windows)")
    lines += [
        f'set(CMAKE_CXX_COMPILER "{Path(tools["cxx"]).as_posix()}")',
        f'set(CMAKE_C_COMPILER "{Path(tools["cc"]).as_posix()}")',
        "set(CMAKE_CXX_COMPILER_ID_RUN TRUE)",
        "set(CMAKE_CXX_COMPILER_ID GNU)",
        f"set(CMAKE_CXX_COMPILER_VERSION {version})",
        "set(CMAKE_CXX_STANDARD_COMPUTED_DEFAULT 17)",
        "set(CMAKE_CXX_EXTENSIONS_COMPUTED_DEFAULT ON)",
        "set(CMAKE_C_COMPILER_ID_RUN TRUE)",
        "set(CMAKE_C_COMPILER_ID GNU)",
        f"set(CMAKE_C_COMPILER_VERSION {version})",
        "set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)",
        "set(CMAKE_COMPILER_IS_GNUCXX 1)",
        "set(CMAKE_COMPILER_IS_GNUCC 1)",
    ]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return path


def assert_no_exe(base: Path, context: str) -> None:
    exes = [str(p) for p in base.rglob("*.exe")]
    if exes:
        raise AssertionError(f"unexpected .exe files {context}: {exes}")


def stage_package(temp: Path, tools: dict[str, str], env: dict[str, str], no_exe: bool) -> tuple[Path, Path]:
    jobs = "2" if no_exe else str(min(4, os.cpu_count() or 2))
    pkg_build = temp / "pkg-build"
    prefix = temp / "installed"
    tc = write_noexe_toolchain(temp / "noexe-toolchain.cmake", tools, env) if no_exe else None
    gen = generator_args(tools, no_exe, tc)
    configure = [
        tools["cmake"], "-S", ROOT, "-B", pkg_build, *gen,
        "-DBUILD_TESTING=OFF", "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_INSTALL_LIBDIR=lib",
    ]
    if no_exe:
        configure.append("-DCMAKE_POSITION_INDEPENDENT_CODE=ON")
    must(configure, temp, env)
    must([tools["cmake"], "--build", pkg_build, "--target", "praxo_cpp", "--parallel", jobs], temp, env, timeout=600)
    must([tools["cmake"], "--install", pkg_build, "--prefix", prefix, "--config", "Release"], temp, env)
    if no_exe:
        assert_no_exe(temp, "after staged package install")

    for rel in (
        "include/praxo/contract04.hpp",
        "include/praxo/contract04_config.hpp",
        "include/praxo/contract04_delegation.hpp",
        "include/praxo/contract04_governance.hpp",
        "include/praxo/portable_shared.hpp",
        "lib/cmake/praxo-cpp/praxo-cpp-config.cmake",
        "lib/cmake/praxo-cpp/praxo-cpp-config-version.cmake",
        "lib/libpraxo_cpp.a",
        "share/praxo-cpp/spec/contract-0.4.0/governance.json",
        "share/praxo-cpp/spec/contract-0.4.0/configuration.json",
        "share/praxo-cpp/spec/contract-0.4.0/config-manifest.json",
        "share/praxo-cpp/spec/contract-0.4.0/delegation.json",
        "share/praxo-cpp/spec/portable-config/v1.schema.json",
        "share/praxo-cpp/spec/portable-config/fixtures/manifest.json",
        "share/praxo-cpp/spec/portable-config/strict-numeric/manifest.json",
    ):
        p = prefix / rel
        if not p.is_file():
            raise AssertionError(f"installed package missing {rel}: {p}")
    resources = prefix / "share" / "praxo-cpp"
    tests = resources / "tests"
    for name in CONSUMER_CPP_NAMES:
        if not (tests / name).is_file():
            raise AssertionError(f"installed package missing test source {name}")
    if not (tests / "contract04_support.hpp").is_file():
        raise AssertionError("installed package missing contract04_support.hpp")
    return prefix, resources


def write_consumer(consumer_dir: Path, prefix: Path, no_exe: bool) -> None:
    consumer_dir.mkdir(parents=True, exist_ok=True)
    tests = prefix / "share" / "praxo-cpp" / "tests"
    sources = "\n".join(f'  "{(tests / name).as_posix()}"' for name in CONSUMER_CPP_NAMES)
    target_kind = "add_library(consumer SHARED" if no_exe else "add_executable(consumer"
    extra = ""
    if no_exe:
        extra = (
            "target_compile_definitions(consumer PRIVATE PRAXO_CONTRACT04_NO_MAIN)\n"
            "if(WIN32)\n"
            '  set_target_properties(consumer PROPERTIES PREFIX "" SUFFIX ".dll")\n'
            "endif()\n"
            'if(WIN32 AND CMAKE_CXX_COMPILER_ID STREQUAL "GNU")\n'
            "  target_link_options(consumer PRIVATE -static-libgcc -static-libstdc++ "
            "-Wl,-Bstatic -lwinpthread -Wl,-Bdynamic)\n"
            "endif()\n"
        )
    cmake = f"""cmake_minimum_required(VERSION 3.20)
project(praxo_spec04_consumer CXX)
find_package(praxo-cpp 0.24.0 EXACT CONFIG REQUIRED
    PATHS "{(prefix / 'lib' / 'cmake' / 'praxo-cpp').as_posix()}" NO_DEFAULT_PATH)
file(GENERATE OUTPUT "${{CMAKE_BINARY_DIR}}/origin.txt" CONTENT "$<TARGET_FILE:praxo::praxo_cpp>\\n$<TARGET_PROPERTY:praxo::praxo_cpp,INTERFACE_INCLUDE_DIRECTORIES>\\n")
{target_kind}
{sources}
)
target_include_directories(consumer PRIVATE "{(prefix / 'include').as_posix()}")
target_link_libraries(consumer PRIVATE praxo::praxo_cpp)
{extra}"""
    (consumer_dir / "CMakeLists.txt").write_text(cmake, encoding="utf-8")


def write_dll_host(temp: Path) -> Path:
    host = temp / "dll_host.py"
    host.write_text(
        "import ctypes, os, sys\n"
        "if os.name == 'nt':\n"
        "    d = os.environ.get('PRAXO_DLL_DIR')\n"
        "    if d and os.path.isdir(d):\n"
        "        os.add_dll_directory(d)\n"
        "lib = ctypes.CDLL(sys.argv[1])\n"
        "lib.praxo_contract04_run.argtypes = [ctypes.c_char_p]\n"
        "lib.praxo_contract04_run.restype = ctypes.c_int\n"
        "rc = lib.praxo_contract04_run(sys.argv[2].encode('utf-8'))\n"
        "sys.stdout.flush()\n"
        "sys.stderr.flush()\n"
        "sys.exit(rc)\n",
        encoding="utf-8")
    return host


def run_consumer_case(temp: Path, prefix: Path, resources: Path, tools: dict[str, str],
                      env: dict[str, str], no_exe: bool, label: str, expect_pass: bool,
                      marker: str = "", expected_stage: str = "build") -> Path | None:
    consumer = temp / f"consumer-{label}"
    build = consumer / "build"
    write_consumer(consumer, prefix, no_exe)
    jobs = "2" if no_exe else str(min(4, os.cpu_count() or 2))
    tc = temp / "noexe-toolchain.cmake" if no_exe else None
    gen = generator_args(tools, no_exe, tc)
    cfg = run_cmd([tools["cmake"], "-S", consumer, "-B", build, *gen,
                   "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_PREFIX_PATH=" + str(prefix)], temp, env)
    if cfg.returncode != 0:
        if expect_pass:
            raise RuntimeError(f"{label} configure failed:\n{cfg.stdout[-2000:]}\n{cfg.stderr[-3000:]}")
        combined = cfg.stdout + "\n" + cfg.stderr
        check_negative(combined, marker, label)
        print(f"negative control [{label}] failed as expected at configure", flush=True)
        return None

    origin_file = build / "origin.txt"
    if not origin_file.is_file():
        raise AssertionError(f"{label} origin.txt missing")
    origins = origin_file.read_text(encoding="utf-8").splitlines()
    library = Path(origins[0]).resolve()
    headers = origins[1] if len(origins) > 1 else ""
    if not library.is_file() or not library.is_relative_to(prefix):
        raise AssertionError(f"{label} library origin {library} not inside staged prefix {prefix}")
    resolved_prefix = prefix.resolve()
    header_path = Path(headers).resolve() if headers else None
    if header_path is None or not (header_path == resolved_prefix or header_path.is_relative_to(resolved_prefix)):
        raise AssertionError(f"{label} header origin {headers} not staged prefix {resolved_prefix}")
    for origin in origins[:2]:
        if str(REPO).lower() in origin.lower():
            raise AssertionError(f"{label} origin references repo checkout: {origin}")

    bld = run_cmd([tools["cmake"], "--build", build, "--parallel", jobs, "--config", "Release"], temp, env, timeout=600)
    if bld.returncode != 0:
        combined = bld.stdout + "\n" + bld.stderr
        if expect_pass:
            raise RuntimeError(f"{label} build failed:\n{bld.stdout[-2000:]}\n{bld.stderr[-5000:]}")
        if expected_stage == "configure":
            raise AssertionError(f"{label} expected configure failure, got build failure: {combined[-1500:]}")
        check_negative(combined, marker, label)
        print(f"negative control [{label}] failed as expected at build/link", flush=True)
        return None
    if not expect_pass:
        raise AssertionError(f"{label} unexpectedly built and linked despite omission")

    staged_spec = resources / "spec"
    run_cwd = temp / f"run-cwd-{label}"
    run_cwd.mkdir(parents=True, exist_ok=True)
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(staged_spec)
    if no_exe:
        dll = build / ("consumer.dll" if WINDOWS else "libconsumer.so")
        if not dll.is_file():
            matches = list(build.glob("*consumer*.dll")) or list(build.glob("*consumer*.so"))
            if matches:
                dll = matches[0]
        exe = dll
        assert_no_exe(temp, f"before no-exe consumer run {label}")
        r = run_cmd([sys.executable, "-u", write_dll_host(temp), str(exe), str(staged_spec)], run_cwd, run_env, timeout=300)
    else:
        exe = build / ("consumer.exe" if WINDOWS else "consumer")
        if not exe.is_file():
            matches = [p for p in build.glob("consumer*") if p.is_file()]
            if matches:
                exe = matches[0]
        r = run_cmd([str(exe), str(staged_spec)], run_cwd, run_env, timeout=300)
    out = r.stdout + "\n" + r.stderr
    if r.returncode != 0:
        raise AssertionError(f"{label} consumer run failed rc={r.returncode}:\n{r.stdout[-2000:]}\n{r.stderr[-3000:]}")
    for token in SUMMARY_MARKERS:
        if token not in r.stdout:
            raise AssertionError(f"{label} consumer stdout missing {token!r}:\n{r.stdout}")
    print(r.stdout.strip(), flush=True)
    print(f"isolated artifact origin verified: {library}", flush=True)
    return exe


def check_negative(combined: str, marker: str, label: str) -> None:
    low = combined.lower()
    if marker.startswith("LINK:"):
        reason_ok = ("undefined reference" in low or "undefined symbol" in low or "unresolved external" in low)
        symbol_ok = ("delegationmanager" in low or "contract04" in low)
        if not (reason_ok and symbol_ok):
            raise AssertionError(f"{label} failed without expected undefined delegation symbol:\n{combined[-2000:]}")
        return
    if marker and marker.lower() not in low:
        raise AssertionError(f"{label} failed for unexpected reason (missing {marker!r}):\n{combined[-2000:]}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true")
    args = parser.parse_args()
    no_exe = args.no_exe or os.environ.get("PRAXO_NO_EXE") == "1"
    tools = find_tools()
    with tempfile.TemporaryDirectory(
            prefix="praxo-cpp-spec04-",
            dir=os.environ.get("PRAXO_TEST_TEMP") or None) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise AssertionError(f"temp dir must be outside repo: {temp}")
        env = clean_env(tools)
        prefix, resources = stage_package(temp, tools, env, no_exe)
        first = run_consumer_case(temp, prefix, resources, tools, env, no_exe, "baseline", True)
        assert first is not None

        header = prefix / "include" / "praxo" / "contract04_delegation.hpp"
        saved_header = header.with_suffix(".hpp.omitted")
        header.rename(saved_header)
        try:
            run_consumer_case(temp, prefix, resources, tools, env, no_exe, "omit-header", False,
                              marker="contract04_delegation.hpp")
        finally:
            saved_header.rename(header)
        run_consumer_case(temp, prefix, resources, tools, env, no_exe, "header-restored", True)

        config_src = prefix / "share" / "praxo-cpp" / "tests" / "contract04_config.cpp"
        saved_src = config_src.with_suffix(".cpp.omitted")
        config_src.rename(saved_src)
        try:
            run_consumer_case(temp, prefix, resources, tools, env, no_exe, "omit-config-src", False,
                              marker="contract04_config.cpp", expected_stage="configure")
        finally:
            saved_src.rename(config_src)

        lib_a = prefix / "lib" / "libpraxo_cpp.a"
        listing = must([tools["ar"], "t", str(lib_a)], temp, env).stdout.splitlines()
        target_members = [m for m in listing if re.search(r"(^|/)contract04_delegation\.cpp\.(obj|o)$", m)]
        if not target_members:
            raise AssertionError(f"delegation object not found in archive members: {listing}")
        backup = temp / "libpraxo_cpp.a.bak"
        shutil.copy2(lib_a, backup)
        try:
            must([tools["ar"], "d", str(lib_a), *target_members], temp, env)
            after_del = must([tools["ar"], "t", str(lib_a)], temp, env).stdout.splitlines()
            if any(re.search(r"(^|/)contract04_delegation\.cpp\.(obj|o)$", m) for m in after_del):
                raise AssertionError("delegation object was not removed from archive")
            run_consumer_case(temp, prefix, resources, tools, env, no_exe, "omit-delegation-obj", False,
                              marker="LINK:", expected_stage="build")
        finally:
            shutil.copy2(backup, lib_a)
            backup.unlink()

        restored_lib = run_consumer_case(temp, prefix, resources, tools, env, no_exe, "final-restored", True)
        assert restored_lib is not None

        exes = [str(p) for p in temp.rglob("*.exe")]
        if no_exe:
            if exes:
                raise AssertionError(f"generated .exe files in no-exe mode: {exes}")
            generated_exe = 0
        else:
            consumer_bins = [p for p in temp.rglob("consumer") if p.is_file() and "build" in p.parts and p.parent == temp / p.relative_to(temp).parts[0] / "build"]
            exe_bins = [p for p in temp.rglob("consumer.exe") if p.is_file()]
            if WINDOWS:
                generated_exe = len(exe_bins)
            else:
                built = []
                for p in temp.glob("consumer-*/build"):
                    for name in ("consumer", "consumer.exe"):
                        cand = p / name
                        if cand.is_file():
                            built.append(cand)
                generated_exe = len(built)
                if generated_exe < 4:
                    raise AssertionError(f"expected native executables built from staged package, found {generated_exe}: {exes}")
            if exes and not WINDOWS and generated_exe == 0:
                raise AssertionError("no native executables found on CI artifact mode")
        mode_name = "no-exe" if no_exe else "native"
        print(f"artifact consumer passed: governance=11 manifest=40 scenarios=8 traces=17 "
              f"mode={mode_name} generatedExe={generated_exe} omission=3 restoration=2", flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
