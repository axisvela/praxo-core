unit praxo_contract04_config;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo, praxo_agent, praxo_candidate_types,
  praxo_contract04_json, praxo_contract04_schema, praxo_contract04_types,
  praxo_contract04_lifecycle;

function PraxoContract04Assemble(const Text: UTF8String;
  const Bindings: TPraxoContract04Bindings; HostAllowNoPolicy: Boolean = False;
  AllowNoPolicy: Boolean = False; const InstalledContract: UTF8String = '';
  MaxStepsCeiling: Int64 = 0; OpenTimeoutMs: Integer = 5000;
  CleanupTimeoutMs: Integer = 1000): TPraxoContract04AssemblyHandle;
function PraxoContract04AssembleBytes(const Text: UTF8String;
  const Bindings: TPraxoContract04Bindings; HostAllowNoPolicy: Boolean = False;
  AllowNoPolicy: Boolean = False; const InstalledContract: UTF8String = '';
  MaxStepsCeiling: Int64 = 0; OpenTimeoutMs: Integer = 5000;
  CleanupTimeoutMs: Integer = 1000): TPraxoContract04AssemblyHandle;
function PraxoContract04ConfigValidate(const Text: UTF8String;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoContract04Diagnostics): Boolean;

implementation

uses
  praxo_candidate_errors;

type
  TMcpOpenOperation = class(TPraxoContract04OpenOperation)
  public
    Plan: TPraxoContract04McpPlan;
    constructor Create(APlan: TPraxoContract04McpPlan);
    function Open: TObject; override;
    procedure Close(Resource: TObject); override;
  end;

  TExtensionOpenOperation = class(TPraxoContract04OpenOperation)
  public
    Installer: TPraxoContract04ExtensionInstaller;
    Plan: TPraxoContract04ExtensionPlan;
    constructor Create(AInstaller: TPraxoContract04ExtensionInstaller;
      APlan: TPraxoContract04ExtensionPlan);
    function Open: TObject; override;
    procedure Close(Resource: TObject); override;
  end;

  TMcpOpenEntry = record
    ServerId: UTF8String;
    Path: UTF8String;
    Plan: TPraxoContract04McpPlan;
  end;

  TMcpEntryArray = array of TMcpOpenEntry;
  TExtensionPlanArray = array of TPraxoContract04ExtensionPlan;

  TContract04Plan = class
  public
    Model: TPraxoContract04Model;
    ToolNames: TPraxoStringArray;
    Tools: array of TPraxoContract04Tool;
    Policy: TPraxoContract04Policy;
    ScopeNames: TPraxoStringArray;
    MaxSteps: Integer;
    McpEntries: TMcpEntryArray;
    Installer: TPraxoContract04ExtensionInstaller;
    Extensions: TExtensionPlanArray;
  end;

constructor TMcpOpenOperation.Create(APlan: TPraxoContract04McpPlan);
begin
  inherited Create;
  Plan := APlan;
end;

function TMcpOpenOperation.Open: TObject;
begin
  Result := Plan.Open();
end;

procedure TMcpOpenOperation.Close(Resource: TObject);
begin
  if Assigned(Plan.Close) then
    Plan.Close(Resource);
end;

constructor TExtensionOpenOperation.Create(
  AInstaller: TPraxoContract04ExtensionInstaller;
  APlan: TPraxoContract04ExtensionPlan);
begin
  inherited Create;
  Installer := AInstaller;
  Plan := APlan;
end;

function TExtensionOpenOperation.Open: TObject;
var
  Installed: TObject;
begin
  Installed := nil;
  try
    try
      Installed := Installer.Install(Plan);
    except
      on E: Exception do
        raise EPraxoContract04PartialResource.CreateResource(nil, E.Message);
    end;
    if Installed = nil then
      raise Exception.Create('extension install returned no owned resource');
    try
      Installer.Activate(Installed);
    except
      on E: Exception do
        raise EPraxoContract04PartialResource.CreateResource(Installed,
          E.Message);
    end;
    Result := Installed;
  except
    raise;
  end;
end;

procedure TExtensionOpenOperation.Close(Resource: TObject);
begin
  if Assigned(Installer.Cleanup) then
    Installer.Cleanup(Resource);
end;

function MapOrEmpty(Data: TJSONData): TJSONObject;
begin
  if (Data <> nil) and (Data.JSONType = jtObject) then
    Result := TJSONObject(Data)
  else
    Result := nil;
