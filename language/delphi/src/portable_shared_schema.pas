unit portable_shared_schema;
{$mode objfpc}{$H+}

interface

uses
  fpjson, portable_shared_parse, portable_shared_rules;

function PraxoPortableSharedValidateSchema(Root: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;

implementation

function SchemaFail(var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Path: UTF8String): Boolean;
begin
  PraxoPortableSharedAddDiagnostic(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path);
  Result := False;
end;

function SchemaModel(Model: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
  Value: Int64;
  Url: UTF8String;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Model,
    ['adapter', 'model', 'baseUrl', 'credentials', 'timeoutMs']) then
    Exit(SchemaFail(Diagnostics, 'agent.model'));
  if Length(PraxoPortableSharedFieldText(Model, 'adapter')) = 0 then
    Exit(SchemaFail(Diagnostics, 'agent.model'));
  if Length(PraxoPortableSharedFieldText(Model, 'model')) = 0 then
    Exit(SchemaFail(Diagnostics, 'agent.model'));
  Data := PraxoPortableSharedFieldOf(Model, 'baseUrl');
  if Data <> nil then
  begin
    if Data.JSONType <> jtString then
      Exit(SchemaFail(Diagnostics, 'agent.model.baseUrl'));
    Url := Data.AsString;
    if (Copy(Url, 1, 7) <> 'http://') and (Copy(Url, 1, 8) <> 'https://') then
      Exit(SchemaFail(Diagnostics, 'agent.model.baseUrl'));
  end;
  Data := PraxoPortableSharedFieldOf(Model, 'credentials');
  if Data <> nil then
  begin
    if Data.JSONType <> jtObject then
      Exit(SchemaFail(Diagnostics, 'agent.model.credentials'));
    if not PraxoPortableSharedOnlyKeys(TJSONObject(Data), ['apiKeyEnv']) then
      Exit(SchemaFail(Diagnostics, 'agent.model.credentials'));
    if not PraxoPortableSharedIsEnvName(
      PraxoPortableSharedFieldText(TJSONObject(Data), 'apiKeyEnv')) then
      Exit(SchemaFail(Diagnostics, 'agent.model.credentials.apiKeyEnv'));
  end;
  Data := PraxoPortableSharedFieldOf(Model, 'timeoutMs');
  if (Data <> nil) and not PraxoPortableSharedIntegerInRange(Data, 1, 2147483647, Value) then
    Exit(SchemaFail(Diagnostics, 'agent.model.timeoutMs'));
  Result := True;
end;

function SchemaPolicy(Policy: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
  Mode: UTF8String;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Policy, ['mode', 'binding']) then
    Exit(SchemaFail(Diagnostics, 'agent.governance.policy'));
  Data := PraxoPortableSharedFieldOf(Policy, 'mode');
  if (Data = nil) or (Data.JSONType <> jtString) then
    Exit(SchemaFail(Diagnostics, 'agent.governance.policy'));
  Mode := Data.AsString;
  if (Mode <> 'required') and (Mode <> 'none') then
    Exit(SchemaFail(Diagnostics, 'agent.governance.policy.mode'));
  Data := PraxoPortableSharedFieldOf(Policy, 'binding');
  if Mode = 'required' then
  begin
    if (Data = nil) or (Data.JSONType <> jtString) or (Length(Data.AsString) = 0) then
      Exit(SchemaFail(Diagnostics, 'agent.governance.policy.binding'));
  end
  else if Data <> nil then
    Exit(SchemaFail(Diagnostics, 'agent.governance.policy.binding'));
  Result := True;
end;

function SchemaToolScope(Scope: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
  Names: TJSONArray;
  Mode, Name: UTF8String;
  Index, Previous: Integer;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Scope, ['mode', 'names']) then
    Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope'));
  Data := PraxoPortableSharedFieldOf(Scope, 'mode');
  if (Data = nil) or (Data.JSONType <> jtString) then
    Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope'));
  Mode := Data.AsString;
  if (Mode <> 'none') and (Mode <> 'named') and (Mode <> 'all-registered') then
    Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope.mode'));
  Data := PraxoPortableSharedFieldOf(Scope, 'names');
  if Mode = 'named' then
  begin
    if (Data = nil) or (Data.JSONType <> jtArray) then
      Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope.names'));
    Names := TJSONArray(Data);
    if Names.Count = 0 then
      Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope.names'));
    for Index := 0 to Names.Count - 1 do
    begin
      if (Names.Items[Index].JSONType <> jtString) or
        (Length(Names.Items[Index].AsString) = 0) then
        Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope.names'));
      Name := Names.Items[Index].AsString;
      for Previous := 0 to Index - 1 do
        if Names.Items[Previous].AsString = Name then
          Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope.names'));
    end;
  end
  else if Data <> nil then
    Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope.names'));
  Result := True;
end;

function SchemaTools(Tools: TJSONArray;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Index: Integer;
  Tool: TJSONObject;
begin
  Result := False;
  for Index := 0 to Tools.Count - 1 do
  begin
    if Tools.Items[Index].JSONType <> jtObject then
      Exit(SchemaFail(Diagnostics, 'agent.tools'));
    Tool := TJSONObject(Tools.Items[Index]);
    if not PraxoPortableSharedOnlyKeys(Tool, ['name', 'binding']) then
      Exit(SchemaFail(Diagnostics, 'agent.tools'));
    if Length(PraxoPortableSharedFieldText(Tool, 'name')) = 0 then
      Exit(SchemaFail(Diagnostics, 'agent.tools'));
    if Length(PraxoPortableSharedFieldText(Tool, 'binding')) = 0 then
      Exit(SchemaFail(Diagnostics, 'agent.tools'));
  end;
  Result := True;
end;

function SchemaLimits(Limits: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
  Value: Int64;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Limits, ['maxSteps']) then
    Exit(SchemaFail(Diagnostics, 'agent.limits'));
  Data := PraxoPortableSharedFieldOf(Limits, 'maxSteps');
  if (Data <> nil) and not PraxoPortableSharedIntegerInRange(Data, 1, 2147483647, Value) then
    Exit(SchemaFail(Diagnostics, 'agent.limits.maxSteps'));
  Result := True;
end;

function SchemaRequirements(Requirements: TJSONArray;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Index, Previous: Integer;
  Value: UTF8String;
begin
  Result := False;
  for Index := 0 to Requirements.Count - 1 do
  begin
    if Requirements.Items[Index].JSONType <> jtString then
      Exit(SchemaFail(Diagnostics, 'agent.requirements'));
    Value := Requirements.Items[Index].AsString;
    if not PraxoPortableSharedIsRequirement(Value) then
      Exit(SchemaFail(Diagnostics, 'agent.requirements'));
    for Previous := 0 to Index - 1 do
      if Requirements.Items[Previous].AsString = Value then
        Exit(SchemaFail(Diagnostics, 'agent.requirements'));
  end;
  Result := True;
end;

function SchemaExtensions(Extensions: TJSONArray;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Index: Integer;
  Extension: TJSONObject;
  Data: TJSONData;
begin
  Result := False;
  for Index := 0 to Extensions.Count - 1 do
  begin
    if Extensions.Items[Index].JSONType <> jtObject then
      Exit(SchemaFail(Diagnostics, 'extensions'));
    Extension := TJSONObject(Extensions.Items[Index]);
    if not PraxoPortableSharedOnlyKeys(Extension, ['id', 'required', 'config']) then
      Exit(SchemaFail(Diagnostics, 'extensions'));
    Data := PraxoPortableSharedFieldOf(Extension, 'id');
    if (Data = nil) or (Data.JSONType <> jtString) or
      not PraxoPortableSharedIsExtensionId(Data.AsString) then
      Exit(SchemaFail(Diagnostics, 'extensions[].id'));
    Data := PraxoPortableSharedFieldOf(Extension, 'required');
    if (Data <> nil) and (Data.JSONType <> jtBoolean) then
      Exit(SchemaFail(Diagnostics, 'extensions[].required'));
    Data := PraxoPortableSharedFieldOf(Extension, 'config');
    if (Data <> nil) and (Data.JSONType <> jtObject) then
      Exit(SchemaFail(Diagnostics, 'extensions[].config'));
  end;
  Result := True;
end;

function SchemaMCPServers(Servers: TJSONArray;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Index, CapIndex, Previous: Integer;
  Server: TJSONObject;
  Data: TJSONData;
  Capabilities: TJSONArray;
  Value: UTF8String;
begin
  Result := False;
  for Index := 0 to Servers.Count - 1 do
  begin
    if Servers.Items[Index].JSONType <> jtObject then
      Exit(SchemaFail(Diagnostics, 'mcpServers'));
    Server := TJSONObject(Servers.Items[Index]);
    if not PraxoPortableSharedOnlyKeys(Server,
      ['id', 'transport', 'required', 'capabilities', 'binding']) then
      Exit(SchemaFail(Diagnostics, 'mcpServers'));
    Data := PraxoPortableSharedFieldOf(Server, 'id');
    if (Data = nil) or (Data.JSONType <> jtString) or
      not PraxoPortableSharedIsExtensionId(Data.AsString) then
      Exit(SchemaFail(Diagnostics, 'mcpServers[].id'));
    Data := PraxoPortableSharedFieldOf(Server, 'transport');
    if (Data = nil) or (Data.JSONType <> jtString) or
      (Data.AsString <> 'host-bound') then
      Exit(SchemaFail(Diagnostics, 'mcpServers[].transport'));
    Data := PraxoPortableSharedFieldOf(Server, 'required');
    if (Data <> nil) and (Data.JSONType <> jtBoolean) then
      Exit(SchemaFail(Diagnostics, 'mcpServers[].required'));
    Data := PraxoPortableSharedFieldOf(Server, 'binding');
    if (Data = nil) or (Data.JSONType <> jtString) or
      (Length(Data.AsString) = 0) then
      Exit(SchemaFail(Diagnostics, 'mcpServers[].binding'));
    Data := PraxoPortableSharedFieldOf(Server, 'capabilities');
    if Data <> nil then
    begin
      if Data.JSONType <> jtArray then
        Exit(SchemaFail(Diagnostics, 'mcpServers[].capabilities'));
      Capabilities := TJSONArray(Data);
      for CapIndex := 0 to Capabilities.Count - 1 do
      begin
        if Capabilities.Items[CapIndex].JSONType <> jtString then
          Exit(SchemaFail(Diagnostics, 'mcpServers[].capabilities'));
        Value := Capabilities.Items[CapIndex].AsString;
        if (Value <> 'tools.list') and (Value <> 'tools.call') and
          (Value <> 'tools.read') then
          Exit(SchemaFail(Diagnostics, 'mcpServers[].capabilities'));
        for Previous := 0 to CapIndex - 1 do
          if (Capabilities.Items[Previous].JSONType = jtString) and
            (Capabilities.Items[Previous].AsString = Value) then
            Exit(SchemaFail(Diagnostics, 'mcpServers[].capabilities'));
      end;
    end;
  end;
  Result := True;
end;

function SchemaGovernance(Governance: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Governance, ['policy', 'toolScope']) then
    Exit(SchemaFail(Diagnostics, 'agent.governance'));
  Data := PraxoPortableSharedFieldOf(Governance, 'policy');
  if Data <> nil then
  begin
    if Data.JSONType <> jtObject then
      Exit(SchemaFail(Diagnostics, 'agent.governance.policy'));
    if not SchemaPolicy(TJSONObject(Data), Diagnostics) then
      Exit;
  end;
  Data := PraxoPortableSharedFieldOf(Governance, 'toolScope');
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Diagnostics, 'agent.governance.toolScope'));
  Result := SchemaToolScope(TJSONObject(Data), Diagnostics);
end;

function SchemaAgent(Agent: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Agent,
    ['model', 'governance', 'tools', 'limits', 'requirements']) then
    Exit(SchemaFail(Diagnostics, 'agent'));
  Data := PraxoPortableSharedFieldOf(Agent, 'model');
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Diagnostics, 'agent.model'));
  if not SchemaModel(TJSONObject(Data), Diagnostics) then
    Exit;
  Data := PraxoPortableSharedFieldOf(Agent, 'governance');
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Diagnostics, 'agent.governance'));
  if not SchemaGovernance(TJSONObject(Data), Diagnostics) then
    Exit;
  Data := PraxoPortableSharedFieldOf(Agent, 'tools');
  if Data <> nil then
  begin
    if Data.JSONType <> jtArray then
      Exit(SchemaFail(Diagnostics, 'agent.tools'));
    if not SchemaTools(TJSONArray(Data), Diagnostics) then
      Exit;
  end;
  Data := PraxoPortableSharedFieldOf(Agent, 'limits');
  if Data <> nil then
  begin
    if Data.JSONType <> jtObject then
      Exit(SchemaFail(Diagnostics, 'agent.limits'));
    if not SchemaLimits(TJSONObject(Data), Diagnostics) then
      Exit;
  end;
  Data := PraxoPortableSharedFieldOf(Agent, 'requirements');
  if Data <> nil then
  begin
    if Data.JSONType <> jtArray then
      Exit(SchemaFail(Diagnostics, 'agent.requirements'));
    if not SchemaRequirements(TJSONArray(Data), Diagnostics) then
      Exit;
  end;
  Result := True;
