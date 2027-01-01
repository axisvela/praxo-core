"""Isolated packaged-artifact consumer acceptance for OCaml SPEC 0.4.0.

Default mode (GitHub CI): compiles and executes a native/custom native executable
with ocamlc -custom. --no-exe / PRAXO_NO_EXE=1: compiles .byte and runs with
ocamlrun, asserting no .exe is created locally.
"""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
PACKAGE = HERE.parent
REPO = PACKAGE.parents[1]
sys.path.insert(0, str(REPO))
sys.path.insert(0, str(HERE))

import run_spec04_local_noexe as local  # noqa: E402
from scripts.languages.ocaml import build_ocaml_package as ocaml_pkg  # noqa: E402

MARKERS = [
    "SPEC04-OCAML-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11 legacy-isolation=1",
    "config lifecycle/strictness tests=8",
    "token=spec04-ocaml-all-suites-passed",
]


def compile_case(compiler: str, runtime: str, installed: Path, temp: Path,
                 env: dict[str, str], mode: str, label: str,
                 expect_pass: bool) -> None:
    case = temp / ("case-" + label)
    build = case / "build"
    build.mkdir(parents=True)
    src = installed / "src"
    tests = installed / "tests"

    def ocamlc(args: list[str]) -> subprocess.CompletedProcess[str]:
        return subprocess.run([compiler, "-g", "-thread", *args], cwd=str(case),
                              env=env, stdin=subprocess.DEVNULL, timeout=300,
                              capture_output=True, text=True, errors="replace")

    def fail_compile(proc: subprocess.CompletedProcess[str], stage: str) -> None:
        if proc.returncode == 0:
            return
        combined = proc.stdout + "\n" + proc.stderr
        if expect_pass:
            raise RuntimeError(f"{label}: {stage} failed:\n{combined[-4000:]}")
        low = combined.lower()
        if not ("contract04_delegation" in low or "delegation" in low or
                "contract04" in low):
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n"
                               f"{combined[-2500:]}")
        print(f"negative control [{label}] failed as expected at compile", flush=True)

    # Compile every module fresh; omission detection relies on missing module errors.
    proc = ocamlc(["-c", "-I", str(build), "-o", str(build / "praxo_core.cmi"),
                   str(src / "praxo_core.mli")])
    fail_compile(proc, "core.mli")
    if proc.returncode != 0:
        return
    for module in local.BASE_MODULES:
        mli = src / (module + ".mli")
        if mli.is_file():
            proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmi")), str(mli)])
            fail_compile(proc, module + ".mli")
            if proc.returncode != 0:
                return
        proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmo")),
                       str(src / (module + ".ml"))])
        fail_compile(proc, module)
        if proc.returncode != 0:
            return
    proc = ocamlc(["-c", "-I", str(build), "-o", str(build / "praxo_core.cmo"),
                   str(src / "praxo_core.ml")])
    fail_compile(proc, "praxo_core")
    if proc.returncode != 0:
        return
    for module in ("praxo_portable_shared_validation", "praxo_portable_shared_config"):
        proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmo")),
                       str(src / (module + ".ml"))])
        fail_compile(proc, module)
        if proc.returncode != 0:
            return
    for module in ("praxo_candidate_contract", "praxo_candidate_support", "praxo_candidate_options"):
        proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmo")),
                       str(src / (module + ".ml"))])
        fail_compile(proc, module)
        if proc.returncode != 0:
            return
    proc = ocamlc(["-c", "-I", str(build), "-o", str(build / "praxo_candidate.cmi"),
                   str(src / "praxo_candidate.mli")])
    fail_compile(proc, "praxo_candidate.mli")
    if proc.returncode != 0:
        return
    proc = ocamlc(["-c", "-I", str(build), "-o", str(build / "praxo_candidate.cmo"),
                   str(src / "praxo_candidate.ml")])
    fail_compile(proc, "praxo_candidate")
    if proc.returncode != 0:
        return
    for module in local.CONTRACT04_MODULES:
        mli = src / (module + ".mli")
        if mli.is_file():
            proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmi")), str(mli)])
            fail_compile(proc, module + ".mli")
            if proc.returncode != 0:
                return
        proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmo")),
                       str(src / (module + ".ml"))])
        fail_compile(proc, module)
        if proc.returncode != 0:
            return
    for module in local.SPEC04_TEST_MODULES:
        proc = ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmo")),
                       str(tests / (module + ".ml"))])
        fail_compile(proc, module)
        if proc.returncode != 0:
            return
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly compiled")
    objects: list[str] = []
    for module in (local.BASE_MODULES + ["praxo_core", "praxo_portable_shared_validation",
                    "praxo_portable_shared_config",
                    "praxo_candidate_contract", "praxo_candidate_support",
                    "praxo_candidate_options", "praxo_candidate"] + local.CONTRACT04_MODULES + local.SPEC04_TEST_MODULES):
        objects.append(str(build / (module + ".cmo")))
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(installed / "tests" / "spec")
    if mode == "no-exe":
        stub_dll = local.build_stub_library(
            compiler, src / "praxo_plugin_io_stubs.c", case, env)
        bytecode = case / "spec04_consumer.byte"
        proc = ocamlc(["-no-check-prims", "-dllib", str(stub_dll), "-o", str(bytecode),
                       "-I", str(build), "unix.cma", "threads.cma", *objects])
        if proc.returncode != 0:
            raise RuntimeError(f"{label}: bytecode link failed:\n{proc.stderr[-3000:]}")
        run_env["CAML_LD_LIBRARY_PATH"] = str(case)
        run_env["PATH"] = str(case) + os.pathsep + run_env.get("PATH", "")
        run = subprocess.run([runtime, str(bytecode)], cwd=str(case), env=run_env,
                             stdin=subprocess.DEVNULL, timeout=300,
                             capture_output=True, text=True, errors="replace")
    else:
        stub_obj = build / "praxo_plugin_io_stubs.o"
        proc = subprocess.run([compiler, "-c", "-o", str(stub_obj),
                               str(src / "praxo_plugin_io_stubs.c")],
                              cwd=str(case), env=env, stdin=subprocess.DEVNULL,
                              timeout=120, capture_output=True, text=True, errors="replace")
        if proc.returncode != 0:
            raise RuntimeError(f"{label}: stub compile failed:\n{proc.stderr[-3000:]}")
        executable = case / "spec04_consumer"
        proc = subprocess.run([compiler, "-custom", str(stub_obj), "-thread", "-g",
                               "-o", str(executable), "-I", str(build),
                               "unix.cma", "threads.cma", *objects],
                              cwd=str(case), env=env, stdin=subprocess.DEVNULL,
                              timeout=300, capture_output=True, text=True, errors="replace")
        if proc.returncode != 0:
            raise RuntimeError(f"{label}: executable link failed:\n{proc.stderr[-3000:]}")
        run = subprocess.run([str(executable)], cwd=str(case), env=run_env,
                             stdin=subprocess.DEVNULL, timeout=300,
                             capture_output=True, text=True, errors="replace")
    combined = run.stdout + "\n" + run.stderr
    if run.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={run.returncode}:\n"
                           f"{combined[-5000:]}")
    for marker in MARKERS:
        if marker not in run.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n"
                               f"{run.stdout[-3000:]}")
    installed_norm = str(installed).replace("\\", "/").lower()
    lines = [line for line in run.stdout.splitlines() if "SPEC04 OCaml module=" in line]
    if not lines or installed_norm not in lines[0].replace("\\", "/").lower():
        raise RuntimeError(f"{label}: module origin is not staged package: {lines}")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in run.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    print(f"artifact consumer [{label}] passed: origin={lines[0].strip()}", flush=True)