end;

function Refusal(const Code, Path, Stage: UTF8String): EPraxoContract04Config;
var
  Diagnostics: TPraxoContract04Diagnostics;
begin
  SetLength(Diagnostics, 1);
  Diagnostics[0].Stage := Stage;
  Diagnostics[0].Code := Code;
  Diagnostics[0].Path := Path;
  Diagnostics[0].Message :=
    'candidate preparation rejected the definition or host binding';
  Result := EPraxoContract04Config.CreateConfig(Diagnostics);
end;

procedure AppendName(var Names: TPraxoStringArray; const Value: UTF8String);
begin
  SetLength(Names, Length(Names) + 1);
  Names[High(Names)] := Value;
end;

function PreflightMcp(Document: TJSONObject;
  const Bindings: TPraxoContract04Bindings;
  Report: TPraxoContract04AssemblyReport): TMcpEntryArray;
var
  Servers: TJSONArray;
  Index: Integer;
  Server: TJSONObject;
  IdText, BindingText, Path, LookupKey: UTF8String;
  Required, Absent: Boolean;
  Plan: TPraxoContract04McpPlan;
  Caps: TJSONArray;
  CapIndex: Integer;
  Entry: TMcpOpenEntry;
  Found: Boolean;
begin
  Result := nil;
  Servers := PraxoContract04FieldArray(Document, 'mcpServers');
  if Servers = nil then
    Exit;
  for Index := 0 to Servers.Count - 1 do
  begin
    Server := MapOrEmpty(Servers.Items[Index]);
    if Server = nil then
      Server := TJSONObject.Create;
    IdText := PraxoContract04FieldText(Server, 'id');
    BindingText := PraxoContract04FieldText(Server, 'binding');
    Required := PraxoContract04FieldBool(Server, 'required', True);
    Path := 'mcpServers.' + IntToStr(Index);
    Plan := nil;
    Absent := False;
    if Assigned(Bindings.McpPlanner) then
    begin
      try
        Plan := Bindings.McpPlanner(IdText, BindingText);
      except
        on E: EPraxoContract04McpAbsent do
          Absent := True;
        on E: Exception do
          raise Refusal('CONFIG_BINDING_UNRESOLVED', Path, 'binding');
      end;
    end
    else if Bindings.McpServers <> nil then
    begin
      LookupKey := '';
      Found := False;
      if Bindings.McpServers.Find(BindingText) <> nil then
      begin
        LookupKey := BindingText;
        Found := True;
      end
      else if Bindings.McpServers.Find(IdText) <> nil then
      begin
        LookupKey := IdText;
        Found := True;
      end;
      if not Found then
        Absent := True
      else
        Plan := Bindings.McpServers.Find(LookupKey);
    end
    else
      Absent := True;
    if Absent then
    begin
      if Required then
        raise Refusal('CONFIG_BINDING_UNRESOLVED', Path, 'binding');
      AppendName(Report.SkippedMcpServers, IdText);
      Continue;
    end;
    if (Plan = nil) or (Plan.Binding = nil) or
      (Plan.Binding.Id <> IdText) or
      (Plan.Binding.Binding <> BindingText) then
      raise Refusal('CONFIG_BINDING_UNRESOLVED', Path, 'binding');
    Caps := PraxoContract04FieldArray(Server, 'capabilities');
    if Caps <> nil then
      for CapIndex := 0 to Caps.Count - 1 do
        if (Caps.Items[CapIndex].JSONType = jtString) and
          not PraxoContract04StringIn(Plan.Binding.Capabilities,
            Caps.Items[CapIndex].AsString) then
          raise Refusal('CONFIG_BINDING_UNRESOLVED', Path + '.capabilities',
            'binding');
    Entry.ServerId := IdText;
    Entry.Path := Path;
    Entry.Plan := Plan;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Entry;
    AppendName(Report.McpServers, IdText);
  end;
end;

function PreflightExtensions(Document: TJSONObject;
  const Bindings: TPraxoContract04Bindings;
  Report: TPraxoContract04AssemblyReport): TExtensionPlanArray;
var
  Extensions: TJSONArray;
  Index: Integer;
  Ext: TJSONObject;
  IdText: UTF8String;
  Required, Supported, Verified: Boolean;
  Installer: TPraxoContract04ExtensionInstaller;
  ConfigNode, ConfigCopy: TJSONObject;
  Plan: TPraxoContract04ExtensionPlan;
