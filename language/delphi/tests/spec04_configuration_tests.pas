unit spec04_configuration_tests;
{$mode objfpc}{$H+}

interface

procedure RunSpec04ConfigurationSuite;

implementation

uses
  SysUtils, Classes, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_candidate_errors, portable_shared_parse, portable_shared_validation,
  portable_shared_config, praxo_contract04_json, praxo_contract04_schema,
  praxo_contract04_types, praxo_contract04_config, spec04_support;

var
  ManifestToolEffects: TEffectsBox04;
  ScenarioMcpMode: UTF8String;
  ScenarioBindingId: UTF8String;
  ScenarioBindingName: UTF8String;
  ScenarioBindingCaps: TPraxoStringArray;
  LegacyModelCalls: Integer;

function ManifestToolFactory(const Name, Binding: UTF8String):
  TPraxoContract04Tool;
var
  Tool: TTool04;
begin
  Tool := TTool04.CreateTool(Name);
  Tool.UseResultText := True;
  Tool.ResultText := 'ok';
  Tool.Effects := ManifestToolEffects;
  Result := Tool;
end;

function ScenarioMcpPlanner(const Id, Binding: UTF8String):
  TPraxoContract04McpPlan;
var
  BindText: UTF8String;
  Caps: TPraxoStringArray;
begin
  if ScenarioMcpMode = 'absent' then
    raise EPraxoContract04McpAbsent.Create('MCP binding is absent');
  if ScenarioMcpMode = 'mismatched' then
    BindText := 'mcp.other.v1'
  else
    BindText := ScenarioBindingName;
  if ScenarioMcpMode = 'missing-capability' then
    Caps := Names04(['tools.list'])
  else
    Caps := ScenarioBindingCaps;
  Result := TPraxoContract04McpPlan.Create(
    TPraxoContract04McpServerBinding.Create(ScenarioBindingId, BindText,
      Caps));
end;

function LegacyModelFactory(const Adapter, ModelName: UTF8String;
  const Hints: TPraxoPortableSharedModelHints): TObject;
begin
  Inc(LegacyModelCalls);
  Result := TObject.Create;
end;

function LegacyToolFactory(const Name, Binding: UTF8String): TObject;
begin
  Result := TObject.Create;
end;

function LegacyPolicyAllow(const Kind: UTF8String): Boolean;
begin
  Result := True;
end;

function LegacyPolicyFactory(const Binding: UTF8String): TPraxoAgentPolicyHook;
begin
  Result := @LegacyPolicyAllow;
end;

procedure SetObjectField(Obj: TJSONObject; const Key: UTF8String;
  Value: TJSONData);
var
  Existing: TJSONData;
begin
  Existing := Obj.Find(Key);
  if Existing <> nil then
    Obj.Delete(Key);
  if Value = nil then
    Obj.Add(Key, TJSONNull.Create)
  else
    Obj.Add(Key, Value);
end;

procedure TestConfigManifest;
var
  Manifest: TJSONData;
  Cases: TJSONArray;
  Index, ExpectIndex, Behavioral: Integer;
  CaseObj, Expected: TJSONObject;
  FileName, Promoted, Code, Key, ObservedKey: UTF8String;
  ObservedIndex: Integer;
  Expectations: TJSONArray;
  HostAllow: Boolean;
  Bindings: TPraxoContract04Bindings;
  Handle: TPraxoContract04AssemblyHandle;
  Diagnostics: TPraxoContract04Diagnostics;
  Keys: TPraxoStringArray;
  Valid: Boolean;
  RunResult: TPraxoAgentResult;
  Document, DocCopy: TJSONObject;
  AgentSpec, Governance, PolicyObj, GovPatch, AgentPatch, Patch: TJSONObject;
  ScopeNode, ToolDef, ToolData: TJSONObject;
  ToolsArray, ScopeNamesList, AllowValuesData: TJSONArray;
  DeclaredNames, Allowed: TPraxoStringArray;
  ToolDefsNode, PolicyBindingData: TJSONData;
  ScopeMode, BindingId: UTF8String;
  Deny: Boolean;
  Effects: TEffectsBox04;
  HostBindings: TPraxoContract04Bindings;
  CodeValue: UTF8String;
