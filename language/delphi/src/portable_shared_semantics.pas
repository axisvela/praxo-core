unit portable_shared_semantics;
{$mode objfpc}{$H+}

interface

uses
  fpjson, praxo, portable_shared_parse, portable_shared_rules;

function PraxoPortableSharedValidateSemantics(Root: TJSONObject;
  HostAllowNoPolicy: Boolean;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;

implementation

procedure AddSemantic(var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Code, Path: UTF8String);
begin
  PraxoPortableSharedAddDiagnostic(Diagnostics, 'semantics', Code, Path);
end;

function PraxoPortableSharedValidateSemantics(Root: TJSONObject;
  HostAllowNoPolicy: Boolean;
  var Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Agent, Governance, Policy, Scope: TJSONObject;
  Data: TJSONData;
  Tools, Names, Extensions, Servers: TJSONArray;
  ToolNames, ExtensionIds, ServerIds: TPraxoStringArray;
  Index, Previous: Integer;
  Mode, Name, Binding: UTF8String;
  DuplicateMcp: Boolean;
begin
  Agent := PraxoPortableSharedFieldObject(Root, 'agent');
  Governance := PraxoPortableSharedFieldObject(Agent, 'governance');
  Policy := PraxoPortableSharedFieldObject(Governance, 'policy');
  if Policy = nil then
    AddSemantic(Diagnostics, 'CONFIG_POLICY_REQUIRED', 'agent.governance.policy')
  else
  begin
    Mode := PraxoPortableSharedFieldText(Policy, 'mode');
    if (Mode = 'none') and not HostAllowNoPolicy then
      AddSemantic(Diagnostics, 'CONFIG_POLICY_NOT_PERMITTED', 'agent.governance.policy');
    Data := PraxoPortableSharedFieldOf(Policy, 'binding');
    if (Data <> nil) and (Data.JSONType = jtString) and
      not PraxoPortableSharedBindingSafe(Data.AsString) then
      AddSemantic(Diagnostics, 'CONFIG_BINDING_INVALID', 'agent.governance.policy.binding');
  end;
  SetLength(ToolNames, 0);
  Tools := PraxoPortableSharedFieldArray(Agent, 'tools');
  if Tools <> nil then
  begin
    for Index := 0 to Tools.Count - 1 do
    begin
      Name := PraxoPortableSharedFieldText(TJSONObject(Tools.Items[Index]), 'name');
      for Previous := 0 to High(ToolNames) do
        if ToolNames[Previous] = Name then
          AddSemantic(Diagnostics, 'CONFIG_DUPLICATE_TOOL', 'agent.tools');
      SetLength(ToolNames, Length(ToolNames) + 1);
      ToolNames[High(ToolNames)] := Name;
      Binding := PraxoPortableSharedFieldText(TJSONObject(Tools.Items[Index]), 'binding');
      if (Binding <> '') and not PraxoPortableSharedBindingSafe(Binding) then
        AddSemantic(Diagnostics, 'CONFIG_BINDING_INVALID', 'agent.tools');
    end;
  end;
  Scope := PraxoPortableSharedFieldObject(Governance, 'toolScope');
  if (Scope <> nil) and (PraxoPortableSharedFieldText(Scope, 'mode') = 'named') then
  begin
    Names := PraxoPortableSharedFieldArray(Scope, 'names');
    if Names <> nil then
      for Index := 0 to Names.Count - 1 do
      begin
        Name := Names.Items[Index].AsString;
        Previous := 0;
        while (Previous <= High(ToolNames)) and (ToolNames[Previous] <> Name) do
          Inc(Previous);
        if Previous > High(ToolNames) then
          AddSemantic(Diagnostics, 'CONFIG_SCOPE_UNKNOWN_TOOL',
            'agent.governance.toolScope.names');
      end;
  end;
  Extensions := PraxoPortableSharedFieldArray(Root, 'extensions');
  if Extensions <> nil then
  begin
    SetLength(ExtensionIds, 0);
    for Index := 0 to Extensions.Count - 1 do
    begin
      Name := PraxoPortableSharedFieldText(TJSONObject(Extensions.Items[Index]), 'id');
      for Previous := 0 to High(ExtensionIds) do
        if ExtensionIds[Previous] = Name then
          AddSemantic(Diagnostics, 'CONFIG_DUPLICATE_EXTENSION', 'extensions');
      SetLength(ExtensionIds, Length(ExtensionIds) + 1);
      ExtensionIds[High(ExtensionIds)] := Name;
    end;
  end;
  Servers := PraxoPortableSharedFieldArray(Root, 'mcpServers');
  if Servers <> nil then
  begin
    SetLength(ServerIds, 0);
    DuplicateMcp := False;
    for Index := 0 to Servers.Count - 1 do
    begin
      Name := PraxoPortableSharedFieldText(TJSONObject(Servers.Items[Index]), 'id');
      for Previous := 0 to High(ServerIds) do
        if ServerIds[Previous] = Name then
          DuplicateMcp := True;
      SetLength(ServerIds, Length(ServerIds) + 1);
      ServerIds[High(ServerIds)] := Name;
      Binding := PraxoPortableSharedFieldText(TJSONObject(Servers.Items[Index]), 'binding');
      if (Binding <> '') and not PraxoPortableSharedBindingSafe(Binding) then
        AddSemantic(Diagnostics, 'CONFIG_BINDING_INVALID', 'mcpServers');
    end;
    if DuplicateMcp then
      AddSemantic(Diagnostics, 'CONFIG_DUPLICATE_MCP_SERVER', 'mcpServers');
  end;
  Result := Length(Diagnostics) = 0;
end;

end.
