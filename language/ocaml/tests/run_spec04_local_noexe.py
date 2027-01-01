"""Run OCaml SPEC 0.4.0 native suites locally without creating any .exe.

Compiles bytecode (.cmo) with ocamlc and links a non-custom .byte file that is
executed by ocamlrun. Never invokes -custom or the native linker locally.
"""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]

BASE_MODULES = [
    "praxo_types", "praxo_observation", "praxo_json", "praxo_toolcall", "praxo_portable_types",
    "praxo_portable_pattern", "praxo_schema", "praxo_manifest", "praxo_message",
    "praxo_provider_util", "praxo_openai", "praxo_anthropic", "praxo_gemini",
    "praxo_plugin", "praxo_runtime_text", "praxo_runtime", "praxo_middleware",
    "praxo_agent", "praxo_seams",
]

CONTRACT04_MODULES = [
    "praxo_contract04_json", "praxo_contract04_sha256", "praxo_contract04_diag",
    "praxo_contract04_schema", "praxo_contract04_lifecycle",
    "praxo_contract04_config_schema", "praxo_contract04_config_validate",
    "praxo_contract04_config_types", "praxo_contract04_config_preflight",
    "praxo_contract04_config_assembly", "praxo_contract04_delegation_input",
    "praxo_contract04_delegation_types", "praxo_contract04_delegation",
    "praxo_contract04_delegation_agent", "praxo_contract04",
]

SPEC04_TEST_MODULES = [
    "praxo_spec04_support", "praxo_spec04_governance",
    "praxo_spec04_configuration", "praxo_spec04_lifecycle",
    "praxo_spec04_delegation", "praxo_spec04_delegation_agent",
    "praxo_spec04_run", "praxo_spec04_tests",
]