begin
  Manifest := ConfigManifestFixture04();
  try
    ResetBindings04;
    Cases := TJSONArray(TJSONObject(Manifest).Find('cases'));
    Behavioral := 0;
    for Index := 0 to Cases.Count - 1 do
    begin
      CaseObj := TJSONObject(Cases.Items[Index]);
      FileName := OptString04(CaseObj, 'file');
      Promoted := Promote04(ReadText04(IncludeTrailingPathDelimiter(
        PortableRoot04) + StringReplace(FileName, '/', PathDelim,
        [rfReplaceAll])));
      HostAllow := PraxoContract04FieldBool(CaseObj, 'hostAllowNoPolicy',
        False);
      Bindings := DefaultBindings04;
      Handle := nil;
      Diagnostics := nil;
      try
        Handle := PraxoContract04Assemble(Promoted, Bindings, HostAllow);
      except
        on E: EPraxoContract04Config do
          Diagnostics := E.Diagnostics;
      end;
      Valid := PraxoContract04FieldBool(CaseObj, 'valid', False);
      Keys := nil;
      for ExpectIndex := 0 to High(Diagnostics) do
      begin
        SetLength(Keys, Length(Keys) + 1);
        Keys[High(Keys)] := Diagnostics[ExpectIndex].Stage + '/' +
          Diagnostics[ExpectIndex].Code;
      end;
      Key := '';
      for ExpectIndex := 0 to High(Keys) do
        Key := Key + Keys[ExpectIndex] + ';';
      Check04((Handle <> nil) = Valid, FileName + ' assembly mismatch ' +
        Key);
      Expectations := PraxoContract04FieldArray(CaseObj, 'expect');
      if Expectations <> nil then
        for ExpectIndex := 0 to Expectations.Count - 1 do
        begin
          Expected := TJSONObject(Expectations.Items[ExpectIndex]);
          ObservedKey := '';
          for ObservedIndex := 0 to High(Keys) do
            ObservedKey := ObservedKey + Keys[ObservedIndex] + ';';
          Key := OptString04(Expected, 'stage') + '/' +
            OptString04(Expected, 'code');
          Check04(PraxoContract04HasDiagnostic(Diagnostics,
            OptString04(Expected, 'stage'), OptString04(Expected, 'code')) or
            ((Handle <> nil) and (Expectations.Count = 0)),
            FileName + ' missing ' + Key + ' observed=' + ObservedKey);
        end;
      if Handle = nil then
        Continue;
      RunResult := Handle.Run('manifest', 'go');
      Check04(RunResult.Output = 'done', FileName + ' valid native run');
      if RunResult.Messages <> nil then
        RunResult.Messages.Free;
      Handle.Close;
      Document := TJSONObject(PraxoParseJSON(Promoted));
      try
        AgentSpec := PraxoContract04FieldObject(Document, 'agent');
        DeclaredNames := nil;
        ToolsArray := PraxoContract04FieldArray(AgentSpec, 'tools');
        if ToolsArray <> nil then
          for ExpectIndex := 0 to ToolsArray.Count - 1 do
          begin
            ToolDef := TJSONObject(ToolsArray.Items[ExpectIndex]);
            SetLength(DeclaredNames, Length(DeclaredNames) + 1);
            DeclaredNames[High(DeclaredNames)] :=
              OptString04(ToolDef, 'name');
          end;
        Governance := PraxoContract04FieldObject(AgentSpec, 'governance');
        ScopeNode := PraxoContract04FieldObject(Governance, 'toolScope');
        ScopeMode := OptString04(ScopeNode, 'mode');
        Allowed := nil;
        if ScopeMode = 'named' then
          Allowed := GetStrArray04(ScopeNode, 'names')
        else if ScopeMode = 'none' then
          Allowed := nil
        else
          Allowed := DeclaredNames;
        if Length(Allowed) > 0 then
          for Deny := False to True do
          begin
            DocCopy := TJSONObject(PraxoParseJSON(Promoted));
            PolicyObj := TJSONObject.Create;
            PolicyObj.Add('mode', 'required');
            PolicyBindingData := PraxoContract04FieldOf(
              PraxoContract04FieldObject(Governance, 'policy'), 'binding');
            if (PolicyBindingData <> nil) and
              (PolicyBindingData.JSONType = jtString) then
              BindingId := PolicyBindingData.AsString
            else
              BindingId := 'policy.read.v1';
            PolicyObj.Add('binding', BindingId);
            GovPatch := TJSONObject.Create;
            GovPatch.Add('policy', PolicyObj);
            AgentPatch := TJSONObject.Create;
            AgentPatch.Add('governance', GovPatch);
            Patch := TJSONObject.Create;
            Patch.Add('agent', AgentPatch);
            PraxoContract04MergeJsonObject(DocCopy, Patch);
            Patch.Free;
            Effects := TEffectsBox04.Create;
            ManifestToolEffects := Effects;
            TestModel04 := OneToolModel04(Allowed[0]);
            if Deny then
              TestPolicyHook04 := @DenyToolsDecision04
            else
              TestPolicyHook04 := @AllowDecision04;
            TestToolFactory04 := @ManifestToolFactory;
            HostBindings := DefaultBindings04;
            Handle := nil;
            CodeValue := '';
            try
              Handle := PraxoContract04Assemble(DocCopy.AsJSON,
                HostBindings, False);
              RunResult := Handle.Run('allow-deny', 'go');
              if RunResult.Messages <> nil then
                RunResult.Messages.Free;
            except
              on E: Exception do
                if E is EPraxoExecutionError then
                  CodeValue := EPraxoExecutionError(E).Code
                else
                  CodeValue := 'UNCLASSIFIED';
            end;
            if Deny then
              Check04((Effects.Value = 0) and
                (CodeValue = 'AGENT_POLICY_DENIED'),
                FileName + ' deny run: code=' + CodeValue + ' effects=' +
                IntToStr(Effects.Value))
            else
              Check04((Effects.Value = 1) and (CodeValue = ''),
                FileName + ' allow run: code=' + CodeValue + ' effects=' +
                IntToStr(Effects.Value));
            if Handle <> nil then
              Handle.Close;
            DocCopy.Free;
            Effects.Free;
            Inc(Behavioral);
          end;
      finally
        Document.Free;
      end;
      ResetBindings04;
    end;
    Check04(Cases.Count = 40, 'manifest case count');
    WriteLn('SPEC04 config manifest=', Cases.Count,
      ' manifest allow/deny runs=', Behavioral, ' passed');
  finally
    Manifest.Free;
  end;
