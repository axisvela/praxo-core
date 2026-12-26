"""Run all Fortran native test suites locally as shared-library entry points (zero .exe)."""
from __future__ import annotations

import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

TESTS_DIR = Path(__file__).resolve().parent
PACKAGE = TESTS_DIR.parent
sys.path.insert(0, str(PACKAGE))
sys.path.insert(0, str(TESTS_DIR))

import conformance  # noqa: E402
import run_spec04_local_noexe as local04  # noqa: E402

BASE_SUITES = [
    ("core-tests", "tests/run.f90"),
    ("json-tests", "tests/json.f90"),
    ("contract-tests", "tests/contracts.f90"),
    ("pattern-tests", "tests/pattern.f90"),
    ("provider-tests", "tests/providers.f90"),
    ("harmovela-tests", "tests/harmovela.f90"),
    ("kelivela-tests", "tests/kelivela.f90"),
    ("mcp-tests", "tests/mcp.f90"),
    ("otel-tests", "tests/otel.f90"),
    ("retriever-tests", "tests/retriever.f90"),
    ("delegation-tests", "tests/delegation.f90"),
    ("governance-tests", "tests/governance.f90"),
    ("selection-tests", "tests/selection.f90"),
    ("candidate-tests", "tests/candidate.f90"),
    ("execution-tests", "tests/execution.f90"),
    ("portable-config-tests", "tests/portable_config_tests.f90"),
    ("representative-chain-tests", "tests/representative_chain.f90"),
    ("spec04-tests", "tests/spec04.f90"),
]


def to_entry(source_text: str, entry: str) -> str:
    lines = source_text.splitlines()
    out = []
    replaced_start = False
    replaced_end = False
    for line in lines:
        if not replaced_start and re.match(r"^\s*program\s+\w+\s*$", line, re.I):
            out.append(f"subroutine {entry}() bind(C, name='{entry}')")
            replaced_start = True
            continue
        if replaced_start and re.match(r"^\s*end\s+program\b.*$", line, re.I):
            out.append("end subroutine")
            replaced_end = True
            continue
        out.append(line)
    if not (replaced_start and replaced_end):
        raise RuntimeError(f"could not convert program unit for {entry}")
    return "\n".join(out) + "\n"


def main() -> int:
    fc = local04.find_fc()
    env = local04.clean_env(fc)
    extra_libs = ["-L", str((PACKAGE / "build" / "re2-install" / "lib").resolve()), "-lpraxo_re2"]
    temp_parent = os.environ.get("PRAXO_TEST_TEMP") or None
    with tempfile.TemporaryDirectory(prefix="praxo-fortran-regression-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        fixtures = temp / "fixtures.f90"
        conformance.generate(PACKAGE, fixtures)

        src_sources = local04.package_sources(PACKAGE)
        support = [PACKAGE / "tests" / "doubles.f90", PACKAGE / "tests" / "portable_config.f90"]
        mod_dir = temp / "mod"
        mod_dir.mkdir(parents=True, exist_ok=True)
        objects: list[str] = []
        idx = 0
        for source in [*src_sources, *support]:
            target = temp / f"obj_{idx:03d}.o"
            idx += 1
            cmd = [fc, *local04.FLAGS, "-c", "-fPIC", "-J", str(mod_dir), "-I", str(mod_dir),
                   "-o", str(target), str(source)]
            p = subprocess.run(cmd, cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
                               capture_output=True, text=True, errors="replace", timeout=180)
            if p.returncode != 0 or (p.stdout + p.stderr).strip():
                raise RuntimeError(f"compile failed {source}:\n{p.stdout}\n{p.stderr}")
            objects.append(str(target))

        suites = list(BASE_SUITES)
        suites.insert(3, ("fixture-tests", str(fixtures)))
        entries: list[tuple[str, str]] = []
        for name, rel in suites:
            source_path = Path(rel) if os.path.isabs(rel) else (PACKAGE / rel)
            slug = name.replace("-", "_")
            entry = f"praxo_suite_{slug}_run"
            wrapper = temp / f"wrap_{slug}.f90"
            wrapper.write_text(to_entry(source_path.read_text(encoding="utf-8"), entry), encoding="utf-8", newline="\n")
            target = temp / f"wrap_{slug}.o"
            p = subprocess.run([fc, *local04.FLAGS, "-c", "-fPIC", "-J", str(mod_dir), "-I", str(mod_dir),
                                "-o", str(target), str(wrapper)],
                               cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
                               capture_output=True, text=True, errors="replace", timeout=180)
            if p.returncode != 0 or (p.stdout + p.stderr).strip():
                raise RuntimeError(f"wrapper compile failed for {name}:\n{p.stdout}\n{p.stderr}")
            objects.append(str(target))
            entries.append((name, entry))

        dll = temp / ("fortran_all_suites.dll" if os.name == "nt" else "libfortran_all_suites.so")
        link = [fc, "-shared", "-o", str(dll), *objects, *extra_libs]
        p = subprocess.run(link, cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, errors="replace", timeout=180)
        if p.returncode != 0:
            raise RuntimeError(f"DLL link failed:\n{p.stdout}\n{p.stderr}")

        host = temp / "suite_host.py"
        host.write_text(
            "import ctypes, os, sys\n"
            "dll, entry, re2_lib = sys.argv[1], sys.argv[2], sys.argv[3]\n"
            "dirs = sys.argv[4:]\n"
            "if os.name == 'nt':\n"
            "    for d in dirs:\n"
            "        os.add_dll_directory(d)\n"
            "    os.environ['PATH'] = ';'.join(dirs) + ';' + os.environ.get('PATH', '')\n"
            "ctypes.CDLL(re2_lib, winmode=0 if os.name == 'nt' else 0)\n"
            "lib = ctypes.CDLL(dll, winmode=0 if os.name == 'nt' else 0)\n"
            "fn = getattr(lib, entry)\n"
            "fn.restype = None\n"
            "fn()\n"
            "sys.stdout.flush()\n"
            "sys.stderr.flush()\n",
            encoding="utf-8",
        )
        re2_lib, re2_dir = local04.re2_paths(fc)
        search_dirs = [str(Path(fc).parent), str(re2_dir), str(temp)]
        run_env = dict(env)
        run_env["PRAXO_SPEC_ROOT"] = str(local04.REPO / "spec")
        if os.name == "nt":
            run_env["PATH"] = ";".join(search_dirs) + ";" + run_env.get("PATH", "")
        else:
            run_env["LD_LIBRARY_PATH"] = ":".join([str(re2_dir), str(Path(fc).parent)])

        passed = 0
        failed = 0
        for name, entry in entries:
            r = subprocess.run([sys.executable, "-u", str(host), str(dll), entry, re2_lib, *search_dirs],
                               cwd=str(temp), env=run_env, stdin=subprocess.DEVNULL,
                               capture_output=True, text=True, errors="replace", timeout=120)
            ok = r.returncode == 0
            print(f"[{'PASS' if ok else 'FAIL'}] {name} rc={r.returncode} | {r.stdout.strip().splitlines()[-1] if r.stdout.strip() else ''}")
            if not ok:
                failed += 1
                sys.stdout.write(r.stdout[-2000:])
                sys.stderr.write(r.stderr[-2000:])
            else:
                passed += 1
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        if exes:
            raise RuntimeError(f"unexpected .exe files created: {exes}")
        print(f"Fortran regression suites no-exe summary: passed={passed} failed={failed} generatedExe=0")
        return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