def find_compiler() -> str:
    candidates = [
        os.environ.get("OCAMLC"),
        shutil.which("ocamlc-real"),
        shutil.which("ocamlc"),
        r"D:\dev\dkml\usr\bin\ocamlc-real.exe",
        r"D:\dev\dkml\desktop\bc\bin\ocamlc.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("OCaml compiler not found; set OCAMLC")


def find_runtime(compiler: str) -> str:
    candidates = [
        os.environ.get("OCAMLRUN"),
        shutil.which("ocamlrun"),
        str(Path(compiler).with_name("ocamlrun.exe" if os.name == "nt" else "ocamlrun")),
        str(Path(compiler).with_name("ocamlrun")),
        r"D:\dev\dkml\usr\bin\ocamlrun.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("ocamlrun not found; set OCAMLRUN")


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def find_vcvars() -> str | None:
    candidates = [os.environ.get("VCVARS")]
    for root in (
        r"C:\Program Files (x86)\Microsoft Visual Studio\2019",
        r"C:\Program Files\Microsoft Visual Studio\2022",
        r"C:\Program Files (x86)\Microsoft Visual Studio\2022",
    ):
        base = Path(root)
        if base.is_dir():
            for edition in base.iterdir():
                candidates.append(str(edition / "BuildTools/VC/Auxiliary/Build/vcvars64.bat"))
                candidates.append(str(edition / "Community/VC/Auxiliary/Build/vcvars64.bat"))
                candidates.append(str(edition / "Professional/VC/Auxiliary/Build/vcvars64.bat"))
                candidates.append(str(edition / "Enterprise/VC/Auxiliary/Build/vcvars64.bat"))
    candidates.append(
        r"C:\Program Files (x86)\Microsoft Visual Studio\2019\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
    )
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    return None


def find_flexlink(compiler: str) -> str | None:
    candidates = [
        os.environ.get("FLEXLINK"),
        shutil.which("flexlink"),
        str(Path(compiler).parent / "flexlink.exe"),
        str(Path(compiler).parent / "flexlink"),
        r"D:\dev\dkml\desktop\bc\bin\flexlink.exe",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    return None


def build_stub_library(compiler: str, stub: Path, work: Path, env: dict[str, str]) -> Path:
    ocamllib = env.get("OCAMLLIB", "")
    if os.name == "nt":
        flexlink = find_flexlink(compiler)
        vcvars = find_vcvars()
        if not flexlink or not vcvars:
            raise RuntimeError("MSVC vcvars64 and flexlink are required to build the OCaml stub DLL")
        obj = work / "praxo_plugin_io_stubs.obj"
        dll = work / "dllpraxo_plugin_io_stubs.dll"
        batch = work / "build_stub.bat"
        batch.write_text(
            "@echo off\r\n"
            f'call "{vcvars}" >nul\r\n'
            f'cl /nologo /MD /I "{ocamllib}" /c /Fo"{obj}" "{stub}" || exit /b 1\r\n'
            f'"{flexlink}" -chain msvc64 -o "{dll}" "{obj}" || exit /b 1\r\n',
            encoding="utf-8")
        run_checked(["cmd", "/d", "/c", str(batch)], work, env, timeout=180)
        if not dll.is_file():
            raise RuntimeError("OCaml stub DLL was not produced")
        return dll
    cc = os.environ.get("CC") or shutil.which("cc") or shutil.which("gcc")
    if not cc:
        raise RuntimeError("C compiler not found to build the OCaml stub shared library")
    dll = work / "dllpraxo_plugin_io_stubs.so"
    run_checked([cc, "-shared", "-fPIC", "-I", ocamllib, "-o", str(dll), str(stub)],
                work, env, timeout=180)
    return dll


def run_checked(cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 180) -> None:
    proc = subprocess.run(cmd, cwd=str(cwd), env=env, stdin=subprocess.DEVNULL,
                          timeout=timeout, capture_output=True, text=True, errors="replace")
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout[-4000:] + "\n" + proc.stderr[-4000:] + "\n")
        raise RuntimeError(f"command failed rc={proc.returncode}: {cmd[:3]}")


def main() -> int:
    compiler = find_compiler()
    runtime = find_runtime(compiler)
    env = clean_env()
    current_lib = env.get("OCAMLLIB", "")
    if not current_lib or not (Path(current_lib) / "stdlib.cmi").is_file():
        candidates = []
        where = subprocess.run([compiler, "-where"], env=env, stdin=subprocess.DEVNULL,
                               timeout=30, capture_output=True, text=True, errors="replace")
        if where.returncode == 0 and where.stdout.strip():
            candidates.append(where.stdout.strip().splitlines()[-1].strip())
        compiler_path = Path(compiler)
        for ancestor in [compiler_path.parent, *compiler_path.parents]:
            candidates.append(str(ancestor / "lib" / "ocaml"))
            candidates.append(str(ancestor / "desktop" / "bc" / "lib" / "ocaml"))
        candidates.append(r"D:\dev\dkml\desktop\bc\lib\ocaml")
        for candidate in candidates:
            if candidate and (Path(candidate) / "stdlib.cmi").is_file():
                env["OCAMLLIB"] = candidate
                break
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-ocaml-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        build = temp / "build"
        build.mkdir()
        src = PACKAGE / "src"
        tests = PACKAGE / "tests"

        def ocamlc(args: list[str]) -> None:
            run_checked([compiler, "-g", "-thread", *args], temp, env)

        def compile_interface(path: Path, name: str) -> None:
            ocamlc(["-c", "-I", str(build), "-o", str(build / (name + ".cmi")), str(path)])

        def compile_impl(path: Path, name: str) -> None:
            ocamlc(["-c", "-I", str(build), "-o", str(build / (name + ".cmo")), str(path)])

        compile_interface(src / "praxo_core.mli", "praxo_core")
        for module in BASE_MODULES:
            mli = src / (module + ".mli")
            if mli.is_file():
                compile_interface(mli, module)
            compile_impl(src / (module + ".ml"), module)
        compile_impl(src / "praxo_core.ml", "praxo_core")
        for module in ("praxo_portable_shared_validation", "praxo_portable_shared_config",
                       "praxo_portable_config"):
            compile_impl(src / "experimental" / (module + ".ml"), module)
        for module in ("praxo_candidate_contract", "praxo_candidate_support", "praxo_candidate_options"):
            compile_impl(src / (module + ".ml"), module)
        compile_interface(src / "praxo_candidate.mli", "praxo_candidate")
        compile_impl(src / "praxo_candidate.ml", "praxo_candidate")
        for module in CONTRACT04_MODULES:
            mli = src / (module + ".mli")
            if mli.is_file():
                compile_interface(mli, module)
            compile_impl(src / (module + ".ml"), module)
        for module in SPEC04_TEST_MODULES:
            compile_impl(tests / (module + ".ml"), module)

        objects: list[str] = []
        for module in (BASE_MODULES + ["praxo_core", "praxo_portable_shared_validation",
                        "praxo_portable_shared_config", "praxo_portable_config",
                        "praxo_candidate_contract", "praxo_candidate_support",
                        "praxo_candidate_options", "praxo_candidate"] + CONTRACT04_MODULES + SPEC04_TEST_MODULES):
            objects.append(str(build / (module + ".cmo")))
        bytecode = temp / "spec04_consumer.byte"
        stub_dll = build_stub_library(
            compiler, src / "praxo_plugin_io_stubs.c", temp, env)
        ocamlc(["-no-check-prims", "-dllib", str(stub_dll), "-o", str(bytecode),
                "-I", str(build), "unix.cma", "threads.cma", *objects])
        env["CAML_LD_LIBRARY_PATH"] = str(temp)
        env["PATH"] = str(temp) + os.pathsep + env.get("PATH", "")
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        proc = subprocess.run([runtime, str(bytecode)], cwd=str(temp), env=env,
                              stdin=subprocess.DEVNULL, timeout=300, capture_output=True,
                              text=True, errors="replace")
        sys.stdout.write(proc.stdout)
        if proc.returncode != 0:
            sys.stderr.write(proc.stderr)
            raise RuntimeError(f"OCaml spec04 local run failed rc={proc.returncode}")
        for marker in ("SPEC04-OCAML-PASS", "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
                       "config lifecycle/strictness tests=8", "legacy-isolation=1",
                       "token=spec04-ocaml-all-suites-passed"):
            if marker not in proc.stdout:
                raise RuntimeError(f"missing marker {marker!r}:\n{proc.stdout[-3000:]}")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("OCaml spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
