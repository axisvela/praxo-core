program portable_config_tests;
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, portable_config;

function AcceptsDemo(const Identifier: UTF8String): Boolean;
begin
  Result := Identifier = 'acme.demo.v1';
end;

procedure Check(Condition: Boolean; const LabelText: String);
begin
  if not Condition then
    raise Exception.Create('FAILED: ' + LabelText);
end;

procedure Expect(const Text: UTF8String; Known: TPraxoExtensionKnown;
  Expected: TPraxoPortableStatus; const Code: UTF8String);
var
  Report: TPraxoPortableReport;
  Got: TPraxoPortableStatus;
begin
  Got := PraxoPortableValidate(Text, Known, Report);
  Check(Got = Expected, 'status ' + Code);
  Check(Report.Code = Code, 'code ' + Report.Code);
end;

var
  Status: TPraxoPortableStatus;
  Config: TPraxoPortableConfig;
  Report: TPraxoPortableReport;
  Valid, ExtensionConfig: UTF8String;

begin
  Valid := '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo","description":"demo"},"model":{"id":"openai:gpt-5"},"observability":{"log_level":"info"},"profile":{"mode":"react","effort":"medium"},"tools":[{"name":"catalog.lookup","description":"lookup"}]}';
  Status := PraxoPortableLoad(Valid, nil, Config, Report);
  Check(Status = ppsOk, 'valid status');
  Check(Config.ModelId = 'openai:gpt-5', 'model id');
  Check(Config.LogLevel = 'info', 'log level');
  Check(Config.ProfileMode = 'react', 'profile mode');
  Check(PraxoPortableAllowsTool(Config, 'catalog.lookup'), 'allows declared tool');
  Check(not PraxoPortableAllowsTool(Config, 'catalog.delete'), 'denies undeclared tool');

  ExtensionConfig := '{"localId":"agent:demo","core_config_version":"1.0","app":{"name":"Demo"},"model":{"id":"openai:gpt-5"},"extensions":[{"id":"acme.demo.v1","config":{"x":1}}]}';
  Check(PraxoPortableValidate(ExtensionConfig, @AcceptsDemo, Report) = ppsOk,
    'extension accepted when known');
  Expect(ExtensionConfig, nil, ppsInvalidSemantics, 'INVALID_SEMANTICS');

  Expect('{"localId":"a"}x', nil, ppsInvalidJson, 'INVALID_JSON');
  Expect('{"localId":"a","localId":"b","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}',
    nil, ppsInvalidJson, 'INVALID_JSON');
  Expect('{"core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"}}',
    nil, ppsInvalidSchema, 'INVALID_SCHEMA');
  Expect('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"bad/name"}]}',
    nil, ppsInvalidSchema, 'INVALID_SCHEMA');
  Expect('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"tools":[{"name":"t"},{"name":"t"}]}',
    nil, ppsInvalidSchema, 'INVALID_SCHEMA');
  Expect('{"localId":"a","core_config_version":"1.0","app":{"name":"a"},"model":{"id":"m"}}',
    nil, ppsInvalidSemantics, 'INVALID_SEMANTICS');
  Expect('{"localId":"a","core_config_version":"1.0","app":{"name":"A"},"model":{"id":"m"},"extensions":[{"id":"acme"}]}',
    @AcceptsDemo, ppsInvalidSchema, 'INVALID_SCHEMA');

  WriteLn('Delphi portable config tests passed');
end.
