program correlation_tests;
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, correlation_test_support, correlation_scenarios;

var
  SpecRoot: UTF8String;
  Vectors, Scenarios: Integer;
begin
  if ParamCount >= 1 then
    SpecRoot := ParamStr(1)
  else
    SpecRoot := CorrelationSpecRoot;
  try
    Vectors := RunCorrelationVectors(SpecRoot);
    if Vectors <> 56 then
      raise Exception.Create('expected 56 correlation vectors, got ' +
        IntToStr(Vectors));
    Scenarios := RunCorrelationScenarios(SpecRoot);
    if Scenarios <> 24 then
      raise Exception.Create('expected 24 cor scenarios, got ' +
        IntToStr(Scenarios));
    WriteLn('delphi correlation profile tests passed: vectors=', Vectors,
      ' scenarios=', Scenarios);
  except
    on E: Exception do
    begin
      WriteLn(StdErr, 'correlation tests failed: ', E.Message);
      Halt(1);
    end;
  end;
end.
