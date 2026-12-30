"""Isolated staged-package consumer acceptance for Objective-C SPEC 0.4.0.

Default mode (GitHub CI on macOS): compiles and executes a native executable.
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
MSYS = Path(r"D:\dev\msys64\mingw64")
WINDOWS = os.name == "nt"

MARKERS = [
    "SPEC04-OBJC-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=10 lifecycle=5",
    "token=spec04-objc-all-suites-passed",
]


def find_tool(name: str, *, fallbacks: list[str] | None = None) -> str:
    candidates = [os.environ.get(name.upper()), shutil.which(name)]
    if fallbacks:
        candidates.extend(fallbacks)
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError(f"required tool {name} not found")


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    if WINDOWS and (MSYS / "bin").is_dir():
        env["PATH"] = str(MSYS / "bin") + ";" + env.get("PATH", "")
    return env


def stage_package(installed: Path) -> None:
    objc = installed / "objc-src"
    objc.mkdir(parents=True)
    for source in sorted((PACKAGE / "src").glob("Praxo*.h")) + sorted((PACKAGE / "src").glob("Praxo*.m")):
        if source.name.startswith("PraxoPluginProcess"):
            continue
        shutil.copy2(source, objc / source.name)
    tests = installed / "tests"
    tests.mkdir()
    for name in ("spec04.m", "spec04_lib.m"):
        shutil.copy2(PACKAGE / "tests" / name, tests / name)
    for name in ("VERSION", "CHANGELOG.md", "README.md", "LICENSE",
                 "PraxoCore.podspec", "api-snapshot.py"):
        source = PACKAGE / name
        if source.is_file():
            shutil.copy2(source, installed / name)
    for relative in ("spec/contract-0.4.0", "spec/portable-config"):
        source = REPO / relative
        target = installed / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(source, target)
    c_stage = installed / "vendor" / "c"
    shutil.copytree(REPO / "language" / "c" / "include", c_stage / "include")
    (c_stage / "src").mkdir(parents=True)
    for source in sorted((REPO / "language" / "c" / "src").iterdir()):
        if source.is_file() and source.name != "main.c":
            shutil.copy2(source, c_stage / "src" / source.name)


def build_c_archive(clang: str, ar: str, installed: Path, temp: Path,
                    env: dict[str, str]) -> Path:
    obj_dir = temp / "c-obj"
    obj_dir.mkdir()
    c_src = installed / "vendor" / "c" / "src"
    c_inc = installed / "vendor" / "c" / "include"
    sources = sorted(str(p) for p in c_src.glob("*.c"))
    cmd = [clang, "-std=c11", "-O1", "-c", "-I", str(c_inc), "-I", str(c_src),
           *sources]
    proc = subprocess.run(cmd, cwd=str(obj_dir), env=env, stdin=subprocess.DEVNULL,
                          timeout=420, capture_output=True, text=True, errors="replace")
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout[-3000:] + "\n" + proc.stderr[-5000:])
        raise RuntimeError("staged C dependency build failed")
    archive = temp / "libpraxo_core.a"
    objects = sorted(str(p) for p in obj_dir.glob("*.o"))
    link = subprocess.run([ar, "rcs", str(archive), *objects], cwd=str(temp), env=env,
                          stdin=subprocess.DEVNULL, timeout=120,
                          capture_output=True, text=True, errors="replace")
    if link.returncode != 0:
        sys.stderr.write(link.stdout[-2000:] + "\n" + link.stderr[-3000:])
        raise RuntimeError("staged C archive build failed")
    return archive


def objc_flags(clang: str) -> list[str]:
    flags = ["-fobjc-arc", "-fblocks"]
    if sys.platform != "darwin":
        flags += ["-fobjc-runtime=gnustep-2.0", "-fuse-ld=lld"]
    return flags


def runtime_link_flags(archive: Path) -> list[str]:
    flags = [str(archive)]
    if sys.platform == "darwin":
        flags += ["-framework", "Foundation", "-lm"]
    else:
        flags += ["-lgnustep-base", "-lobjc", "-lstdc++"]
        if WINDOWS:
            flags += ["-lws2_32", "-lbcrypt"]
        else:
            flags += ["-lm"]
    return flags


def build_consumer(clang: str, installed: Path, archive: Path, temp: Path,
                   env: dict[str, str], mode: str) -> tuple[subprocess.CompletedProcess[str], Path]:
    work = temp / ("work-" + mode)
    work.mkdir(parents=True, exist_ok=True)
    consumer = installed / "consumer"
    consumer.mkdir(exist_ok=True)
    (consumer / "consumer.m").write_text(
        "#import <Foundation/Foundation.h>\n"
        "#import \"PraxoCore.h\"\n"
        "extern void runSpec04Tests(NSString *specRoot, void (*check)(BOOL, NSString *));\n"
        "static NSUInteger failures = 0;\n"
        "static void localCheck(BOOL ok, NSString *message) {\n"
        "    if (!ok) { failures++; fprintf(stderr, \"SPEC04 FAIL %s\\n\", message.UTF8String ?: \"\"); }\n"
        "}\n"
        "#if defined(PRAXO_CONSUMER_LIB)\n"
        "#if defined(_WIN32)\n"
        "__declspec(dllexport)\n"
        "#endif\n"
        "int objc_consumer_run(const char *spec) {\n"
        "    @autoreleasepool {\n"
        "        failures = 0;\n"
        "        NSString *root = spec != NULL && spec[0] != '\\0' ? [NSString stringWithUTF8String:spec]\n"
        "            : [NSString stringWithUTF8String:getenv(\"PRAXO_SPEC_ROOT\") ?: \"\"];\n"
        "        runSpec04Tests(root ?: @\"\", localCheck);\n"
        "        return failures == 0 ? 0 : 1;\n"
        "    }\n"
        "}\n"
        "#else\n"
        "int main(int argc, const char *argv[]) {\n"
        "    @autoreleasepool {\n"
        "        NSString *root = argc > 1 ? [NSString stringWithUTF8String:argv[1]]\n"
        "            : [NSString stringWithUTF8String:getenv(\"PRAXO_SPEC_ROOT\") ?: \"\"];\n"
        "        runSpec04Tests(root ?: @\"\", localCheck);\n"
        "        return failures == 0 ? 0 : 1;\n"
        "    }\n"
        "}\n"
        "#endif\n",
        encoding="utf-8",
    )
    sources = sorted(str(p) for p in (installed / "objc-src").glob("*.m"))
    sources += [str(installed / "tests" / "spec04.m"), str(consumer / "consumer.m")]
    common = [clang, *objc_flags(clang), "-I", str(installed / "objc-src"),
              "-I", str(installed / "vendor" / "c" / "include")]
    if mode == "no-exe":
        out = work / ("consumer.dll" if WINDOWS else "libconsumer.so")
        cmd = common + ["-shared", "-DPRAXO_CONSUMER_LIB", "-o", str(out),
                        *sources, *runtime_link_flags(archive)]
    else:
        out = work / ("consumer.exe" if WINDOWS else "consumer")
        cmd = common + ["-o", str(out), *sources, *runtime_link_flags(archive)]
    proc = subprocess.run(cmd, cwd=str(work), env=env, stdin=subprocess.DEVNULL,
                          timeout=420, capture_output=True, text=True, errors="replace")
    return proc, out


def run_case(clang: str, installed: Path, archive: Path, temp: Path,
             env: dict[str, str], mode: str, label: str, expect_pass: bool) -> None:
    case_dir = temp / ("case-" + label)
    case_dir.mkdir()
    proc, out = build_consumer(clang, installed, archive, case_dir, env, mode)
    if proc.returncode != 0:
        if expect_pass:
            sys.stderr.write(proc.stdout[-3000:] + "\n" + proc.stderr[-5000:])
            raise RuntimeError(f"{label}: consumer build failed rc={proc.returncode}")
        combined = proc.stdout + "\n" + proc.stderr
        lowered = combined.lower()
        if not ("delegation" in lowered or "contract04" in lowered or
                "undefined symbol" in lowered):
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n"
                               f"{combined[-2000:]}")
        print(f"negative control [{label}] failed as expected at compile/link", flush=True)
        return
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly built")
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
    if mode == "no-exe":
        if WINDOWS and list(temp.rglob("*.exe")):
            raise RuntimeError("unexpected .exe created before consumer run")
        host = temp / "host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "if os.name == 'nt':\n"
            "    for d in sys.argv[2:]:\n"
            "        if d and os.path.isdir(d):\n"
            "            os.add_dll_directory(d)\n"
            "lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)\n"
            "fn = lib.objc_consumer_run\n"
            "fn.argtypes = [ctypes.c_char_p]\n"
            "fn.restype = ctypes.c_int\n"
            "raise SystemExit(fn(os.environ['PRAXO_SPEC_ROOT'].encode('utf-8')))\n",
            encoding="utf-8",
        )
        run = subprocess.run([sys.executable, "-u", str(host), str(out),
                              str(MSYS / "bin") if WINDOWS else ""],
                             cwd=str(case_dir), env=run_env, stdin=subprocess.DEVNULL,
                             timeout=300, capture_output=True, text=True, errors="replace")
    else:
        run = subprocess.run([str(out), str(installed / "spec")],
                             cwd=str(case_dir), env=run_env, stdin=subprocess.DEVNULL,
                             timeout=300, capture_output=True, text=True, errors="replace")
    combined = run.stdout + "\n" + run.stderr
    if run.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={run.returncode}:\n"
                           f"{combined[-5000:]}")
    for marker in MARKERS:
        if marker not in run.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n"
                               f"{run.stdout[-3000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    module_lines = [line for line in run.stdout.splitlines()
                    if "SPEC04 ObjC module=" in line]
    if not module_lines or installed_norm not in module_lines[0].replace("\\", "/").lower():
        raise RuntimeError(f"{label}: module origin is not staged package: {module_lines}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in run.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    print(f"artifact consumer [{label}] passed: origin={module_lines[0].strip()}", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true")
    args = parser.parse_args()
    mode = "no-exe" if (args.no_exe or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    clang = find_tool("clang", fallbacks=[str(MSYS / "bin" / "clang.exe")])
    ar = find_tool("ar", fallbacks=[str(MSYS / "bin" / "ar.exe")])
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if not version:
        raise RuntimeError("empty Objective-C VERSION")
    env = clean_env()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-objc-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        installed.mkdir()
        stage_package(installed)
        required = [
            "objc-src/PraxoContract04.h",
            "objc-src/PraxoContract04Config.m",
            "objc-src/PraxoContract04Assembly.m",
            "objc-src/PraxoContract04AssemblyAgent.m",
            "objc-src/PraxoContract04Support.m",
            "objc-src/PraxoContract04Delegation.m",
            "tests/spec04.m",
            "VERSION",
            "PraxoCore.podspec",
            "spec/contract-0.4.0/governance.json",
            "spec/contract-0.4.0/configuration.json",
            "spec/contract-0.4.0/config-manifest.json",
            "spec/contract-0.4.0/delegation.json",
            "spec/portable-config/fixtures/manifest.json",
        ]
        for rel in required:
            if not (installed / rel).is_file():
                raise RuntimeError(f"canonical staged package missing {rel}")
        podspec_text = (installed / "PraxoCore.podspec").read_text(encoding="utf-8")
        if f's.version          = "{version}"' not in podspec_text:
            raise RuntimeError("staged podspec version mismatch")
        archive = build_c_archive(clang, ar, installed, temp, env)
        run_case(clang, installed, archive, temp, env, mode, "baseline", True)
        delegation = installed / "objc-src" / "PraxoContract04Delegation.m"
        saved = delegation.with_suffix(".m.omitted")
        delegation.rename(saved)
        try:
            run_case(clang, installed, archive, temp, env, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        run_case(clang, installed, archive, temp, env, mode, "restored", True)
        if mode == "no-exe" and WINDOWS:
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(f"SPEC04 Objective-C artifact consumer passed: governance=11 manifest=40 "
              f"scenarios=8 traces=17 realAgent=10 lifecycle=5 mode={mode} "
              f"omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