begin
  Result := nil;
  Extensions := PraxoContract04FieldArray(Document, 'extensions');
  if (Extensions = nil) or (Extensions.Count = 0) then
    Exit;
  Installer := Bindings.ExtensionInstaller;
  for Index := 0 to Extensions.Count - 1 do
  begin
    Ext := MapOrEmpty(Extensions.Items[Index]);
    if Ext = nil then
      Ext := TJSONObject.Create;
    IdText := PraxoContract04FieldText(Ext, 'id');
    Required := PraxoContract04FieldBool(Ext, 'required', True);
    Supported := Installer <> nil;
    if Assigned(Bindings.SupportsExtension) then
    begin
      try
        Supported := Bindings.SupportsExtension(IdText);
      except
        Supported := False;
      end;
    end;
    if not Supported then
    begin
      if Required then
        raise Refusal('CONFIG_EXTENSION_UNSUPPORTED', 'extensions',
          'semantics');
      AppendName(Report.SkippedExtensions, IdText);
      Continue;
    end;
    if (Installer = nil) or not Installer.IsComplete then
      raise Refusal('CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED', 'extensions',
        'binding');
    ConfigNode := PraxoContract04FieldObject(Ext, 'config');
    if ConfigNode <> nil then
      ConfigCopy := TJSONObject(ConfigNode.Clone)
    else
      ConfigCopy := TJSONObject.Create;
    Plan := nil;
    try
      try
        Plan := Installer.Plan(IdText, ConfigCopy);
      except
        Plan := nil;
      end;
    finally
      ConfigCopy.Free;
    end;
    if Plan = nil then
    begin
      if Required then
        raise Refusal('CONFIG_EXTENSION_UNSUPPORTED', 'extensions',
          'semantics');
      AppendName(Report.SkippedExtensions, IdText);
      Continue;
    end;
    if Plan.Id <> IdText then
      raise Refusal('CONFIG_EXTENSION_UNRESOLVED', 'extensions', 'binding');
    Verified := False;
    try
      Verified := Installer.Verify(Plan);
    except
      Verified := False;
    end;
    if not Verified then
      raise Refusal('CONFIG_EXTENSION_UNRESOLVED', 'extensions', 'binding');
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := Plan;
  end;
end;

function Preflight(Document: TJSONObject;
  const Bindings: TPraxoContract04Bindings;
  Report: TPraxoContract04AssemblyReport; MaxStepsCeiling: Int64;
  EffectiveNoPolicy: Boolean): TContract04Plan;
var
  AgentSpec, Governance, PolicySpec, ModelSpec, Credentials, ScopeSpec,
  Limits: TJSONObject;
  LimitsData, Requirements, ToolsArr, NamesArr, ScopeNamesVal: TJSONData;
  RequirementsList, ToolsList, NamesList: TJSONArray;
  MaxStepsData, TimeoutData: TJSONData;
  Index: Integer;
  RequirementText, PolicyBinding, ScopeMode, NameText, BindingText: UTF8String;
  Supported: Boolean;
  Tool: TPraxoContract04Tool;
  Policy: TPraxoContract04Policy;
  Model: TPraxoContract04Model;
  Hints: TPraxoContract04ModelHints;
  DeclaredNames, Names: TPraxoStringArray;
  Entry: TJSONObject;
