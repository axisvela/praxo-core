"""Run Delphi SPEC 0.4.0 native suites locally without creating any .exe.

Compiles the test units into a shared library (DLL on Windows, .so on Unix)
and runs the exported entry with Python ctypes.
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

LIBRARY_SOURCE = """\
library praxo_spec04_local;
{$mode objfpc}{$H+}
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, spec04_suites;

function praxo_spec04_run: Integer; cdecl;
begin
  try
    Result := PraxoSpec04RunAll('');
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'SPEC04 Delphi local failed: ', E.Message);
      Result := 1;
    end;
  end;
end;
exports praxo_spec04_run;
begin
  IsMultiThread := True;
end.
"""

HOST_SOURCE = """\
import ctypes
import os
import sys

lib = ctypes.CDLL(sys.argv[1], winmode=0 if os.name == 'nt' else 0)
lib.praxo_spec04_run.restype = ctypes.c_int
raise SystemExit(lib.praxo_spec04_run())
"""

MARKERS = [
    "SPEC04-DELPHI-PASS",
    "governance=11 manifest=40 scenarios=8 traces=17 realAgent=11",
    "config lifecycle/strictness tests=8",
    "legacy-isolation=1",
    "token=spec04-delphi-all-suites-passed",
]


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


def main() -> int:
    fpc = find_fpc()
    temp_parent = os.environ.get("PRAXO_TEST_TEMP")
    with tempfile.TemporaryDirectory(prefix="praxo-delphi-spec04-local-", dir=temp_parent) as tmp:
        temp = Path(tmp).resolve()
        build = temp / "build"
        build.mkdir()
        source = temp / "praxo_spec04_local.lpr"
        source.write_text(LIBRARY_SOURCE, encoding="utf-8")
        cmd = [
            fpc,
            "-Mobjfpc", "-Scghi", "-O2",
            f"-Fu{PACKAGE / 'src'}",
            f"-Fu{PACKAGE / 'tests'}",
            f"-FU{build}",
            f"-FE{build}",
        ]
        if os.name == "nt":
            cmd += ["-Px86_64", "-Twin64"]
        cmd.append(str(source))
        build_proc = subprocess.run(
            cmd, cwd=str(PACKAGE), env=clean_env(),
            stdin=subprocess.DEVNULL, capture_output=True, text=True,
            errors="replace", timeout=300,
        )
        if build_proc.returncode != 0:
            sys.stderr.write(build_proc.stdout[-4000:] + "\n" + build_proc.stderr[-4000:])
            raise RuntimeError(f"Delphi spec04 shared library build failed rc={build_proc.returncode}")
        candidates = list(build.glob("*.dll")) + list(build.glob("*.so"))
        if not candidates:
            raise RuntimeError("Delphi spec04 shared library output not found")
        library = candidates[0]
        host = temp / "host.py"
        host.write_text(HOST_SOURCE, encoding="utf-8")
        env = clean_env()
        env["PRAXO_SPEC_ROOT"] = str(REPO / "spec")
        run = subprocess.run(
            [sys.executable, "-u", str(host), str(library)],
            cwd=str(temp), env=env, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, errors="replace", timeout=300,
        )
        sys.stdout.write(run.stdout)
        if run.returncode != 0:
            sys.stderr.write(run.stderr)
            raise RuntimeError(f"Delphi spec04 local run failed rc={run.returncode}")
        for marker in MARKERS:
            if marker not in run.stdout:
                raise RuntimeError(f"Delphi spec04 local run missing marker {marker!r}")
        exes = list(temp.rglob("*.exe")) if os.name == "nt" else []
        exes += list((PACKAGE / "build").glob("*.exe"))
        if exes:
            raise RuntimeError(f"unexpected executable created locally: {exes}")
        print("Delphi spec04 local no-exe passed; generatedExe=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