end;

procedure TestConfigurationScenarios;
var
  Fixture: TJSONData;
  Cases: TJSONArray;
  Index, Scenarios: Integer;
  CaseObj, Expected: TJSONObject;
  Document, ServerTemplate, Server: TJSONObject;
  Original: TJSONObject;
  ServerData: TJSONData;
  BindingObj, BindingData, RequiredData, InlineData, HostCapsData: TJSONData;
  ServersArray: TJSONArray;
  BindingId, BindingName, Installed, Decision, Primary: UTF8String;
  Caps: TPraxoStringArray;
  Bindings: TPraxoContract04Bindings;
  Handle: TPraxoContract04AssemblyHandle;
  Skipped: TPraxoStringArray;
  Observed: TJSONObject;
  SkippedJson: TJSONArray;
  ObservedIndex: Integer;
  FunctionResult: Boolean;
begin
  Fixture := ConfigurationFixture04();
  try
    ResetBindings04;
    Cases := TJSONArray(TJSONObject(Fixture).Find('cases'));
    BindingObj := TJSONObject(Fixture).Find('binding');
    BindingId := OptString04(TJSONObject(BindingObj), 'id');
    BindingName := OptString04(TJSONObject(BindingObj), 'binding');
    Caps := GetStrArray04(TJSONObject(BindingObj), 'capabilities');
    Scenarios := 0;
    for Index := 0 to Cases.Count - 1 do
    begin
      CaseObj := TJSONObject(Cases.Items[Index]);
      Document := TJSONObject(Copy04(TJSONObject(Fixture).Find('document')));
      try
        ServersArray := PraxoContract04FieldArray(Document, 'mcpServers');
        ServerTemplate := TJSONObject(Copy04(ServersArray.Items[0]));
        if CaseObj.Find('required') <> nil then
          SetObjectField(ServerTemplate, 'required',
            Copy04(CaseObj.Find('required')));
        if CaseObj.Find('inlineCommand') <> nil then
          SetObjectField(ServerTemplate, 'command',
            Copy04(CaseObj.Find('inlineCommand')));
        Document.Delete('mcpServers');
        ServersArray := TJSONArray.Create;
        ServersArray.Add(ServerTemplate);
        Document.Add('mcpServers', ServersArray);
        ScenarioMcpMode := OptString04(CaseObj, 'bindings');
        ScenarioBindingId := BindingId;
        ScenarioBindingName := BindingName;
        ScenarioBindingCaps := Caps;
        Bindings := DefaultBindings04;
        Bindings.McpPlanner := @ScenarioMcpPlanner;
        Bindings.McpServers := nil;
        if CaseObj.Find('hostCapabilities') <> nil then
          Bindings.Capabilities := GetStrArray04(CaseObj, 'hostCapabilities');
        Installed := OptString04(CaseObj, 'installedContract');
        Decision := 'accepted';
        Skipped := nil;
        Handle := nil;
        try
          Handle := PraxoContract04Assemble(Document.AsJSON, Bindings, False,
            False, Installed);
          if Handle.Report <> nil then
            Skipped := Handle.Report.SkippedMcpServers;
          Handle.Close;
        except
          on E: EPraxoContract04Config do
          begin
            Primary := E.PrimaryCode;
            if Primary = 'CONFIG_SCHEMA_INVALID' then
              Decision := 'schema-denied'
            else if Primary = 'CONFIG_CONTRACT_UNSUPPORTED' then
              Decision := 'contract-denied'
            else if Primary = 'CONFIG_CAPABILITY_UNSUPPORTED' then
              Decision := 'capability-denied'
            else
              Decision := 'binding-denied';
          end;
        end;
        Observed := TJSONObject.Create;
        try
          Observed.Add('decision', Decision);
          SkippedJson := TJSONArray.Create;
          for ObservedIndex := 0 to High(Skipped) do
            SkippedJson.Add(TJSONString.Create(Skipped[ObservedIndex]));
          Observed.Add('skipped', SkippedJson);
          Expected := TJSONObject(CaseObj.Find('expect'));
          FunctionResult := Equal04(Observed, Expected,
            OptString04(CaseObj, 'id'));
          if not FunctionResult then ;
        finally
          Observed.Free;
        end;
        Inc(Scenarios);
      finally
        Document.Free;
      end;
    end;
    Check04(Scenarios = 8, 'configuration scenario count');
    WriteLn('SPEC04 config scenarios=', Scenarios, ' passed');
  finally
    Fixture.Free;
  end;
