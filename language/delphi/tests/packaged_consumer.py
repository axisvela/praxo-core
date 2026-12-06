from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
ZIP = ROOT / "build" / "opm" / "PRAXO-CORE.zip"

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
    compiler = os.environ.get("FPC", "fpc")
    if not shutil.which(compiler):
        print("Free Pascal compiler not found; set FPC", file=sys.stderr)
        return 1
    subprocess.run([sys.executable, str(ROOT / "build_opm.py")], check=True)
    with tempfile.TemporaryDirectory(prefix="praxo-delphi-consumer-") as raw:
        workspace = Path(raw)
        with zipfile.ZipFile(ZIP) as archive:
            archive.extractall(workspace)
        package = workspace / "PRAXO-CORE"
        (package / "consumer.lpr").write_text(CONSUMER, encoding="utf-8", newline="\n")
        (package / "out").mkdir()
        subprocess.run(
            [compiler, "-Mobjfpc", "-Scghi", "-O2", "-Fu.", "-FEout", "consumer.lpr"],
            cwd=package, check=True, stdin=subprocess.DEVNULL, timeout=120,
        )
        executable = package / "out" / ("consumer.exe" if os.name == "nt" else "consumer")
        result = subprocess.run(
            [str(executable)], cwd=package, check=True, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=120,
        )
        print(result.stdout.strip())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
