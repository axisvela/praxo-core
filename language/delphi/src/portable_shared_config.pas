unit portable_shared_config;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo, praxo_agent, portable_shared_parse,
  portable_shared_validation;

type
  TPraxoPortableSharedModelHints = record
    BaseUrl: UTF8String;
    CredentialEnv: UTF8String;
    TimeoutMs: Integer;
    HasBaseUrl: Boolean;
    HasCredentialEnv: Boolean;
    HasTimeout: Boolean;
  end;

  TPraxoPortableSharedModelFactory = function(const Adapter, ModelName: UTF8String;
    const Hints: TPraxoPortableSharedModelHints): TObject;
  TPraxoPortableSharedToolFactory = function(const Name, Binding: UTF8String): TObject;
  TPraxoPortableSharedPolicyFactory = function(const Binding: UTF8String): TPraxoAgentPolicyHook;
  TPraxoPortableSharedExtensionResolver = function(const Id: UTF8String;
    Config: TJSONObject): Boolean;

  TPraxoPortableSharedExtensionPlan = record
    Id: UTF8String;
    Version: UTF8String;
    Digest: UTF8String;
    Permissions: TPraxoStringArray;
  end;

  TPraxoPortableSharedExtensionPlanFactory = function(const Id: UTF8String;
    Config: TJSONObject): TPraxoPortableSharedExtensionPlan;
  TPraxoPortableSharedExtensionInstall = function(
    const Plan: TPraxoPortableSharedExtensionPlan): Boolean;
  TPraxoPortableSharedExtensionActivate = function(
    const Plan: TPraxoPortableSharedExtensionPlan): Boolean;
  TPraxoPortableSharedExtensionCleanup = function(
    const Plan: TPraxoPortableSharedExtensionPlan): Boolean;

  TPraxoPortableSharedMCPServerBinding = record
    Id: UTF8String;
    BindingName: UTF8String;
    Capabilities: TPraxoStringArray;
  end;

  TPraxoPortableSharedMCPFactory = function(const Id,
    BindingName: UTF8String): TPraxoPortableSharedMCPServerBinding;

  TPraxoPortableSharedBindings = record
    Model: TPraxoPortableSharedModelFactory;
    ModelWithHints: TPraxoPortableSharedModelFactory;
    Tool: TPraxoPortableSharedToolFactory;
    Policy: TPraxoPortableSharedPolicyFactory;
    ResolveExtension: TPraxoPortableSharedExtensionResolver;
    ExtensionPlan: TPraxoPortableSharedExtensionPlanFactory;
    ExtensionInstall: TPraxoPortableSharedExtensionInstall;
    ExtensionActivate: TPraxoPortableSharedExtensionActivate;
    ExtensionCleanup: TPraxoPortableSharedExtensionCleanup;
    McpServer: TPraxoPortableSharedMCPFactory;
    Capabilities: TPraxoStringArray;
    Extensions: TPraxoStringArray;
    HostAllowNoPolicy: Boolean;
    MaxStepsCeiling: Integer;
  end;

  TPraxoPortableSharedTool = record
    Name: UTF8String;
    Binding: UTF8String;
    Instance: TObject;
  end;

  TPraxoPortableSharedTools = array of TPraxoPortableSharedTool;

  TPraxoPortableSharedExtension = record
    Id: UTF8String;
    Required: Boolean;
  end;

  TPraxoPortableSharedExtensions = array of TPraxoPortableSharedExtension;

  TPraxoPortableSharedLoadResult = record
    Options: TPraxoAgentOptions;
    ModelAdapter: UTF8String;
    ModelName: UTF8String;
    ModelHints: TPraxoPortableSharedModelHints;
    Model: TObject;
    PolicyMode: UTF8String;
    PolicyBinding: UTF8String;
    ScopeMode: UTF8String;
    AllowedToolNames: TPraxoStringArray;
    MaxSteps: Integer;
    Tools: TPraxoPortableSharedTools;
    Extensions: TPraxoPortableSharedExtensions;
    SkippedExtensions: TPraxoPortableSharedExtensions;
    MCPServers: TPraxoStringArray;
    SkippedMCPServers: TPraxoStringArray;
  end;

