program portable_shared_config_tests;
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, StrUtils, fpjson, praxo, praxo_agent,
  portable_shared_parse, portable_shared_validation, portable_shared_config,
  portable_shared_test_support, portable_shared_installer_tests;

procedure TestManifest(const SpecRoot: UTF8String);
var
  ManifestPath, ManifestName: UTF8String;
  Data: TJSONData;
  Cases, Expects: TJSONArray;
  CaseObj, Expected: TJSONObject;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text, FileName, Stage, Code: UTF8String;
  Index, ExpectIndex, ManifestIndex: Integer;
  ManifestNames: array[0..1] of UTF8String;
  Valid: Boolean;
begin
  ManifestNames[0] := 'fixtures/manifest.json';
  ManifestNames[1] := 'fixtures/mcp-manifest.json';
  for ManifestIndex := 0 to 1 do
  begin
    ManifestName := ManifestNames[ManifestIndex];
    ManifestPath := ProposalPath(SpecRoot, ManifestName);
    Data := PraxoParseJSON(ReadText(ManifestPath));
    try
      Cases := TJSONArray(TJSONObject(Data).Find('cases'));
      Check((Cases <> nil) and (Cases.Count > 0), 'manifest cases');
      for Index := 0 to Cases.Count - 1 do
      begin
        CaseObj := TJSONObject(Cases.Items[Index]);
        FileName := CaseObj.Get('file', '');
        Text := ReadText(ProposalPath(SpecRoot, FileName));
        Valid := PraxoPortableSharedValidateText(Text,
          CaseObj.Get('hostAllowNoPolicy', False), Diagnostics);
        if CaseObj.Get('valid', False) then
          Check(Valid and (Length(Diagnostics) = 0), 'manifest valid ' + FileName)
        else
        begin
          Check(not Valid, 'manifest invalid ' + FileName);
          Expects := TJSONArray(CaseObj.Find('expect'));
          Check(Expects <> nil, 'manifest expect ' + FileName);
          for ExpectIndex := 0 to Expects.Count - 1 do
          begin
            Expected := TJSONObject(Expects.Items[ExpectIndex]);
            Stage := Expected.Get('stage', '');
            Code := Expected.Get('code', '');
            Check(PraxoPortableSharedHasDiagnostic(Diagnostics, Stage, Code),
              'manifest ' + FileName + ' ' + Stage + '/' + Code);
          end;
        end;
      end;
    finally
      Data.Free;
    end;
  end;
  WriteLn('manifest stage/code cases passed');
end;