end;

function PraxoPortableSharedValidateSchema(Root: TJSONObject;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Data: TJSONData;
begin
  Result := False;
  if not PraxoPortableSharedOnlyKeys(Root,
    ['apiVersion', 'contractVersion', 'agent', 'extensions', 'mcpServers']) then
    Exit(SchemaFail(Diagnostics, 'config'));
  if PraxoPortableSharedFieldText(Root, 'apiVersion') <>
    PraxoPortableSharedApiVersion then
    Exit(SchemaFail(Diagnostics, 'apiVersion'));
  if not PraxoPortableSharedIsSemver(
    PraxoPortableSharedFieldText(Root, 'contractVersion')) then
    Exit(SchemaFail(Diagnostics, 'contractVersion'));
  Data := PraxoPortableSharedFieldOf(Root, 'agent');
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Diagnostics, 'agent'));
  if not SchemaAgent(TJSONObject(Data), Diagnostics) then
    Exit;
  Data := PraxoPortableSharedFieldOf(Root, 'extensions');
  if Data <> nil then
  begin
    if Data.JSONType <> jtArray then
      Exit(SchemaFail(Diagnostics, 'extensions'));
    if not SchemaExtensions(TJSONArray(Data), Diagnostics) then
      Exit;
  end;
  Data := PraxoPortableSharedFieldOf(Root, 'mcpServers');
  if Data <> nil then
  begin
    if Data.JSONType <> jtArray then
      Exit(SchemaFail(Diagnostics, 'mcpServers'));
    if not SchemaMCPServers(TJSONArray(Data), Diagnostics) then
      Exit;
  end;
  Result := True;
end;

end.