end;

procedure TestLegacyIsolation;
var
  MinimalDoc: TJSONObject;
  MinimalText, OldText: UTF8String;
  LegacyBindings: TPraxoPortableSharedBindings;
  LegacyDiags: TPraxoPortableSharedDiagnostics;
  LegacyLoaded: TPraxoPortableSharedLoadResult;
  LegacyValid: Boolean;
  Index: Integer;
  LegacyRejected, NewRejected: Boolean;
  Diagnostics: TPraxoContract04Diagnostics;
  Bindings: TPraxoContract04Bindings;
  Handle: TPraxoContract04AssemblyHandle;
begin
  MinimalDoc := Minimal04Document(nil);
  try
    MinimalText := MinimalDoc.AsJSON;
  finally
    MinimalDoc.Free;
  end;
  OldText := StringReplace(MinimalText, '"contractVersion":"0.4.0"',
    '"contractVersion":"0.3.0"', [rfReplaceAll]);
  if OldText = MinimalText then
    OldText := StringReplace(MinimalText, '0.4.0', '0.3.0', [rfReplaceAll]);
  Check04(OldText <> MinimalText, 'legacy document generated');
  LegacyValid := PraxoPortableSharedValidateText(OldText, False, LegacyDiags);
  Check04(LegacyValid and (Length(LegacyDiags) = 0),
    'legacy 0.3.0 schema accepts 0.3.0 document');
  LegacyModelCalls := 0;
  LegacyBindings.Model := @LegacyModelFactory;
  LegacyBindings.ModelWithHints := nil;
  LegacyBindings.Tool := @LegacyToolFactory;
  LegacyBindings.Policy := @LegacyPolicyFactory;
  LegacyBindings.ResolveExtension := nil;
  LegacyBindings.ExtensionPlan := nil;
  LegacyBindings.ExtensionInstall := nil;
  LegacyBindings.ExtensionActivate := nil;
  LegacyBindings.ExtensionCleanup := nil;
  LegacyBindings.McpServer := nil;
  LegacyBindings.Capabilities := Names04(['final-tool-reauthorization']);
  SetLength(LegacyBindings.Extensions, 0);
  LegacyBindings.HostAllowNoPolicy := False;
  LegacyBindings.MaxStepsCeiling := 0;
  LegacyLoaded.Options := PraxoAgentOptionsNew;
  LegacyValid := PraxoPortableSharedLoad(OldText, LegacyBindings,
    LegacyLoaded, LegacyDiags);
  Check04(LegacyValid and (LegacyModelCalls = 1),
    'legacy 0.3.0 loader accepts 0.3.0 document');
  LegacyModelCalls := 0;
  LegacyRejected := False;
  LegacyValid := PraxoPortableSharedLoad(MinimalText, LegacyBindings,
    LegacyLoaded, LegacyDiags);
  if not LegacyValid then
    for Index := 0 to High(LegacyDiags) do
      if LegacyDiags[Index].Code = 'CONFIG_CONTRACT_UNSUPPORTED' then
        LegacyRejected := True;
  Check04(LegacyRejected and (LegacyModelCalls = 0),
    'legacy 0.3.0 loader rejects 0.4.0 before model resolution');
  NewRejected := False;
  Bindings := DefaultBindings04;
  Handle := nil;
  try
    Handle := PraxoContract04Assemble(OldText, Bindings, False, False,
      '0.3.0');
  except
    on E: EPraxoContract04Config do
      NewRejected := E.PrimaryCode = 'CONFIG_CONTRACT_UNSUPPORTED';
  end;
  if Handle <> nil then
    Handle.Close;
  Check04(NewRejected, 'new 0.4.0 loader rejects legacy contract');
  WriteLn('SPEC04 config legacy-isolation=1 passed');
end;

procedure RunSpec04ConfigurationSuite;
begin
  TestConfigManifest;
  TestConfigurationScenarios;
  TestLegacyIsolation;
end;

end.