procedure TestValidLoadAndRun(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Host: TTestHost;
  Run: TPraxoAgentResult;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'example.catalog-read.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics), 'example load');
  Check(Length(Diagnostics) = 0, 'example diagnostics');
  Check(Loaded.MaxSteps = 8, 'max steps');
  Check(Loaded.ModelAdapter = 'openai-compatible', 'model adapter');
  Check(Loaded.ModelName = 'example-model', 'model name');
  Check(Loaded.ModelHints.HasBaseUrl and
    (Loaded.ModelHints.BaseUrl = 'https://models.example.com/v1'), 'base url hint');
  Check(Loaded.ModelHints.HasCredentialEnv and
    (Loaded.ModelHints.CredentialEnv = 'PRAXO_API_KEY'), 'credential hint');
  Check(Loaded.ModelHints.HasTimeout and (Loaded.ModelHints.TimeoutMs = 30000),
    'timeout hint');
  Check(Loaded.ScopeMode = 'named', 'scope mode');
  Check(Loaded.PolicyMode = 'required', 'policy mode');
  Check(Loaded.Options.RequirePolicy, 'require policy');
  Check(Assigned(Loaded.Options.Policy), 'policy hook');
  Check(Loaded.Options.RequireToolScope, 'require tool scope');
  Check(Length(Loaded.Options.AllowedTools) = 1, 'allowed tool count');
  Check(Loaded.Options.AllowedTools[0] = 'catalog.lookup', 'allowed tool name');
  Check(Length(Loaded.Tools) = 1, 'bound tool count');
  Check(Loaded.Tools[0].Name = 'catalog.lookup', 'bound tool name');
  Check(Loaded.Tools[0].Binding = 'tool.catalog-lookup.v1', 'bound tool binding');
  Host := TTestHost.Create('[{"content":"","toolCalls":[{"id":"c1",' +
    '"name":"catalog.lookup","arguments":{}}]},{"content":"done"}]');
  try
    Run := PraxoRunAgentSession(Host, nil, 'lookup', Loaded.Options);
    try
      Check(Run.Output = 'done', 'run output');
      Check(Host.Invocations = 1, 'one tool call');
      Check(Host.ModelCalls = 2, 'two model calls');
    finally
      Run.Messages.Free;
    end;
  finally
    Host.Free;
  end;
  ReleaseLoaded(Loaded);
  WriteLn('valid load and governed run passed');
end;

procedure TestDefaultMaxSteps(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'valid/all-registered.json'));
  FillBindings(Bindings, False, 0);
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'default max steps load');
  Check(Loaded.MaxSteps = 8, 'default max steps is 8');
  Check(Loaded.Options.MaxSteps = 8, 'option max steps is 8');
  Check(Loaded.ScopeMode = 'all-registered', 'all-registered scope');
  Check(Loaded.Options.RequireToolScope, 'all-registered requires scope');
  Check(Length(Loaded.Options.AllowedTools) = 1, 'all-registered allowed count');
  Check(Loaded.Options.AllowedTools[0] = 'catalog.lookup', 'all-registered allowed name');
  ReleaseLoaded(Loaded);
  WriteLn('default max steps passed');
end;

procedure TestPolicyDenial(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Host: TTestHost;
  Text, Code: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'example.catalog-read.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  GlobalPolicyHook := @DenyTool;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'policy denial load');
  Host := TTestHost.Create('[{"content":"","toolCalls":[{"id":"c1",' +
    '"name":"catalog.lookup","arguments":{}}]},{"content":"done"}]');
  try
    Code := '';
    try
      PraxoRunAgentSession(Host, nil, 'lookup', Loaded.Options);
    except
      on E: EPraxoAgent do
        Code := E.Code;
    end;
    Check(Code = 'AGENT_POLICY_DENIED', 'policy denial code');
    Check(Host.Invocations = 0, 'policy denial zero tool calls');
    Check(Host.ModelCalls = 1, 'policy denial model call');
  finally
    Host.Free;
  end;
  ReleaseLoaded(Loaded);
  WriteLn('policy denial zero calls passed');
end;

procedure TestNoPolicyOptIn(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'semantics/no-policy.json'));
  FillBindings(Bindings, True, 0);
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'no policy opt-in load');
  Check(not Loaded.Options.RequirePolicy, 'no policy not required');
  Check(not Assigned(Loaded.Options.Policy), 'no policy hook');
  Check(Loaded.ScopeMode = 'none', 'no policy scope none');
  Check(Loaded.Options.RequireToolScope, 'no policy requires scope');
  ReleaseLoaded(Loaded);
  FillBindings(Bindings, False, 0);
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'no policy without opt-in');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'semantics',
    'CONFIG_POLICY_NOT_PERMITTED'), 'no policy opt-in diagnostic');
  Check((ModelFactoryCalls = 0) and (ToolFactoryCalls = 0) and
    (PolicyFactoryCalls = 0), 'no policy rejects before binding');
  WriteLn('policy none host opt-in passed');
end;

procedure TestRejectedDefinitionDoesNotBind(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'semantics/named-undeclared-tool.json'));
  FillBindings(Bindings, False, 0);
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'rejected definition');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'semantics',
    'CONFIG_SCOPE_UNKNOWN_TOOL'), 'rejected scope diagnostic');
  Check(ModelFactoryCalls = 0, 'rejected model factory');
  Check(ToolFactoryCalls = 0, 'rejected tool factory');
  Check(PolicyFactoryCalls = 0, 'rejected policy factory');
  WriteLn('rejected definition does not bind passed');
