"""Run OCaml SPEC 0.5.0 correlation suites locally without creating any .exe."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PACKAGE = Path(__file__).resolve().parents[1]
REPO = PACKAGE.parents[1]
MODULES = [
    "praxo_types", "praxo_json",
    "praxo_correlation_types", "praxo_correlation_state",
    "praxo_correlation_propagation", "praxo_correlation_mapping",
    "praxo_correlation",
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


def run_checked(cmd: list[str], cwd: Path, env: dict[str, str], timeout: int = 180) -> None:
    proc = subprocess.run(cmd, cwd=str(cwd), env=env, stdin=subprocess.DEVNULL,
                          timeout=timeout, capture_output=True, text=True, errors="replace")
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout[-4000:] + "\n" + proc.stderr[-4000:] + "\n")
        raise RuntimeError(f"command failed rc={proc.returncode}: {cmd[:3]}")


def main() -> int:
    compiler = find_compiler()
    runtime = find_runtime(compiler)
    env = os.environ.copy()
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
    with tempfile.TemporaryDirectory(prefix="praxo-ocaml-spec05-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        build = temp / "build"
        build.mkdir()
        src = PACKAGE / "src"
        tests = PACKAGE / "tests"

        def ocamlc(args: list[str]) -> None:
            run_checked([compiler, "-g", *args], temp, env)

        for module in MODULES:
            mli = src / (module + ".mli")
            if mli.is_file():
                ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmi")), str(mli)])
            ocamlc(["-c", "-I", str(build), "-o", str(build / (module + ".cmo")),
                    str(src / (module + ".ml"))])
        for test_module in ("praxo_spec05_support", "praxo_spec05_cor",
                            "praxo_spec05_correlation"):
            ocamlc(["-c", "-I", str(build), "-o",
                    str(build / (test_module + ".cmo")),
                    str(tests / (test_module + ".ml"))])
        objects = [str(build / (module + ".cmo")) for module in MODULES]
        objects += [str(build / (name + ".cmo")) for name in
                    ("praxo_spec05_support", "praxo_spec05_cor", "praxo_spec05_correlation")]
        bytecode = temp / "spec05_consumer.byte"
        ocamlc(["-o", str(bytecode), "-I", str(build), *objects])
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        proc = subprocess.run([runtime, str(bytecode)], cwd=str(temp), env=env,
                              stdin=subprocess.DEVNULL, timeout=180, capture_output=True,
                              text=True, errors="replace")
        sys.stdout.write(proc.stdout)
        if proc.returncode != 0:
            sys.stderr.write(proc.stderr)
            raise RuntimeError(f"OCaml spec05 local run failed rc={proc.returncode}")
        for marker in ("SPEC05-OCAML-PASS", "vectors=56", "cor=24"):
            if marker not in proc.stdout:
                raise RuntimeError(f"missing marker {marker!r}:\n{proc.stdout[-3000:]}")
        if os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("OCaml spec05 local no-exe passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
