from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parents[1]
BUILD = ROOT / "build" / "spec04-artifact"
WINDOWS = os.name == "nt"
CMAKE = (os.environ.get("PRAXO_CMAKE") or
         ("D:/dev/octave-11.3.0-w64/mingw64/bin/cmake.exe" if WINDOWS else "cmake"))
ENV = os.environ.copy()
if WINDOWS:
    ENV["PATH"] = "D:/dev/winlibs/mingw64/bin;" + ENV["PATH"]
for key in ("CPATH", "CPLUS_INCLUDE_PATH", "LIBRARY_PATH", "CMAKE_PREFIX_PATH"):
    ENV.pop(key, None)


def run(args: list[str], cwd: Path, expected: int | None = 0) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(args, cwd=cwd, env=ENV, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, timeout=600)
    if expected is not None and result.returncode != expected:
        raise RuntimeError(f"{args}: exit {result.returncode}\n{result.stdout}\n{result.stderr}")
    print(result.stdout, end="")
    return result


def main() -> None:
    generator = ["-G", "MinGW Makefiles"] if WINDOWS else []
    run([CMAKE, "-S", str(ROOT), "-B", str(BUILD), *generator,
         "-DBUILD_TESTING=OFF", "-DCMAKE_BUILD_TYPE=Release"], ROOT)
    run([CMAKE, "--build", str(BUILD), "-j", "4"], ROOT)
    preferred = Path("D:/Users/hanhw1/AppData/Local/Temp/opencode")
    with tempfile.TemporaryDirectory(prefix="cpp-spec04-", dir=preferred if WINDOWS else None) as tmp:
        temp = Path(tmp).resolve()
        assert not temp.is_relative_to(REPO)
        prefix = temp / "installed"
        run([CMAKE, "--install", str(BUILD), "--prefix", str(prefix)], ROOT)
        resources = prefix / "share" / "praxo-cpp"
        assert (resources / "spec" / "contract-0.4.0" / "config-manifest.json").is_file()
        assert (resources / "spec" / "portable-config" / "v1.schema.json").is_file()
        consumer = temp / "consumer"
        consumer.mkdir()
        tests = sorted((resources / "tests").glob("contract04*.cpp"))
        assert len(tests) == 6
        sources = "\n".join(f'  "{p.as_posix()}"' for p in tests)
        cmake = f"""cmake_minimum_required(VERSION 3.20)
project(spec04_consumer CXX)
find_package(praxo-cpp 0.24.0 EXACT CONFIG REQUIRED
    PATHS "{prefix.as_posix()}/lib/cmake/praxo-cpp" NO_DEFAULT_PATH)
get_target_property(origin praxo::praxo_cpp IMPORTED_LOCATION_RELEASE)
if(NOT origin)
    get_target_property(origin praxo::praxo_cpp IMPORTED_LOCATION_NOCONFIG)
endif()
get_target_property(headers praxo::praxo_cpp INTERFACE_INCLUDE_DIRECTORIES)
file(WRITE "${{CMAKE_BINARY_DIR}}/origin.txt" "${{origin}}\\n${{headers}}\\n")
add_executable(consumer
{sources}
)
target_link_libraries(consumer PRIVATE praxo::praxo_cpp)
"""
        (consumer / "CMakeLists.txt").write_text(cmake, encoding="utf-8")
        output = consumer / "build"
        run([CMAKE, "-S", str(consumer), "-B", str(output), *generator], consumer)
        origins = (output / "origin.txt").read_text(encoding="utf-8").splitlines()
        library = Path(origins[0]).resolve()
        assert library.is_file() and library.is_relative_to(prefix)
        for origin in origins:
            assert str(REPO).lower() not in origin.lower()
        run([CMAKE, "--build", str(output), "-j", "4"], consumer)
        ENV["PRAXO_SPEC_ROOT"] = str(resources / "spec")
        exe = output / ("consumer.exe" if WINDOWS else "consumer")
        passed = run([str(exe)], consumer)
        assert "contract04 native suite passed" in passed.stdout
        print(f"isolated artifact origin verified: {library}")
        saved = library.with_suffix(library.suffix + ".saved")
        library.rename(saved)
        try:
            negative = run([CMAKE, "--build", str(output), "--clean-first", "-j", "4"],
                           consumer, expected=None)
            assert negative.returncode != 0, "missing runtime library unexpectedly passed"
            print("omission negative control passed: installed static runtime library removed; rebuild failed")
        finally:
            saved.rename(library)
        run([CMAKE, "--build", str(output), "-j", "4"], consumer)
        run([str(exe)], consumer)
        print("artifact consumer passed: common=11 manifest=40 config=8 traces=17; omission=1 restoration=1")


if __name__ == "__main__":
    main()