end;

procedure TestContractAndCeiling(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text, ContractText: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'example.catalog-read.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  GlobalPolicyHook := @AllowAll;
  ContractText := StringReplace(Text, '0.3.0', '9.9.9', [rfReplaceAll]);
  ResetFactories;
  Check(not PraxoPortableSharedLoad(ContractText, Bindings, Loaded, Diagnostics),
    'unsupported contract');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'assembly',
    'CONFIG_CONTRACT_UNSUPPORTED'), 'contract diagnostic');
  Check((ModelFactoryCalls = 0) and (ToolFactoryCalls = 0) and
    (PolicyFactoryCalls = 0), 'contract rejects before binding');
  FillBindings(Bindings, False, 4);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'max steps ceiling');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'assembly',
    'CONFIG_MAX_STEPS_CEILING'), 'ceiling diagnostic');
  Check((ModelFactoryCalls = 0) and (ToolFactoryCalls = 0) and
    (PolicyFactoryCalls = 0), 'ceiling rejects before binding');
  WriteLn('contract and ceiling bounds passed');
end;

procedure TestCapabilities(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'example.catalog-read.json'));
  FillBindings(Bindings, False, 0);
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'missing capability');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'assembly',
    'CONFIG_CAPABILITY_UNSUPPORTED'), 'capability diagnostic');
  Check((ModelFactoryCalls = 0) and (ToolFactoryCalls = 0) and
    (PolicyFactoryCalls = 0), 'capability rejects before binding');
  WriteLn('capability preflight passed');
end;

procedure TestInputBounds;
var
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Big, Deep: UTF8String;
begin
  Big := StringOfChar(' ', PraxoPortableSharedMaxInputBytes + 1);
  Check(not PraxoPortableSharedValidateText(Big, False, Diagnostics), 'input too large');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'parse',
    'CONFIG_INPUT_TOO_LARGE'), 'input too large diagnostic');
  Deep := StringOfChar('[', PraxoPortableSharedMaxDepth + 1) +
    StringOfChar(']', PraxoPortableSharedMaxDepth + 1);
  Check(not PraxoPortableSharedValidateText(Deep, False, Diagnostics), 'input too deep');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'parse',
    'CONFIG_INPUT_TOO_DEEP'), 'input too deep diagnostic');
  WriteLn('input bounds passed');
end;

procedure TestScopeNone(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Host: TTestHost;
  Text, Code: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'valid/with-extensions.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Extensions, 2);
  Bindings.Extensions[0] := 'middleware.pii-redaction.v1';
  Bindings.Extensions[1] := 'memory.vector.v1';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'scope none load');
  Check(Loaded.ScopeMode = 'none', 'scope none mode');
  Check(Loaded.Options.RequireToolScope, 'scope none requires scope');
  Check(Length(Loaded.Options.AllowedTools) = 1, 'scope none sentinel count');
  Check(Loaded.Options.AllowedTools[0] <> 'catalog.lookup', 'scope none not permissive');
  Check((Length(Loaded.Extensions) = 2) and (Length(Loaded.SkippedExtensions) = 0),
    'extension resolution');
  Host := TTestHost.Create('[{"content":"","toolCalls":[{"id":"c1",' +
    '"name":"catalog.lookup","arguments":{}}]}]');
  try
    Code := '';
    try
      PraxoRunAgentSession(Host, nil, 'lookup', Loaded.Options);
    except
      on E: EPraxoAgent do
        Code := E.Code;
    end;
    Check(Code = 'AGENT_TOOL_NOT_ALLOWED', 'scope none denies tool');
    Check(Host.Invocations = 0, 'scope none zero invocations');
  finally
    Host.Free;
  end;
  ReleaseLoaded(Loaded);
  WriteLn('scope none no fallback passed');
