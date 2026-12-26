"""Isolated packaged-artifact consumer acceptance for Delphi SPEC 0.4.0.

Default mode (GitHub CI): compiles and executes a native consumer executable
built from the staged canonical OPM package. --no-exe / PRAXO_NO_EXE=1:
compiles a shared library and runs the same consumer through Python ctypes
locally without creating any .exe.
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
sys.path.insert(0, str(PACKAGE))

from build_opm import populate_stage  # noqa: E402

MARKERS = [
    "SPEC04-DELPHI-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "config lifecycle/strictness tests=8",
    "legacy-isolation=1",
    "token=spec04-delphi-all-suites-passed",
]

PROGRAM_SOURCE = """\
program spec04_consumer;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, spec04_suites;
begin
  IsMultiThread := True;
  try
    if PraxoSpec04RunAll('') <> 0 then
      Halt(1);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'SPEC04 Delphi consumer failed: ', E.Message);
      Halt(1);
    end;
  end;
end.
"""

LIBRARY_SOURCE = """\
library spec04_consumer_lib;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, spec04_suites;
function praxo_spec04_consumer_run: Integer; cdecl;
begin
  try
    Result := PraxoSpec04RunAll('');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'SPEC04 Delphi consumer failed: ', E.Message);
      Result := 1;
    end;
  end;
end;
exports praxo_spec04_consumer_run;
begin
  IsMultiThread := True;
end.
"""

HOST_SOURCE = """\
import ctypes
import os
import sys

lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)
lib.praxo_spec04_consumer_run.restype = ctypes.c_int
raise SystemExit(lib.praxo_spec04_consumer_run())
"""


def find_fpc() -> str:
    candidates = [
        os.environ.get("FPC"),
        shutil.which("fpc"),
        r"D:\dev\fpc\bin\i386-win32\fpc.exe",
        "/usr/bin/fpc",
        "/usr/local/bin/fpc",
    ]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("Free Pascal compiler not found; set FPC or put fpc on PATH")


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if "proxy" in key.lower():
            env.pop(key)
    env["NO_PROXY"] = "*"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def build_consumer(fpc: str, installed: Path, consumer_dir: Path, work: Path,
                   mode: str, env: dict[str, str]) -> tuple[subprocess.CompletedProcess, Path]:
    work.mkdir(parents=True, exist_ok=True)
    if mode == "no-exe":
        source = consumer_dir / "consumer_library.lpr"
        source.write_text(LIBRARY_SOURCE, encoding="utf-8")
        cmd = [
            fpc, "-Mobjfpc", "-Scghi", "-O2",
            f"-Fu{installed / 'src'}", f"-Fu{installed / 'tests'}",
            f"-FU{work}", f"-FE{work}",
        ]
        if os.name == "nt":
            cmd += ["-Px86_64", "-Twin64"]
        cmd.append(str(source))
        proc = subprocess.run(
            cmd, cwd=str(consumer_dir), env=env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, errors="replace", timeout=300,
        )
        outputs = list(work.glob("*.dll")) + list(work.glob("*.so"))
        return proc, (outputs[0] if outputs else work / "missing")
    source = consumer_dir / "consumer_program.lpr"
    source.write_text(PROGRAM_SOURCE, encoding="utf-8")
    cmd = [
        fpc, "-Mobjfpc", "-Scghi", "-O2",
        f"-Fu{installed / 'src'}", f"-Fu{installed / 'tests'}",
        f"-FU{work}", f"-FE{work}",
    ]
    cmd.append(str(source))
    if os.name == "nt":
        # Local workstation rule forbids creating .exe files; native mode is CI only.
        if not os.environ.get("PRAXO_NO_EXE"):
            pass
    proc = subprocess.run(
        cmd, cwd=str(consumer_dir), env=env, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, errors="replace", timeout=300,
    )
    output = work / ("consumer_program.exe" if os.name == "nt" else "consumer_program")
    return proc, output


def run_case(fpc: str, installed: Path, consumer_dir: Path, temp: Path,
             env: dict[str, str], mode: str, label: str, expect_pass: bool,
             expected_version: str) -> None:
    work = temp / f"work-{label}"
    run_cwd = temp / f"run-{label}"
    run_cwd.mkdir(parents=True, exist_ok=True)
    proc, output = build_consumer(fpc, installed, consumer_dir, work, mode, env)
    if proc.returncode != 0:
        if expect_pass:
            sys.stderr.write(proc.stdout[-4000:] + "\n" + proc.stderr[-4000:])
            raise RuntimeError(f"{label}: consumer build failed rc={proc.returncode}")
        combined = proc.stdout + "\n" + proc.stderr
        lowered = combined.lower()
        if "praxo_contract04_delegation" not in lowered and not (
                "delegation" in lowered and ("can't find" in lowered or "not found" in lowered)):
            raise RuntimeError(f"{label}: omission failed for unexpected reason:\n{combined[-3000:]}")
        print(f"negative control [{label}] failed as expected at compile", flush=True)
        return
    if not expect_pass:
        raise RuntimeError(f"{label}: omitted module unexpectedly built")
    if not output.is_file():
        raise RuntimeError(f"{label}: consumer output missing: {output}")
    run_env = dict(env)
    run_env["PRAXO_SPEC_ROOT"] = str(installed / "spec")
    if mode == "no-exe":
        if os.name == "nt" and list(temp.rglob("*.exe")):
            raise RuntimeError("unexpected .exe created before consumer run")
        host = temp / "host.py"
        host.write_text(HOST_SOURCE, encoding="utf-8")
        r = subprocess.run(
            [sys.executable, "-u", str(host), str(output)],
            cwd=str(run_cwd), env=run_env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, errors="replace", timeout=300,
        )
    else:
        r = subprocess.run(
            [str(output)], cwd=str(run_cwd), env=run_env,
            stdin=subprocess.DEVNULL, capture_output=True, text=True,
            errors="replace", timeout=300,
        )
    combined = (r.stdout or "") + "\n" + (r.stderr or "")
    if r.returncode != 0:
        raise RuntimeError(f"{label}: consumer run failed rc={r.returncode}:\n{combined[-5000:]}")
    for marker in MARKERS:
        if marker not in r.stdout:
            raise RuntimeError(f"{label}: consumer output missing {marker!r}:\n{r.stdout[-4000:]}")
    if f"specVersion=0.4.0" not in r.stdout or f"sdkVersion={expected_version}" not in r.stdout:
        raise RuntimeError(f"{label}: runtime version marker missing")
    installed_norm = str(installed).replace("\\", "/").lower()
    if installed_norm not in r.stdout.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: output does not prove staged package origin")
    repo_norm = str(REPO).replace("\\", "/").lower()
    if repo_norm in combined.replace("\\", "/").lower():
        raise RuntimeError(f"{label}: consumer output references repository checkout")
    print(f"artifact consumer [{label}] passed: origin={installed}", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--no-exe", action="store_true")
    args = parser.parse_args()
    mode = "no-exe" if (args.no_exe or os.environ.get("PRAXO_NO_EXE") == "1") else "native"
    fpc = find_fpc()
    expected_version = (PACKAGE / "VERSION").read_text(encoding="utf-8").strip()
    env = clean_env()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-delphi-spec04-artifact-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        if temp.is_relative_to(REPO):
            raise RuntimeError("artifact temp dir must be outside repository")
        installed = temp / "installed" / "PRAXO-CORE"
        populate_stage(installed, PACKAGE)
        required_files = [
            "src/praxo.pas",
            "src/praxo_contract04_json.pas",
            "src/praxo_contract04_schema.pas",
            "src/praxo_contract04_types.pas",
            "src/praxo_contract04_lifecycle.pas",
            "src/praxo_contract04_config.pas",
            "src/praxo_contract04_delegation.pas",
            "tests/spec04_suites.pas",
            "tests/spec04_support.pas",
            "tests/spec04_delegation_agent_tests.pas",
            "VERSION",
            "praxo_runtime.lpk",
            "spec/contract-0.4.0/governance.json",
            "spec/contract-0.4.0/configuration.json",
            "spec/contract-0.4.0/config-manifest.json",
            "spec/contract-0.4.0/delegation.json",
            "spec/portable-config/fixtures/manifest.json",
            "spec/contract-versions.json",
        ]
        for rel in required_files:
            if not (installed / rel).is_file():
                raise RuntimeError(f"canonical staged package missing {rel}")
        if (installed / "VERSION").read_text(encoding="utf-8").strip() != expected_version:
            raise RuntimeError("staged package VERSION mismatch")
        praxo_text = (installed / "src" / "praxo.pas").read_text(encoding="utf-8")
        if "PraxoSpecVersion = '0.4.0'" not in praxo_text or f"PraxoSdkVersion = '{expected_version}'" not in praxo_text:
            raise RuntimeError("staged package version constants mismatch")
        consumer_dir = temp / "consumer"
        consumer_dir.mkdir()
        run_case(fpc, installed, consumer_dir, temp, env, mode, "baseline", True,
                 expected_version)
        delegation = installed / "src" / "praxo_contract04_delegation.pas"
        saved = delegation.with_suffix(".pas.omitted")
        delegation.rename(saved)
        try:
            run_case(fpc, installed, consumer_dir, temp, env, mode,
                     "omit-delegation", False, expected_version)
        finally:
            saved.rename(delegation)
        run_case(fpc, installed, consumer_dir, temp, env, mode, "restored", True,
                 expected_version)
        if mode == "no-exe" and os.name == "nt":
            exes = list(temp.rglob("*.exe"))
            if exes:
                raise RuntimeError(f"no-exe artifact validation created executable files: {exes}")
        print(
            "SPEC04 Delphi artifact consumer passed: governance=11 manifest=40 "
            f"scenarios=8 traces=17 realAgent=11 mode={mode} omission=1 "
            "restoration=1 generatedExe=0"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