begin
  Result := TContract04Plan.Create;
  AgentSpec := MapOrEmpty(PraxoContract04FieldOf(Document, 'agent'));
  Limits := MapOrEmpty(PraxoContract04FieldOf(AgentSpec, 'limits'));
  MaxStepsData := PraxoContract04FieldOf(Limits, 'maxSteps');
  if PraxoContract04IsPortableInt(MaxStepsData, 1) then
    Result.MaxSteps := Integer(PraxoContract04IntValue(MaxStepsData))
  else
    Result.MaxSteps := 8;
  if MaxStepsCeiling <> 0 then
  begin
    if (MaxStepsCeiling < 1) or
      (MaxStepsCeiling > PraxoContract04MaxPortableInt) then
      raise Refusal('CONFIG_HOST_LIMIT_INVALID', 'agent.limits.maxSteps',
        'semantics');
    if Result.MaxSteps > MaxStepsCeiling then
      raise Refusal('CONFIG_LIMIT_EXCEEDS_CEILING', 'agent.limits.maxSteps',
        'semantics');
  end;
  Result.McpEntries := PreflightMcp(Document, Bindings, Report);

  Requirements := PraxoContract04FieldOf(AgentSpec, 'requirements');
  if (Requirements <> nil) and (Requirements.JSONType = jtArray) then
  begin
    RequirementsList := TJSONArray(Requirements);
    for Index := 0 to RequirementsList.Count - 1 do
      if RequirementsList.Items[Index].JSONType = jtString then
      begin
        RequirementText := RequirementsList.Items[Index].AsString;
        Supported := PraxoContract04StringIn(Bindings.Capabilities,
          RequirementText);
        if Assigned(Bindings.SupportsCapability) then
        begin
          try
            Supported := Bindings.SupportsCapability(RequirementText);
          except
            Supported := False;
          end;
        end;
        if not Supported then
          raise Refusal('CONFIG_CAPABILITY_UNSUPPORTED', 'agent.requirements',
            'semantics');
      end;
  end;
  Result.Installer := Bindings.ExtensionInstaller;
  Result.Extensions := PreflightExtensions(Document, Bindings, Report);

  DeclaredNames := nil;
  Result.ToolNames := nil;
  Result.Tools := nil;
  ToolsArr := PraxoContract04FieldOf(AgentSpec, 'tools');
  if (ToolsArr <> nil) and (ToolsArr.JSONType = jtArray) then
  begin
    ToolsList := TJSONArray(ToolsArr);
    for Index := 0 to ToolsList.Count - 1 do
    begin
      Entry := MapOrEmpty(ToolsList.Items[Index]);
      NameText := PraxoContract04FieldText(Entry, 'name');
      BindingText := PraxoContract04FieldText(Entry, 'binding');
      Tool := nil;
      try
        if Assigned(Bindings.Tool) then
          Tool := Bindings.Tool(NameText, BindingText);
      except
        Tool := nil;
      end;
      if (Tool = nil) or (Tool.Name <> NameText) then
        raise Refusal('CONFIG_BINDING_UNRESOLVED', 'agent.tools', 'binding');
      AppendName(Result.ToolNames, NameText);
      SetLength(Result.Tools, Length(Result.Tools) + 1);
      Result.Tools[High(Result.Tools)] := Tool;
      AppendName(DeclaredNames, NameText);
    end;
  end;

  Governance := MapOrEmpty(PraxoContract04FieldOf(AgentSpec, 'governance'));
  PolicySpec := MapOrEmpty(PraxoContract04FieldOf(Governance, 'policy'));
  ScopeMode := PraxoContract04FieldText(PolicySpec, 'mode');
  PolicyBinding := PraxoContract04FieldText(PolicySpec, 'binding');
  if ScopeMode = 'required' then
  begin
    Policy := nil;
    try
      if Assigned(Bindings.Policy) then
        Policy := Bindings.Policy(PolicyBinding);
    except
      Policy := nil;
    end;
    if not Assigned(Policy) then
      raise Refusal('CONFIG_BINDING_UNRESOLVED', 'agent.governance.policy',
        'binding');
    Result.Policy := Policy;
  end
  else if not EffectiveNoPolicy then
    raise Refusal('CONFIG_POLICY_NOT_PERMITTED',
      'agent.governance.policy.mode', 'semantics');

  ModelSpec := MapOrEmpty(PraxoContract04FieldOf(AgentSpec, 'model'));
  Credentials := MapOrEmpty(PraxoContract04FieldOf(ModelSpec, 'credentials'));
  Hints.BaseUrl := PraxoContract04FieldText(ModelSpec, 'baseUrl');
  Hints.HasBaseUrl := Hints.BaseUrl <> '';
  Hints.CredentialEnv := PraxoContract04FieldText(Credentials, 'apiKeyEnv');
  Hints.HasCredentialEnv := Hints.CredentialEnv <> '';
  TimeoutData := PraxoContract04FieldOf(ModelSpec, 'timeoutMs');
  if PraxoContract04IsPortableInt(TimeoutData, 1) then
    Hints.TimeoutMs := PraxoContract04IntValue(TimeoutData)
  else
    Hints.TimeoutMs := 0;
  Hints.HasTimeout := TimeoutData <> nil;
  Model := nil;
  try
    if Assigned(Bindings.Model) then
      Model := Bindings.Model(
        PraxoContract04FieldText(ModelSpec, 'adapter'),
        PraxoContract04FieldText(ModelSpec, 'model'), Hints);
  except
    Model := nil;
  end;
  if Model = nil then
    raise Refusal('CONFIG_BINDING_UNRESOLVED', 'agent.model', 'binding');
  Result.Model := Model;

  ScopeSpec := MapOrEmpty(PraxoContract04FieldOf(Governance, 'toolScope'));
  ScopeMode := PraxoContract04FieldText(ScopeSpec, 'mode');
  Result.ScopeNames := nil;
  if ScopeMode = 'named' then
  begin
    NamesArr := PraxoContract04FieldOf(ScopeSpec, 'names');
    if (NamesArr <> nil) and (NamesArr.JSONType = jtArray) then
    begin
      NamesList := TJSONArray(NamesArr);
      for Index := 0 to NamesList.Count - 1 do
        if NamesList.Items[Index].JSONType = jtString then
          AppendName(Result.ScopeNames, NamesList.Items[Index].AsString);
    end;
  end
  else if ScopeMode = 'all-registered' then
  begin
    Names := DeclaredNames;
    Result.ScopeNames := nil;
    for Index := 0 to High(Names) do
      AppendName(Result.ScopeNames, Names[Index]);
  end
  else
  begin
    Result.ScopeNames := nil;
    SetLength(Result.ScopeNames, 0);
  end;
  ScopeNamesVal := nil;
  if ScopeNamesVal = nil then ;