function PraxoPortableSharedLoad(const Text: UTF8String;
  const Bindings: TPraxoPortableSharedBindings;
  out Loaded: TPraxoPortableSharedLoadResult;
  out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;

implementation

const
  PraxoPortableSharedNoScopeToolPrefix = #1'praxo.portable.scope.none.v1';

procedure CleanupApplied(
  const Bindings: TPraxoPortableSharedBindings;
  const Plans: array of TPraxoPortableSharedExtensionPlan;
  Count: Integer);
var
  Index: Integer;
begin
  if not Assigned(Bindings.ExtensionCleanup) then
    Exit;
  for Index := Count - 1 downto 0 do
    try
      Bindings.ExtensionCleanup(Plans[Index]);
    except
    end;
end;

procedure ClearResult(out Loaded: TPraxoPortableSharedLoadResult);
begin
  Loaded.Options := PraxoAgentOptionsNew;
  Loaded.ModelAdapter := '';
  Loaded.ModelName := '';
  Loaded.ModelHints.BaseUrl := '';
  Loaded.ModelHints.CredentialEnv := '';
  Loaded.ModelHints.TimeoutMs := 0;
  Loaded.ModelHints.HasBaseUrl := False;
  Loaded.ModelHints.HasCredentialEnv := False;
  Loaded.ModelHints.HasTimeout := False;
  Loaded.Model := nil;
  Loaded.PolicyMode := '';
  Loaded.PolicyBinding := '';
  Loaded.ScopeMode := '';
  SetLength(Loaded.AllowedToolNames, 0);
  Loaded.MaxSteps := PraxoPortableSharedDefaultMaxSteps;
  SetLength(Loaded.Tools, 0);
  SetLength(Loaded.Extensions, 0);
  SetLength(Loaded.SkippedExtensions, 0);
  SetLength(Loaded.MCPServers, 0);
  SetLength(Loaded.SkippedMCPServers, 0);
end;

procedure AddAssembly(var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Code, Path: UTF8String);
var
  Index: Integer;
begin
  Index := Length(Diagnostics);
  SetLength(Diagnostics, Index + 1);
  Diagnostics[Index].Stage := 'assembly';
  Diagnostics[Index].Code := Code;
  Diagnostics[Index].Path := Path;
end;

procedure AddSemantics(var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Code, Path: UTF8String);
var
  Index: Integer;
begin
  Index := Length(Diagnostics);
  SetLength(Diagnostics, Index + 1);
  Diagnostics[Index].Stage := 'semantics';
  Diagnostics[Index].Code := Code;
  Diagnostics[Index].Path := Path;
end;

procedure AddBinding(var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Code, Path: UTF8String);
var
  Index: Integer;
begin
  Index := Length(Diagnostics);
  SetLength(Diagnostics, Index + 1);
  Diagnostics[Index].Stage := 'binding';
  Diagnostics[Index].Code := Code;
  Diagnostics[Index].Path := Path;
end;

procedure AddExtension(var Extensions: TPraxoPortableSharedExtensions;
  const Id: UTF8String; Required: Boolean);
var
  Index: Integer;
begin
  Index := Length(Extensions);
  SetLength(Extensions, Index + 1);
  Extensions[Index].Id := Id;
  Extensions[Index].Required := Required;
end;

procedure DropToolInstances(var Tools: TPraxoPortableSharedTools);
var
  Index: Integer;
begin
  for Index := 0 to High(Tools) do
    Tools[Index].Instance.Free;
  SetLength(Tools, 0);
end;

function BindingForName(const Names, Bindings: TPraxoStringArray;
  const Name: UTF8String): UTF8String;
var
  Index: Integer;
begin
  Result := '';
  for Index := 0 to High(Names) do
    if Names[Index] = Name then
      Exit(Bindings[Index]);
end;

function NoScopeTool: UTF8String;
begin
  Result := PraxoPortableSharedNoScopeToolPrefix;
end;

function PraxoPortableSharedLoad(const Text: UTF8String;
  const Bindings: TPraxoPortableSharedBindings;
  out Loaded: TPraxoPortableSharedLoadResult;
  out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Root, Agent, ModelNode, Governance, PolicyNode, ScopeNode, LimitsNode: TJSONObject;
  ToolsNode, NamesNode, ExtensionsNode, ServersNode, CapsNode: TJSONArray;
  Data: TJSONData;
  DeclaredNames, DeclaredBindings, Allowed, OptionTools: TPraxoStringArray;
  Hints: TPraxoPortableSharedModelHints;
  Steps: Int64;
  PolicyMode, ScopeMode, Name, Binding: UTF8String;
  PolicyHook: TPraxoAgentPolicyHook;
  Success: Boolean;
  Index, Previous, CapIndex: Integer;
  Extension, Server: TJSONObject;
  McpInstance: TPraxoPortableSharedMCPServerBinding;
  McpMatched, McpMissing, Required: Boolean;
  Plan: TPraxoPortableSharedExtensionPlan;
  PlanFailed, InstallOk, ActivateOk: Boolean;
  PendingPlans: array of TPraxoPortableSharedExtensionPlan;
  PendingNames: TPraxoStringArray;
  PendingConfigs: array of TJSONObject;
  PendingHasPlan, PendingRequired: array of Boolean;
  PendingCount, AppliedCount: Integer;
  ToolInstance: TObject;
begin
  ClearResult(Loaded);
  SetLength(Diagnostics, 0);
  SetLength(PendingNames, 0);
  SetLength(PendingPlans, 0);
  SetLength(PendingConfigs, 0);
  SetLength(PendingHasPlan, 0);
  SetLength(PendingRequired, 0);
  Result := False;
  if not PraxoPortableSharedParseText(Text, Root, Diagnostics) then
    Exit;
  Success := False;
  try
    if not PraxoPortableSharedValidateDocument(Root, Bindings.HostAllowNoPolicy,
      Diagnostics) then
      Exit;
    if PraxoPortableSharedFieldText(Root, 'contractVersion') <>
      PraxoPortableSharedContractVersion then
    begin
      AddAssembly(Diagnostics, 'CONFIG_CONTRACT_UNSUPPORTED', 'contractVersion');
      Exit;
    end;
    Agent := PraxoPortableSharedFieldObject(Root, 'agent');
    Steps := PraxoPortableSharedDefaultMaxSteps;
    LimitsNode := PraxoPortableSharedFieldObject(Agent, 'limits');
    if (LimitsNode <> nil) and
      (PraxoPortableSharedFieldOf(LimitsNode, 'maxSteps') <> nil) then
      Steps := PraxoPortableSharedFieldInt(LimitsNode, 'maxSteps',
        PraxoPortableSharedDefaultMaxSteps);
    if (Bindings.MaxStepsCeiling > 0) and (Steps > Bindings.MaxStepsCeiling) then
    begin
      AddAssembly(Diagnostics, 'CONFIG_MAX_STEPS_CEILING', 'agent.limits.maxSteps');
      Exit;
    end;
    Data := PraxoPortableSharedFieldOf(Agent, 'requirements');
    if (Data <> nil) and (Data.JSONType = jtArray) then
      for Index := 0 to TJSONArray(Data).Count - 1 do
        if not PraxoPortableSharedStringIn(Bindings.Capabilities,
          TJSONArray(Data).Items[Index].AsString) then
        begin
          AddAssembly(Diagnostics, 'CONFIG_CAPABILITY_UNSUPPORTED', 'agent.requirements');
          Exit;
        end;
    ServersNode := PraxoPortableSharedFieldArray(Root, 'mcpServers');
    if ServersNode <> nil then
      for Index := 0 to ServersNode.Count - 1 do
      begin
        Server := TJSONObject(ServersNode.Items[Index]);
        Name := PraxoPortableSharedFieldText(Server, 'id');
        Binding := PraxoPortableSharedFieldText(Server, 'binding');
        Required := PraxoPortableSharedFieldBool(Server, 'required', True);
        McpInstance.Id := '';
        McpInstance.BindingName := '';
        SetLength(McpInstance.Capabilities, 0);
        if Assigned(Bindings.McpServer) then
          McpInstance := Bindings.McpServer(Name, Binding);
        McpMatched := (McpInstance.Id <> '') and (McpInstance.Id = Name) and
          (McpInstance.BindingName = Binding);
        if not McpMatched then
        begin
          if Required then
          begin
            AddBinding(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'mcpServers');
            Exit;
          end;
          SetLength(Loaded.SkippedMCPServers, Length(Loaded.SkippedMCPServers) + 1);
          Loaded.SkippedMCPServers[High(Loaded.SkippedMCPServers)] := Name;
          Continue;
        end;
        McpMissing := False;
        CapsNode := PraxoPortableSharedFieldArray(Server, 'capabilities');
        if CapsNode <> nil then
          for CapIndex := 0 to CapsNode.Count - 1 do
            if (CapsNode.Items[CapIndex].JSONType <> jtString) or
              not PraxoPortableSharedStringIn(McpInstance.Capabilities,
                CapsNode.Items[CapIndex].AsString) then
            begin
              McpMissing := True;
              Break;
            end;
        if McpMissing then
        begin
          if Required then
          begin
            AddBinding(Diagnostics, 'CONFIG_BINDING_UNRESOLVED',
              'mcpServers.capabilities');
            Exit;
          end;
          SetLength(Loaded.SkippedMCPServers, Length(Loaded.SkippedMCPServers) + 1);
          Loaded.SkippedMCPServers[High(Loaded.SkippedMCPServers)] := Name;
          Continue;
        end;
        SetLength(Loaded.MCPServers, Length(Loaded.MCPServers) + 1);
        Loaded.MCPServers[High(Loaded.MCPServers)] := Name;
      end;
    ExtensionsNode := PraxoPortableSharedFieldArray(Root, 'extensions');
    if ExtensionsNode <> nil then
      for Index := 0 to ExtensionsNode.Count - 1 do
      begin
        Extension := TJSONObject(ExtensionsNode.Items[Index]);
        Name := PraxoPortableSharedFieldText(Extension, 'id');
        Required := PraxoPortableSharedFieldBool(Extension, 'required', True);
        if Assigned(Bindings.ExtensionPlan) then
        begin
          PlanFailed := False;
          try
            Plan := Bindings.ExtensionPlan(Name,
              PraxoPortableSharedFieldObject(Extension, 'config'));
          except
            PlanFailed := True;
          end;
          if PlanFailed then
          begin
            if Required then
            begin
              AddSemantics(Diagnostics, 'CONFIG_EXTENSION_UNSUPPORTED', 'extensions');
              Exit;
            end;
            AddExtension(Loaded.SkippedExtensions, Name, Required);
            Continue;
          end;
          if Plan.Id <> Name then
          begin
            AddBinding(Diagnostics, 'CONFIG_EXTENSION_UNRESOLVED', 'extensions');
            Exit;
          end;
          PendingCount := Length(PendingNames) + 1;
          SetLength(PendingNames, PendingCount);
          SetLength(PendingPlans, PendingCount);
          SetLength(PendingConfigs, PendingCount);
          SetLength(PendingHasPlan, PendingCount);
          SetLength(PendingRequired, PendingCount);
          PendingNames[PendingCount - 1] := Name;
          PendingPlans[PendingCount - 1] := Plan;
          PendingConfigs[PendingCount - 1] :=
            PraxoPortableSharedFieldObject(Extension, 'config');
          PendingHasPlan[PendingCount - 1] := True;
          PendingRequired[PendingCount - 1] := Required;
          Continue;
        end;
        if PraxoPortableSharedStringIn(Bindings.Extensions, Name) then
        begin
          PendingCount := Length(PendingNames) + 1;
          SetLength(PendingNames, PendingCount);
          SetLength(PendingPlans, PendingCount);
          SetLength(PendingConfigs, PendingCount);
          SetLength(PendingHasPlan, PendingCount);
          SetLength(PendingRequired, PendingCount);
          PendingNames[PendingCount - 1] := Name;
          PendingConfigs[PendingCount - 1] :=
            PraxoPortableSharedFieldObject(Extension, 'config');
          PendingHasPlan[PendingCount - 1] := False;
          PendingRequired[PendingCount - 1] := Required;
        end
        else if Required then
        begin
          AddAssembly(Diagnostics, 'CONFIG_EXTENSION_UNSUPPORTED', 'extensions');
          Exit;
        end
        else
          AddExtension(Loaded.SkippedExtensions, Name, Required);
      end;
    Hints.BaseUrl := '';
    Hints.CredentialEnv := '';
    Hints.TimeoutMs := 0;
    Hints.HasBaseUrl := False;
    Hints.HasCredentialEnv := False;
    Hints.HasTimeout := False;
    ModelNode := PraxoPortableSharedFieldObject(Agent, 'model');
    Data := PraxoPortableSharedFieldOf(ModelNode, 'baseUrl');
    if (Data <> nil) and (Data.JSONType = jtString) then
    begin
      Hints.BaseUrl := Data.AsString;
      Hints.HasBaseUrl := True;
    end;
    Data := PraxoPortableSharedFieldOf(ModelNode, 'credentials');
    if (Data <> nil) and (Data.JSONType = jtObject) then
    begin
      Hints.CredentialEnv := PraxoPortableSharedFieldText(TJSONObject(Data), 'apiKeyEnv');
      Hints.HasCredentialEnv := Hints.CredentialEnv <> '';
    end;
    Data := PraxoPortableSharedFieldOf(ModelNode, 'timeoutMs');
    if Data <> nil then
    begin
      Hints.TimeoutMs := Integer(PraxoPortableSharedFieldInt(ModelNode, 'timeoutMs', 0));
      Hints.HasTimeout := True;
    end;
    if not (Assigned(Bindings.ModelWithHints) or Assigned(Bindings.Model)) then
    begin
      AddAssembly(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'agent.model');
      Exit;
    end;
    if Assigned(Bindings.ModelWithHints) then
      Loaded.Model := Bindings.ModelWithHints(
        PraxoPortableSharedFieldText(ModelNode, 'adapter'),
        PraxoPortableSharedFieldText(ModelNode, 'model'), Hints)
    else
      Loaded.Model := Bindings.Model(
        PraxoPortableSharedFieldText(ModelNode, 'adapter'),
        PraxoPortableSharedFieldText(ModelNode, 'model'), Hints);
    if Loaded.Model = nil then
    begin
      AddAssembly(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'agent.model');
      Exit;
    end;
    Loaded.ModelAdapter := PraxoPortableSharedFieldText(ModelNode, 'adapter');
    Loaded.ModelName := PraxoPortableSharedFieldText(ModelNode, 'model');
    Loaded.ModelHints := Hints;
    SetLength(DeclaredNames, 0);
    SetLength(DeclaredBindings, 0);
    ToolsNode := PraxoPortableSharedFieldArray(Agent, 'tools');
    if ToolsNode <> nil then
      for Index := 0 to ToolsNode.Count - 1 do
      begin
        SetLength(DeclaredNames, Length(DeclaredNames) + 1);
        SetLength(DeclaredBindings, Length(DeclaredBindings) + 1);
        DeclaredNames[High(DeclaredNames)] :=
          PraxoPortableSharedFieldText(TJSONObject(ToolsNode.Items[Index]), 'name');
        DeclaredBindings[High(DeclaredBindings)] :=
          PraxoPortableSharedFieldText(TJSONObject(ToolsNode.Items[Index]), 'binding');
      end;
    Governance := PraxoPortableSharedFieldObject(Agent, 'governance');
    ScopeNode := PraxoPortableSharedFieldObject(Governance, 'toolScope');
    ScopeMode := PraxoPortableSharedFieldText(ScopeNode, 'mode');
    SetLength(Allowed, 0);
    if ScopeMode = 'named' then
    begin
      NamesNode := PraxoPortableSharedFieldArray(ScopeNode, 'names');
      if NamesNode <> nil then
        for Index := 0 to NamesNode.Count - 1 do
        begin
          SetLength(Allowed, Length(Allowed) + 1);
          Allowed[High(Allowed)] := NamesNode.Items[Index].AsString;
        end;
    end
    else if ScopeMode = 'all-registered' then
    begin
      SetLength(Allowed, Length(DeclaredNames));
      for Index := 0 to High(DeclaredNames) do
        Allowed[Index] := DeclaredNames[Index];
    end
    else if ScopeMode <> 'none' then
    begin
      AddAssembly(Diagnostics, 'CONFIG_SCHEMA_INVALID', 'agent.governance.toolScope');
      Exit;
    end;
    for Index := 0 to High(Allowed) do
    begin
      Name := Allowed[Index];
      Binding := BindingForName(DeclaredNames, DeclaredBindings, Name);
      if not Assigned(Bindings.Tool) then
      begin
        AddAssembly(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'agent.tools');
        Exit;
      end;
      ToolInstance := Bindings.Tool(Name, Binding);
      if ToolInstance = nil then
      begin
        AddAssembly(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'agent.tools');
        Exit;
      end;
      Previous := Length(Loaded.Tools);
      SetLength(Loaded.Tools, Previous + 1);
      Loaded.Tools[Previous].Name := Name;
      Loaded.Tools[Previous].Binding := Binding;
      Loaded.Tools[Previous].Instance := ToolInstance;
    end;
    PolicyNode := PraxoPortableSharedFieldObject(Governance, 'policy');
    PolicyMode := PraxoPortableSharedFieldText(PolicyNode, 'mode');
    PolicyHook := nil;
    if PolicyMode = 'required' then
    begin
      if not Assigned(Bindings.Policy) then
      begin
        AddAssembly(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'agent.governance.policy');
        Exit;
      end;
      PolicyHook := Bindings.Policy(PraxoPortableSharedFieldText(PolicyNode, 'binding'));
      if not Assigned(PolicyHook) then
      begin
        AddAssembly(Diagnostics, 'CONFIG_BINDING_UNRESOLVED', 'agent.governance.policy');
        Exit;
      end;
    end;
    AppliedCount := 0;
    for Index := 0 to High(PendingNames) do
    begin
      if PendingHasPlan[Index] then
      begin
        InstallOk := Assigned(Bindings.ExtensionInstall);
        if InstallOk then
          try
            InstallOk := Bindings.ExtensionInstall(PendingPlans[Index]);
          except
            InstallOk := False;
          end;
        if not InstallOk then
        begin
          CleanupApplied(Bindings, PendingPlans, AppliedCount);
          AddBinding(Diagnostics, 'CONFIG_EXTENSION_UNRESOLVED', 'extensions');
          Exit;
        end;
        ActivateOk := Assigned(Bindings.ExtensionActivate);
        if ActivateOk then
          try
            ActivateOk := Bindings.ExtensionActivate(PendingPlans[Index]);
          except
            ActivateOk := False;
          end;
        if not ActivateOk then
        begin
          CleanupApplied(Bindings, PendingPlans, AppliedCount + 1);
          AddBinding(Diagnostics, 'CONFIG_EXTENSION_UNRESOLVED', 'extensions');
          Exit;
        end;
        Inc(AppliedCount);
      end
      else if Assigned(Bindings.ResolveExtension) and
        not Bindings.ResolveExtension(PendingNames[Index],
          PendingConfigs[Index]) then
      begin
        AddBinding(Diagnostics, 'CONFIG_EXTENSION_UNRESOLVED', 'extensions');
        Exit;
      end;
      AddExtension(Loaded.Extensions, PendingNames[Index],
        PendingRequired[Index]);
    end;
    Loaded.Options.MaxSteps := Integer(Steps);
    Loaded.Options.RequirePolicy := PolicyMode = 'required';
    Loaded.Options.Policy := PolicyHook;
    if (ScopeMode = 'none') or ((ScopeMode = 'all-registered') and
      (Length(Allowed) = 0)) then
    begin
      SetLength(OptionTools, 1);
      OptionTools[0] := NoScopeTool;
    end
    else
      OptionTools := Allowed;
    Loaded.Options.AllowedTools := OptionTools;
    Loaded.Options.RequireToolScope := True;
    Loaded.PolicyMode := PolicyMode;
    Loaded.PolicyBinding := PraxoPortableSharedFieldText(PolicyNode, 'binding');
    Loaded.ScopeMode := ScopeMode;
    Loaded.AllowedToolNames := Allowed;
    Loaded.MaxSteps := Integer(Steps);
    Success := True;
    Result := True;
  finally
    if not Success then
    begin
      if Loaded.Model <> nil then
        FreeAndNil(Loaded.Model);
      DropToolInstances(Loaded.Tools);
      SetLength(Loaded.Extensions, 0);
      SetLength(Loaded.SkippedExtensions, 0);
      SetLength(Loaded.MCPServers, 0);
      SetLength(Loaded.SkippedMCPServers, 0);
    end;
    Root.Free;
  end;
end;

end.
