from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
ZIP = ROOT / "build" / "opm" / "PRAXO-CORE.zip"
sys.path.insert(0, str(ROOT))
from build_opm import DESCRIPTOR, validate_package

CONSUMER = r"""
program consumer;
{$mode objfpc}{$H+}

uses SysUtils, fpjson, praxo, praxo_agent, praxo_candidate,
  praxo_candidate_types, praxo_candidate_errors;

type
  THost = class(TPraxoAgentHost)
  public
    Calls: Integer;
    Invocations: Integer;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

var
  AllowAll: Boolean;

function Authorize(const Kind, ToolName: UTF8String;
  Arguments: TJSONObject): Boolean;
begin
  Result := AllowAll;
end;

function THost.Generate(Messages: TJSONArray): TJSONObject;
begin
  Inc(Calls);
  if Calls = 1 then
    Result := TJSONObject(PraxoParseJSON('{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{"text":"hi"}}]}'))
  else
    Result := TJSONObject(PraxoParseJSON('{"content":"done"}'));
end;

function THost.Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
begin
  Inc(Invocations);
  Result := Arguments.Clone;
end;

procedure THost.Emit(const EventType: UTF8String);
begin
end;

function Check(Condition: Boolean; const Detail: UTF8String): Boolean;
begin
  if not Condition then
    raise Exception.Create(Detail);
  Result := True;
end;

function AllowRun: Boolean;
var
  Host: THost;
  Options: TPraxoCandidateOptions;
  Tools: TPraxoAgentStringArray;
  R: TPraxoAgentResult;
begin
  Host := THost.Create;
  try
    AllowAll := True;
    SetLength(Tools, 1);
    Tools[0] := 'echo';
    Options := PraxoCandidateOptionsNew;
    Options.Authorize := @Authorize;
    Options.HasToolScope := True;
    Options.AllowedTools := Tools;
    R := PraxoCandidateRun(Host, 'go', Options);
    try
      Result := Check(R.Output = 'done', 'allow output') and
        Check(Host.Invocations = 1, 'allow invocation');
    finally
      if R.Messages <> nil then R.Messages.Free;
    end;
    Writeln('allow passed');
  finally
    Host.Free;
  end;
end;

function DenyRun: Boolean;
var
  Host: THost;
  Options: TPraxoCandidateOptions;
  Tools: TPraxoAgentStringArray;
  R: TPraxoAgentResult;
  Code: UTF8String;
begin
  Host := THost.Create;
  Code := '';
  try
    AllowAll := False;
    SetLength(Tools, 1);
    Tools[0] := 'echo';
    Options := PraxoCandidateOptionsNew;
    Options.Authorize := @Authorize;
    Options.HasToolScope := True;
    Options.AllowedTools := Tools;
    try
      R := PraxoCandidateRun(Host, 'go', Options);
      if R.Messages <> nil then R.Messages.Free;
    except
      on E: EPraxoCandidateFailure do
        Code := E.Code;
    end;
    Result := Check(Code = 'AGENT_POLICY_DENIED', 'deny code ' + Code) and
      Check(Host.Invocations = 0, 'deny invocation');
    Writeln('deny passed');
  finally
    Host.Free;
  end;
end;

begin
  AllowRun;
  DenyRun;
  Writeln('packaged consumer passed');
end.
"""


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--artifact", type=Path, help="existing ZIP to test without rebuilding")
    parser.add_argument("--metadata", type=Path, help="OPM JSON (defaults to ZIP sibling)")
    parser.add_argument("--mode", choices=("all", "raw", "declared", "package", "lazarus"), default="all")
    parser.add_argument("--lazbuild", default=os.environ.get("LAZBUILD", "lazbuild"))
    args = parser.parse_args()
    compiler = os.environ.get("FPC", "fpc")
    if not shutil.which(compiler):
        print("Free Pascal compiler not found; set FPC", file=sys.stderr)
        return 1
    if args.mode == "lazarus" and not shutil.which(args.lazbuild):
        print("Lazarus lazbuild not found; set LAZBUILD or pass --lazbuild", file=sys.stderr)
        return 1
    if args.artifact is None:
        subprocess.run([sys.executable, str(ROOT / "build_opm.py")], check=True)
    artifact = (args.artifact or ZIP).resolve()
    with tempfile.TemporaryDirectory(prefix="praxo-delphi-consumer-") as raw:
        workspace = Path(raw)
        with zipfile.ZipFile(artifact) as archive:
            names = archive.namelist()
            if len(names) != len(set(names)) or archive.testzip() is not None:
                raise ValueError("ZIP duplicate entries or CRC failure")
            for name in names:
                if "\\" in name or not (workspace / name).resolve().is_relative_to(workspace):
                    raise ValueError(f"unsafe ZIP path: {name}")
            archive.extractall(workspace)
        package = workspace / "PRAXO-CORE"
        for mode in ("raw", "declared", "package") if args.mode == "all" else (args.mode,):
            consumer = workspace / mode
            consumer.mkdir()
            output = consumer / "out"
            output.mkdir()
            unit_path = package / "src"
            if mode == "declared":
                unit_path = workspace / "compiled"
                unit_path.mkdir()
                files = ET.parse(package / DESCRIPTOR).getroot().find("Package/Files")
                for item in files:
                    name = item.find("Filename").get("Value")
                    if (not name.endswith(".pas") or Path(name).is_absolute()
                            or ".." in Path(name).parts):
                        raise ValueError(f"unsafe declared unit: {name}")
                    with tempfile.TemporaryDirectory(dir=workspace, prefix="unit-") as scratch:
                        source = Path(scratch) / name
                        source.parent.mkdir(parents=True, exist_ok=True)
                        shutil.copy2(package / name, source)
                        subprocess.run(
                            [compiler, "-Mobjfpc", "-Scghi", "-O2", f"-Fu{unit_path}",
                             f"-FU{unit_path}", str(source)], cwd=scratch, check=True,
                            stdin=subprocess.DEVNULL, timeout=120,
                        )
                expected = {item.find("UnitName").get("Value").lower() for item in files}
                if {path.stem.lower() for path in unit_path.glob("*.ppu")} != expected:
                    raise ValueError("compiled declared-unit inventory mismatch")
            if mode == "package":
                descriptor = ET.parse(package / DESCRIPTOR).getroot().find("Package")
                name = descriptor.find("Name").get("Value")
                files = descriptor.find("Files")
                units = [item.find("UnitName").get("Value") for item in files]
                if name.lower() in {unit.lower() for unit in units}:
                    raise ValueError("package entry shadows a source unit")
                entry = package / f"{name}.pas"
                entry.write_text(
                    f"unit {name};\n{{$mode objfpc}}{{$H+}}\ninterface\nuses\n  " +
                    ",\n  ".join(units) + ";\nimplementation\nend.\n",
                    encoding="utf-8", newline="\n",
                )
                paths = descriptor.find("CompilerOptions/SearchPaths/OtherUnitFiles")
                search = paths.get("Value", "").split(";") if paths is not None else []
                unit_path = workspace / "package-units"
                unit_path.mkdir()
                subprocess.run(
                    [compiler, "-B", "-Mobjfpc", "-Scghi", "-O2",
                     *(f"-Fu{path}" for path in search if path),
                     f"-FU{unit_path}", str(entry)],
                    cwd=package, check=True, stdin=subprocess.DEVNULL, timeout=120,
                )
                if not (unit_path / f"{name.lower()}.ppu").is_file():
                    raise ValueError("package entry was not compiled")
            if mode == "lazarus":
                subprocess.run(
                    [args.lazbuild, f"--pcp={workspace / 'lazarus-config'}",
                     "--build-all", str(package / DESCRIPTOR)],
                    cwd=package, check=True, stdin=subprocess.DEVNULL, timeout=180,
                )
                entries = list((package / "lib").rglob("praxo_runtime.ppu"))
                if len(entries) != 1:
                    raise ValueError("Lazarus package output is missing or ambiguous")
                unit_path = entries[0].parent
                files = ET.parse(package / DESCRIPTOR).getroot().find("Package/Files")
                expected = {item.find("UnitName").get("Value").lower() for item in files}
                if not expected <= {path.stem.lower() for path in unit_path.glob("*.ppu")}:
                    raise ValueError("Lazarus compiled-unit inventory mismatch")
            (consumer / "consumer.lpr").write_text(CONSUMER, encoding="utf-8", newline="\n")
            subprocess.run(
                [compiler, "-Mobjfpc", "-Scghi", "-O2", f"-Fu{unit_path}",
                 f"-FU{output}", f"-FE{output}", "consumer.lpr"],
                cwd=consumer, check=True, stdin=subprocess.DEVNULL, timeout=120,
            )
            executable = output / ("consumer.exe" if os.name == "nt" else "consumer")
            result = subprocess.run(
                [str(executable)], cwd=consumer, check=True, stdin=subprocess.DEVNULL,
                capture_output=True, text=True, timeout=120,
            )
            if not all(message in result.stdout.splitlines() for message in
                       ("allow passed", "deny passed", "packaged consumer passed")):
                raise ValueError(f"{mode} consumer did not confirm allow/deny")
            print(f"{mode}: {result.stdout.strip()}", flush=True)
        if args.mode == "all":
            metadata_path = args.metadata or artifact.with_suffix(".json")
            metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
            validate_package(package, metadata)
            content = artifact.read_bytes()
            data = metadata["PackageData0"]
            if (data["RepositoryFileName"] != artifact.name or
                    data["RepositoryFileSize"] != len(content) or
                    data["RepositoryFileHash"].lower() != hashlib.md5(content).hexdigest()):
                raise ValueError("JSON ZIP name/size/hash mismatch")
            print("package versions, inventory, and JSON integrity passed")
            print(f"artifact sha256={hashlib.sha256(content).hexdigest()}")
            print(f"metadata sha256={hashlib.sha256(metadata_path.read_bytes()).hexdigest()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