end;

function PraxoContract04Assemble(const Text: UTF8String;
  const Bindings: TPraxoContract04Bindings; HostAllowNoPolicy: Boolean;
  AllowNoPolicy: Boolean; const InstalledContract: UTF8String;
  MaxStepsCeiling: Int64; OpenTimeoutMs: Integer;
  CleanupTimeoutMs: Integer): TPraxoContract04AssemblyHandle;
var
  Revision, ExpectedContract, ValidateCode, Digest: UTF8String;
  Lifetime: TPraxoContract04ResourceLifetime;
  Report: TPraxoContract04AssemblyReport;
  Document: TJSONObject;
  EffectiveNoPolicy: Boolean;
  Diagnostics, Combined, Cleanup: TPraxoContract04Diagnostics;
  Plan: TContract04Plan;
  Index: Integer;
  Operation: TPraxoContract04OpenOperation;
  Resource: TObject;
  Host: TPraxoContract04AssemblyHost;
  Options, EffectiveOptions: TPraxoCandidateOptions;
  Diag: TPraxoContract04Diagnostic;

  procedure RaiseOne(const Stage, Code, Path, MessageText: UTF8String);
  var
    List: TPraxoContract04Diagnostics;
  begin
    SetLength(List, 1);
    List[0].Stage := Stage;
    List[0].Code := Code;
    List[0].Path := Path;
    List[0].Message := MessageText;
    raise EPraxoContract04Config.CreateConfig(List);
  end;

