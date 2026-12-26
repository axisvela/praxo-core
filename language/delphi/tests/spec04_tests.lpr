program spec04_tests;
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, spec04_suites;

var
  SpecRoot: UTF8String;
begin
  IsMultiThread := True;
  if ParamCount >= 1 then
    SpecRoot := ParamStr(1)
  else
    SpecRoot := '';
  try
    if PraxoSpec04RunAll(SpecRoot) <> 0 then
      Halt(1);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'SPEC04 Delphi failed: ', E.Message);
      Halt(1);
    end;
  end;
end.