end;

procedure TestExtensions(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'valid/with-extensions.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Extensions, 1);
  Bindings.Extensions[0] := 'middleware.pii-redaction.v1';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'optional extension skip');
  Check(Length(Loaded.Extensions) = 1, 'required extension bound');
  Check(Length(Loaded.SkippedExtensions) = 1, 'optional extension skipped');
  Check(Loaded.SkippedExtensions[0].Id = 'memory.vector.v1',
    'optional extension id');
  ReleaseLoaded(Loaded);
  FillBindings(Bindings, False, 0);
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'required extension unsupported');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'assembly',
    'CONFIG_EXTENSION_UNSUPPORTED'), 'required extension diagnostic');
  WriteLn('extension required and optional passed');
end;

procedure TestMcpBinding(const SpecRoot: UTF8String);
var
  Bindings: TPraxoPortableSharedBindings;
  Loaded: TPraxoPortableSharedLoadResult;
  Diagnostics: TPraxoPortableSharedDiagnostics;
  Text, OptionalText: UTF8String;
begin
  Text := ReadText(ProposalPath(SpecRoot, 'valid/with-mcp-servers.json'));
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(not PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'mcp unresolved binding rejected');
  Check(PraxoPortableSharedHasDiagnostic(Diagnostics, 'binding',
    'CONFIG_BINDING_UNRESOLVED'), 'mcp unresolved diagnostic');

  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  Bindings.McpServer := @McpFactory;
  ResolvedMcp.Id := 'calendar.calendar-read.v1';
  ResolvedMcp.BindingName := 'calendar.remote.v1';
  SetLength(ResolvedMcp.Capabilities, 2);
  ResolvedMcp.Capabilities[0] := 'tools.list';
  ResolvedMcp.Capabilities[1] := 'tools.call';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(Text, Bindings, Loaded, Diagnostics),
    'mcp resolved load');
  Check((Length(Loaded.MCPServers) = 1) and
    (Loaded.MCPServers[0] = 'calendar.calendar-read.v1'),
    'mcp active report');
  Check(Length(Loaded.SkippedMCPServers) = 0, 'mcp no skipped report');
  ReleaseLoaded(Loaded);

  OptionalText := StringReplace(Text, '"required": true',
    '"required": false', [rfReplaceAll]);
  FillBindings(Bindings, False, 0);
  SetLength(Bindings.Capabilities, 1);
  Bindings.Capabilities[0] := 'final-tool-reauthorization';
  GlobalPolicyHook := @AllowAll;
  ResetFactories;
  Check(PraxoPortableSharedLoad(OptionalText, Bindings, Loaded, Diagnostics),
    'mcp optional skip load');
  Check(Length(Loaded.MCPServers) = 0, 'mcp optional not active');
  Check((Length(Loaded.SkippedMCPServers) = 1) and
    (Loaded.SkippedMCPServers[0] = 'calendar.calendar-read.v1'),
    'mcp optional skipped report');
  ReleaseLoaded(Loaded);
  WriteLn('mcp binding passed');
end;

var
  SpecRoot: UTF8String;

begin
  if ParamCount < 1 then
    raise Exception.Create('spec root is required');
  SpecRoot := ParamStr(1);
  TestManifest(SpecRoot);
  TestMcpBinding(SpecRoot);
  TestValidLoadAndRun(SpecRoot);
  TestDefaultMaxSteps(SpecRoot);
  TestPolicyDenial(SpecRoot);
  TestNoPolicyOptIn(SpecRoot);
  TestRejectedDefinitionDoesNotBind(SpecRoot);
  TestContractAndCeiling(SpecRoot);
  TestCapabilities(SpecRoot);
  TestInputBounds;
  TestScopeNone(SpecRoot);
  TestExtensions(SpecRoot);
  RunPortableSharedHintsAndInstallerTests(SpecRoot);
  WriteLn('Delphi portable shared config tests passed');
end.