begin
  if (OpenTimeoutMs <= 0) or (CleanupTimeoutMs <= 0) then
    raise Refusal('CONFIG_BINDING_UNRESOLVED', '', 'binding');
  if Length(Text) > PraxoContract04MaxInputBytes then
    RaiseOne('parse', 'CONFIG_JSON_TOO_LARGE', '', 'input limit exceeded');
  Revision := PraxoContract04Sha256Hex(Text);
  Lifetime := TPraxoContract04ResourceLifetime.Create(CleanupTimeoutMs);
  Report := TPraxoContract04AssemblyReport.Create(Lifetime, Revision);
  Document := nil;
  try
    try
      try
        Document := PraxoContract04ParseStrictDocument(Text);
      except
        on E: EPraxoContract04Json do
          RaiseOne('parse', E.Code, '', E.Message);
      end;
      EffectiveNoPolicy := HostAllowNoPolicy or AllowNoPolicy;
      if not PraxoContract04ValidateDocument(Document, EffectiveNoPolicy,
        Diagnostics) then
        raise EPraxoContract04Config.CreateConfig(Diagnostics);
      ExpectedContract := InstalledContract;
      if ExpectedContract = '' then
        ExpectedContract := PraxoContract04SpecVersion;
      if (ExpectedContract <> PraxoContract04SpecVersion) or
        (PraxoContract04FieldText(Document, 'contractVersion') <>
          ExpectedContract) then
        RaiseOne('semantics', 'CONFIG_CONTRACT_UNSUPPORTED', 'contractVersion',
          'execution contract is not supported by this implementation');
      Plan := Preflight(Document, Bindings, Report, MaxStepsCeiling,
        EffectiveNoPolicy);
      for Index := 0 to High(Plan.McpEntries) do
        if Assigned(Plan.McpEntries[Index].Plan.Open) then
        begin
          Operation := TMcpOpenOperation.Create(Plan.McpEntries[Index].Plan);
          Resource := Lifetime.OpenOwned(Plan.McpEntries[Index].Path,
            OpenTimeoutMs, Operation, 'binding', 'CONFIG_BINDING_UNRESOLVED');
          if Resource = nil then ;
        end;
      for Index := 0 to High(Plan.Extensions) do
      begin
        Operation := TExtensionOpenOperation.Create(Plan.Installer,
          Plan.Extensions[Index]);
        Resource := Lifetime.OpenOwned('extensions', OpenTimeoutMs, Operation,
          'binding', 'CONFIG_EXTENSION_UNRESOLVED');
        if Resource = nil then ;
        AppendName(Report.Extensions, Plan.Extensions[Index].Id);
      end;
      Host := TPraxoContract04AssemblyHost.Create(Plan.Model, Plan.ToolNames,
        Plan.Tools);
      Options := PraxoCandidateOptionsNew;
      Options.MaxSteps := Plan.MaxSteps;
      Options.HasToolScope := True;
      Options.AllowedTools := Plan.ScopeNames;
      Options.AllowAllRegisteredTools := False;
      Options.RequireToolScope := False;
      Options.RequirePolicy := Assigned(Plan.Policy);
      Options.AllowWithoutPolicy := not Assigned(Plan.Policy);
      Options.Policy := nil;
      Options.Authorize := nil;
      if Assigned(Plan.Policy) then
        Options.Authorize := @PraxoContract04AuthorizeBridge;
      ValidateCode := PraxoCandidateEffectiveOptions(Options,
        EffectiveOptions);
      if ValidateCode <> '' then
        RaiseOne('binding', 'CONFIG_ASSEMBLY_FAILED', 'agent',
          'governed assembly rejected the resolved configuration');
      Digest := PraxoContract04Sha256Hex(Document.AsJSON);
      Result := TPraxoContract04AssemblyHandle.Create(Report, Revision,
        Digest, Host, Options, Plan.Policy);
    except
      on E: EPraxoContract04Config do
      begin
        Cleanup := Lifetime.Release;
        SetLength(Combined, Length(E.Diagnostics) + Length(Cleanup));
        for Index := 0 to High(E.Diagnostics) do
          Combined[Index] := E.Diagnostics[Index];
        for Index := 0 to High(Cleanup) do
          Combined[Length(E.Diagnostics) + Index] := Cleanup[Index];
        raise EPraxoContract04Config.CreateConfig(Combined, Report, Cleanup);
      end;
      on E: Exception do
      begin
        Cleanup := Lifetime.Release;
        Diag.Stage := 'binding';
        Diag.Code := 'CONFIG_ASSEMBLY_FAILED';
        Diag.Path := 'agent';
        Diag.Message := 'candidate preparation failed';
        SetLength(Combined, 1 + Length(Cleanup));
        Combined[0] := Diag;
        for Index := 0 to High(Cleanup) do
          Combined[1 + Index] := Cleanup[Index];
        raise EPraxoContract04Config.CreateConfig(Combined, Report, Cleanup);
      end;
    end;
  finally
    Document.Free;
  end;
end;

function PraxoContract04AssembleBytes(const Text: UTF8String;
  const Bindings: TPraxoContract04Bindings; HostAllowNoPolicy: Boolean;
  AllowNoPolicy: Boolean; const InstalledContract: UTF8String;
  MaxStepsCeiling: Int64; OpenTimeoutMs: Integer;
  CleanupTimeoutMs: Integer): TPraxoContract04AssemblyHandle;
begin
  Result := PraxoContract04Assemble(Text, Bindings, HostAllowNoPolicy,
    AllowNoPolicy, InstalledContract, MaxStepsCeiling, OpenTimeoutMs,
    CleanupTimeoutMs);
end;

function PraxoContract04ConfigValidate(const Text: UTF8String;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoContract04Diagnostics): Boolean;
begin
  Result := PraxoContract04ValidateText(Text, HostAllowNoPolicy, Diagnostics);
end;

end.