def main() -> int:
    mode = "no-exe" if ("--no-exe" in sys.argv or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    compiler = local.find_compiler()
    runtime = local.find_runtime(compiler)
    env = local.clean_env()
    if not env.get("OCAMLLIB") or not (Path(env["OCAMLLIB"]) / "stdlib.cmi").is_file():
        where = subprocess.run([compiler, "-where"], env=env, stdin=subprocess.DEVNULL,
                               timeout=30, capture_output=True, text=True, errors="replace")
        candidates = [where.stdout.strip().splitlines()[-1].strip() if where.returncode == 0 and where.stdout.strip() else ""]
        compiler_path = Path(compiler)
        for ancestor in [compiler_path.parent, *compiler_path.parents]:
            candidates.extend([str(ancestor / "lib" / "ocaml"),
                               str(ancestor / "desktop" / "bc" / "lib" / "ocaml")])
        candidates.append(r"D:\dev\dkml\desktop\bc\lib\ocaml")
        for candidate in candidates:
            if candidate and (Path(candidate) / "stdlib.cmi").is_file():
                env["OCAMLLIB"] = candidate
                break
    version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    if version != "0.25.0":
        raise RuntimeError("unexpected OCaml VERSION")
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-ocaml-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed"
        ocaml_pkg.stage(installed, root=REPO)
        required = [
            "src/praxo_contract04.ml",
            "src/praxo_contract04_delegation.ml",
            "src/praxo_contract04_delegation_agent.ml",
            "src/praxo_contract04_config_assembly.ml",
            "src/praxo_core.mli",
            "tests/praxo_spec04_run.ml",
            "tests/praxo_spec04_tests.ml",
            "VERSION",
            "praxo-core.opam",
            "tests/spec/contract-0.4.0/governance.json",
            "tests/spec/contract-0.4.0/configuration.json",
            "tests/spec/contract-0.4.0/config-manifest.json",
            "tests/spec/contract-0.4.0/delegation.json",
            "tests/spec/portable-config/fixtures/manifest.json",
        ]
        for rel in required:
            if not (installed / rel).is_file():
                raise RuntimeError(f"canonical staged package missing {rel}")
        if 'let spec_version = "0.5.0"' not in (installed / "src" / "praxo_types.ml").read_text(encoding="utf-8"):
            raise RuntimeError("staged package SPEC version mismatch")
        compile_case(compiler, runtime, installed, temp, env, mode, "baseline", True)
        delegation = installed / "src" / "praxo_contract04_delegation.ml"
        saved = delegation.with_suffix(".ml.omitted")
        delegation.rename(saved)
        try:
            compile_case(compiler, runtime, installed, temp, env, mode, "omit-delegation", False)
        finally:
            saved.rename(delegation)
        compile_case(compiler, runtime, installed, temp, env, mode, "restored", True)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(f"SPEC04 OCaml artifact consumer passed: governance=11 manifest=40 "
              f"scenarios=8 traces=17 realAgent=11 mode={mode} omission=1 restoration=1 generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
