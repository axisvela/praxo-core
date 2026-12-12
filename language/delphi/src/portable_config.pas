unit portable_config;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo;

type
  TPraxoPortableStatus = (ppsOk, ppsInvalidJson, ppsInvalidSchema, ppsInvalidSemantics);

  TPraxoPortableReport = record
    Code: UTF8String;
    Path: UTF8String;
  end;

  TPraxoPortableConfig = record
    LocalId: UTF8String;
    AppName: UTF8String;
    AppDescription: UTF8String;
    ModelId: UTF8String;
    LogLevel: UTF8String;
    ProfileMode: UTF8String;
    ProfileEffort: UTF8String;
    Tools: TPraxoStringArray;
  end;

  TPraxoExtensionKnown = function(const Identifier: UTF8String): Boolean;

function PraxoPortableValidate(const Text: UTF8String; Known: TPraxoExtensionKnown;
  out Report: TPraxoPortableReport): TPraxoPortableStatus;
function PraxoPortableLoad(const Text: UTF8String; Known: TPraxoExtensionKnown;
  out Config: TPraxoPortableConfig; out Report: TPraxoPortableReport): TPraxoPortableStatus;
function PraxoPortableAllowsTool(const Config: TPraxoPortableConfig;
  const Name: UTF8String): Boolean;

implementation

function IsSpaceChar(c: Char): Boolean; inline;
begin
  Result := (c = ' ') or (c = #9) or (c = #10) or (c = #13);
end;

function IsAsciiDigit(c: Char): Boolean; inline;
begin
  Result := (c >= '0') and (c <= '9');
end;

function IsAsciiAlnum(c: Char): Boolean; inline;
begin
  Result := IsAsciiDigit(c) or ((c >= 'a') and (c <= 'z')) or
    ((c >= 'A') and (c <= 'Z'));
end;

function ValueIn(const Value: UTF8String; const Choices: array of UTF8String): Boolean;
var
  i: Integer;
begin
  for i := Low(Choices) to High(Choices) do
    if Value = Choices[i] then
      Exit(True);
  Result := False;
end;

function TokenText(const Text: UTF8String): Boolean;
begin
  Result := (Length(Text) > 0) and not IsSpaceChar(Text[1]) and
    not IsSpaceChar(Text[Length(Text)]);
end;

function IdentSegment(const S: UTF8String): Boolean;
var
  i: Integer;
begin
  if Length(S) = 0 then
    Exit(False);
  for i := 1 to Length(S) do
    if not (IsAsciiAlnum(S[i]) or (S[i] = '_')) then
      Exit(False);
  Result := True;
end;

function IdText(const Text: UTF8String): Boolean;
var
  i, n, version, dot, start: Integer;
begin
  Result := False;
  n := Length(Text);
  if n < 3 then
    Exit;
  version := -1;
  for i := 1 to n - 2 do
    if (Text[i] = '.') and (Text[i + 1] = 'v') and IsAsciiDigit(Text[i + 2]) then
      version := i;
  if version <= 1 then
    Exit;
  dot := Pos('.', Text);
  if (dot = 0) or (dot >= version) then
    Exit;
  for i := version + 2 to n do
    if not IsAsciiDigit(Text[i]) then
      Exit;
  start := 1;
  for i := 1 to version do
    if (i = version) or (Text[i] = '.') then
    begin
      if not IdentSegment(Copy(Text, start, i - start)) then
        Exit;
      start := i + 1;
    end;
  Result := True;
end;

function ModelText(const Text: UTF8String): Boolean;
var
  i: Integer;
begin
  Result := False;
  if (Length(Text) = 0) or not IsAsciiAlnum(Text[1]) then
    Exit;
  for i := 2 to Length(Text) do
    if not (IsAsciiAlnum(Text[i]) or (Text[i] = '.') or (Text[i] = '_') or
      (Text[i] = ':') or (Text[i] = '/') or (Text[i] = '-')) then
      Exit;
  Result := True;
end;

function ToolText(const Text: UTF8String): Boolean;
var
  i: Integer;
begin
  Result := False;
  if Length(Text) = 0 then
    Exit;
  for i := 1 to Length(Text) do
    if not (IsAsciiAlnum(Text[i]) or (Text[i] = '_') or (Text[i] = '.') or
      (Text[i] = ':') or (Text[i] = '-')) then
      Exit;
  Result := True;
end;

function EnumText(Data: TJSONData; const Values: array of UTF8String): Boolean;
begin
  Result := (Data <> nil) and (Data.JSONType = jtString) and
    ValueIn(TJSONString(Data).AsString, Values);
end;

function FieldOf(Obj: TJSONObject; const Name: UTF8String): TJSONData;
var
  i: Integer;
begin
  Result := nil;
  if Obj = nil then
    Exit;
  for i := 0 to Obj.Count - 1 do
    if Obj.Names[i] = Name then
      Result := Obj.Items[i];
end;

function FieldText(Obj: TJSONObject; const Name: UTF8String): UTF8String;
var
  Data: TJSONData;
begin
  Data := FieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtString) then
    Result := TJSONString(Data).AsString
  else
    Result := '';
end;

function OnlyKeys(Obj: TJSONObject; const Allowed: array of UTF8String): Boolean;
var
  i: Integer;
begin
  Result := False;
  if Obj = nil then
    Exit;
  for i := 0 to Obj.Count - 1 do
    if not ValueIn(Obj.Names[i], Allowed) then
      Exit;
  Result := True;
end;

function HasDuplicateKeys(Data: TJSONData): Boolean;
var
  i, j: Integer;
  Obj: TJSONObject;
begin
  Result := False;
  if Data = nil then
    Exit;
  if Data.JSONType = jtObject then
  begin
    Obj := TJSONObject(Data);
    for i := 0 to Obj.Count - 1 do
    begin
      for j := 0 to i - 1 do
        if Obj.Names[i] = Obj.Names[j] then
          Exit(True);
      if HasDuplicateKeys(Obj.Items[i]) then
        Exit(True);
    end;
  end
  else if Data.JSONType = jtArray then
  begin
    for i := 0 to TJSONArray(Data).Count - 1 do
      if HasDuplicateKeys(TJSONArray(Data).Items[i]) then
        Exit(True);
  end;
end;

function SchemaFail(var Report: TPraxoPortableReport; const Path: UTF8String): Boolean;
begin
  Report.Code := 'INVALID_SCHEMA';
  Report.Path := Path;
  Result := False;
end;

function SemanticsFail(var Report: TPraxoPortableReport; const Path: UTF8String): Boolean;
begin
  Report.Code := 'INVALID_SEMANTICS';
  Report.Path := Path;
  Result := False;
end;

function SchemaApp(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  App: TJSONData;
  AppObj: TJSONObject;
  Description: TJSONData;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'app'));
  App := FieldOf(TJSONObject(Data), 'app');
  if (App = nil) or (App.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'app'));
  AppObj := TJSONObject(App);
  if not OnlyKeys(AppObj, ['name', 'description']) then
    Exit(SchemaFail(Report, 'app'));
  if not TokenText(FieldText(AppObj, 'name')) then
    Exit(SchemaFail(Report, 'app.name'));
  Description := FieldOf(AppObj, 'description');
  if (Description <> nil) and (Description.JSONType <> jtString) then
    Exit(SchemaFail(Report, 'app.description'));
  Result := True;
end;

function SchemaModel(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Model, Params, Item: TJSONData;
  ModelObj, ParamsObj: TJSONObject;
  i: Integer;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'model'));
  Model := FieldOf(TJSONObject(Data), 'model');
  if (Model = nil) or (Model.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'model'));
  ModelObj := TJSONObject(Model);
  if not OnlyKeys(ModelObj, ['id', 'params']) then
    Exit(SchemaFail(Report, 'model'));
  if not ModelText(FieldText(ModelObj, 'id')) then
    Exit(SchemaFail(Report, 'model.id'));
  Params := FieldOf(ModelObj, 'params');
  if Params <> nil then
  begin
    if Params.JSONType <> jtObject then
      Exit(SchemaFail(Report, 'model.params'));
    ParamsObj := TJSONObject(Params);
    for i := 0 to ParamsObj.Count - 1 do
    begin
      Item := ParamsObj.Items[i];
      if (Item.JSONType = jtObject) or (Item.JSONType = jtArray) or
        (Item.JSONType = jtNull) then
        Exit(SchemaFail(Report, 'model.params'));
    end;
  end;
  Result := True;
end;

function SchemaTools(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Tools, Tool, Value: TJSONData;
  ToolObj: TJSONObject;
  i: Integer;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'tools'));
  Tools := FieldOf(TJSONObject(Data), 'tools');
  if Tools = nil then
    Exit(True);
  if Tools.JSONType <> jtArray then
    Exit(SchemaFail(Report, 'tools'));
  for i := 0 to TJSONArray(Tools).Count - 1 do
  begin
    Tool := TJSONArray(Tools).Items[i];
    if Tool.JSONType <> jtObject then
      Exit(SchemaFail(Report, 'tools'));
    ToolObj := TJSONObject(Tool);
    if not OnlyKeys(ToolObj, ['name', 'description', 'inputSchema', 'approval']) then
      Exit(SchemaFail(Report, 'tools'));
    if not ToolText(FieldText(ToolObj, 'name')) then
      Exit(SchemaFail(Report, 'tools[].name'));
    Value := FieldOf(ToolObj, 'description');
    if (Value <> nil) and (Value.JSONType <> jtString) then
      Exit(SchemaFail(Report, 'tools[].description'));
    Value := FieldOf(ToolObj, 'inputSchema');
    if (Value <> nil) and (Value.JSONType <> jtObject) and
      (Value.JSONType <> jtArray) and (Value.JSONType <> jtBoolean) then
      Exit(SchemaFail(Report, 'tools[].inputSchema'));
    Value := FieldOf(ToolObj, 'approval');
    if (Value <> nil) and (Value.JSONType <> jtObject) then
      Exit(SchemaFail(Report, 'tools[].approval'));
  end;
  Result := True;
end;

function SchemaMcp(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Servers, Server, Transport: TJSONData;
  ServerObj: TJSONObject;
  i: Integer;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'mcp_servers'));
  Servers := FieldOf(TJSONObject(Data), 'mcp_servers');
  if Servers = nil then
    Exit(True);
  if Servers.JSONType <> jtObject then
    Exit(SchemaFail(Report, 'mcp_servers'));
  for i := 0 to TJSONObject(Servers).Count - 1 do
  begin
    Server := TJSONObject(Servers).Items[i];
    if Server.JSONType <> jtObject then
      Exit(SchemaFail(Report, 'mcp_servers'));
    ServerObj := TJSONObject(Server);
    if not OnlyKeys(ServerObj, ['ref', 'transport']) then
      Exit(SchemaFail(Report, 'mcp_servers'));
    if not TokenText(FieldText(ServerObj, 'ref')) then
      Exit(SchemaFail(Report, 'mcp_servers[].ref'));
    Transport := FieldOf(ServerObj, 'transport');
    if (Transport <> nil) and not EnumText(Transport, ['stdio', 'http', 'sse']) then
      Exit(SchemaFail(Report, 'mcp_servers[].transport'));
  end;
  Result := True;
end;

function SchemaPolicy(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Policy, FileValue: TJSONData;
  PolicyObj: TJSONObject;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'policy'));
  Policy := FieldOf(TJSONObject(Data), 'policy');
  if Policy = nil then
    Exit(True);
  if Policy.JSONType <> jtObject then
    Exit(SchemaFail(Report, 'policy'));
  PolicyObj := TJSONObject(Policy);
  if not OnlyKeys(PolicyObj, ['file']) then
    Exit(SchemaFail(Report, 'policy'));
  FileValue := FieldOf(PolicyObj, 'file');
  if (FileValue <> nil) and (FileValue.JSONType <> jtString) then
    Exit(SchemaFail(Report, 'policy.file'));
  Result := True;
end;

function SchemaObservability(Data: TJSONData;
  var Report: TPraxoPortableReport): Boolean;
var
  Observability, Level: TJSONData;
  ObservabilityObj: TJSONObject;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'observability'));
  Observability := FieldOf(TJSONObject(Data), 'observability');
  if Observability = nil then
    Exit(True);
  if Observability.JSONType <> jtObject then
    Exit(SchemaFail(Report, 'observability'));
  ObservabilityObj := TJSONObject(Observability);
  if not OnlyKeys(ObservabilityObj, ['log_level']) then
    Exit(SchemaFail(Report, 'observability'));
  Level := FieldOf(ObservabilityObj, 'log_level');
  if (Level <> nil) and not EnumText(Level, ['debug', 'info', 'warn', 'error']) then
    Exit(SchemaFail(Report, 'observability.log_level'));
  Result := True;
end;

function SchemaProfile(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Profile, Value: TJSONData;
  ProfileObj: TJSONObject;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'profile'));
  Profile := FieldOf(TJSONObject(Data), 'profile');
  if Profile = nil then
    Exit(True);
  if Profile.JSONType <> jtObject then
    Exit(SchemaFail(Report, 'profile'));
  ProfileObj := TJSONObject(Profile);
  if not OnlyKeys(ProfileObj, ['mode', 'effort']) then
    Exit(SchemaFail(Report, 'profile'));
  Value := FieldOf(ProfileObj, 'mode');
  if (Value <> nil) and not EnumText(Value, ['neutral', 'react', 'reflexion']) then
    Exit(SchemaFail(Report, 'profile.mode'));
  Value := FieldOf(ProfileObj, 'effort');
  if (Value <> nil) and not EnumText(Value, ['low', 'medium', 'high']) then
    Exit(SchemaFail(Report, 'profile.effort'));
  Result := True;
end;

function SchemaExtensions(Data: TJSONData;
  var Report: TPraxoPortableReport): Boolean;
var
  Extensions, Extension, RequiredValue: TJSONData;
  ExtensionObj: TJSONObject;
  i: Integer;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'extensions'));
  Extensions := FieldOf(TJSONObject(Data), 'extensions');
  if Extensions = nil then
    Exit(True);
  if Extensions.JSONType <> jtArray then
    Exit(SchemaFail(Report, 'extensions'));
  for i := 0 to TJSONArray(Extensions).Count - 1 do
  begin
    Extension := TJSONArray(Extensions).Items[i];
    if Extension.JSONType <> jtObject then
      Exit(SchemaFail(Report, 'extensions'));
    ExtensionObj := TJSONObject(Extension);
    if not OnlyKeys(ExtensionObj, ['id', 'required', 'config']) then
      Exit(SchemaFail(Report, 'extensions'));
    if not IdText(FieldText(ExtensionObj, 'id')) then
      Exit(SchemaFail(Report, 'extensions[].id'));
    RequiredValue := FieldOf(ExtensionObj, 'required');
    if (RequiredValue <> nil) and (RequiredValue.JSONType <> jtBoolean) then
      Exit(SchemaFail(Report, 'extensions[].required'));
  end;
  Result := True;
end;

function SchemaRoot(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Obj: TJSONObject;
  Allowed: array[0..9] of UTF8String;
begin
  Allowed[0] := 'localId';
  Allowed[1] := 'core_config_version';
  Allowed[2] := 'app';
  Allowed[3] := 'model';
  Allowed[4] := 'tools';
  Allowed[5] := 'policy';
  Allowed[6] := 'mcp_servers';
  Allowed[7] := 'observability';
  Allowed[8] := 'extensions';
  Allowed[9] := 'profile';
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(SchemaFail(Report, 'config'));
  Obj := TJSONObject(Data);
  if not OnlyKeys(Obj, Allowed) then
    Exit(SchemaFail(Report, 'config'));
  if not TokenText(FieldText(Obj, 'localId')) then
    Exit(SchemaFail(Report, 'localId'));
  if FieldText(Obj, 'core_config_version') <> '1.0' then
    Exit(SchemaFail(Report, 'core_config_version'));
  if not SchemaApp(Data, Report) then
    Exit(False);
  if not SchemaModel(Data, Report) then
    Exit(False);
  if not SchemaTools(Data, Report) then
    Exit(False);
  if not SchemaMcp(Data, Report) then
    Exit(False);
  if not SchemaPolicy(Data, Report) then
    Exit(False);
  if not SchemaObservability(Data, Report) then
    Exit(False);
  if not SchemaProfile(Data, Report) then
    Exit(False);
  Result := SchemaExtensions(Data, Report);
end;

function SemanticsTools(Data: TJSONData; var Report: TPraxoPortableReport): Boolean;
var
  Tools: TJSONData;
  i, j: Integer;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(True);
  Tools := FieldOf(TJSONObject(Data), 'tools');
  if (Tools = nil) or (Tools.JSONType <> jtArray) then
    Exit(True);
  for i := 1 to TJSONArray(Tools).Count - 1 do
    for j := 0 to i - 1 do
      if FieldText(TJSONObject(TJSONArray(Tools).Items[i]), 'name') =
        FieldText(TJSONObject(TJSONArray(Tools).Items[j]), 'name') then
        Exit(SchemaFail(Report, 'tools[].name'));
  Result := True;
end;

function SemanticsIdentity(Data: TJSONData;
  var Report: TPraxoPortableReport): Boolean;
var
  App: TJSONData;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(True);
  App := FieldOf(TJSONObject(Data), 'app');
  if (App <> nil) and (App.JSONType = jtObject) and
    (FieldText(TJSONObject(App), 'name') = FieldText(TJSONObject(Data), 'localId')) then
    Exit(SemanticsFail(Report, 'app.name'));
  Result := True;
end;

function SemanticsExtensions(Data: TJSONData; Known: TPraxoExtensionKnown;
  var Report: TPraxoPortableReport): Boolean;
var
  Extensions, RequiredValue: TJSONData;
  Required: Boolean;
  Identifier: UTF8String;
  i, j: Integer;
begin
  Result := False;
  if (Data = nil) or (Data.JSONType <> jtObject) then
    Exit(True);
  Extensions := FieldOf(TJSONObject(Data), 'extensions');
  if (Extensions = nil) or (Extensions.JSONType <> jtArray) then
    Exit(True);
  for i := 0 to TJSONArray(Extensions).Count - 1 do
  begin
    Identifier := FieldText(TJSONObject(TJSONArray(Extensions).Items[i]), 'id');
    for j := 0 to i - 1 do
      if FieldText(TJSONObject(TJSONArray(Extensions).Items[j]), 'id') = Identifier then
        Exit(SemanticsFail(Report, 'extensions[].id'));
    Required := True;
    RequiredValue := FieldOf(TJSONObject(TJSONArray(Extensions).Items[i]), 'required');
    if (RequiredValue <> nil) and (RequiredValue.JSONType = jtBoolean) and
      (not RequiredValue.AsBoolean) then
      Required := False;
    if Required and ((not Assigned(Known)) or (not Known(Identifier))) then
      Exit(SemanticsFail(Report, 'extensions[].id'));
  end;
  Result := True;
end;

function ValidateNode(Data: TJSONData; Known: TPraxoExtensionKnown;
  var Report: TPraxoPortableReport): TPraxoPortableStatus;
begin
  if not SchemaRoot(Data, Report) then
    Exit(ppsInvalidSchema);
  if not SemanticsTools(Data, Report) then
    Exit(ppsInvalidSchema);
  if not SemanticsIdentity(Data, Report) then
    Exit(ppsInvalidSemantics);
  if not SemanticsExtensions(Data, Known, Report) then
    Exit(ppsInvalidSemantics);
  Result := ppsOk;
end;

function EmptyConfig: TPraxoPortableConfig;
begin
  Result.LocalId := '';
  Result.AppName := '';
  Result.AppDescription := '';
  Result.ModelId := '';
  Result.LogLevel := '';
  Result.ProfileMode := '';
  Result.ProfileEffort := '';
  SetLength(Result.Tools, 0);
end;

function PraxoPortableValidate(const Text: UTF8String; Known: TPraxoExtensionKnown;
  out Report: TPraxoPortableReport): TPraxoPortableStatus;
var
  Data: TJSONData;
begin
  Report.Code := '';
  Report.Path := '';
  Data := nil;
  try
    Data := PraxoParseJSON(Text);
  except
    on E: EPraxoJSON do
    begin
      Report.Code := 'INVALID_JSON';
      Report.Path := 'config';
      Exit(ppsInvalidJson);
    end;
  end;
  try
    if HasDuplicateKeys(Data) then
    begin
      Report.Code := 'INVALID_JSON';
      Report.Path := 'config';
      Exit(ppsInvalidJson);
    end;
    Result := ValidateNode(Data, Known, Report);
  finally
    Data.Free;
  end;
end;

function PraxoPortableLoad(const Text: UTF8String; Known: TPraxoExtensionKnown;
  out Config: TPraxoPortableConfig; out Report: TPraxoPortableReport): TPraxoPortableStatus;
var
  Data, App, Model, Observability, Profile, Tools: TJSONData;
  i: Integer;
begin
  Config := EmptyConfig;
  Result := PraxoPortableValidate(Text, Known, Report);
  if Result <> ppsOk then
    Exit;
  Data := nil;
  try
    Data := PraxoParseJSON(Text);
  except
    on E: EPraxoJSON do
    begin
      Report.Code := 'INVALID_JSON';
      Report.Path := 'config';
      Exit(ppsInvalidJson);
    end;
  end;
  try
    Config.LocalId := FieldText(TJSONObject(Data), 'localId');
    App := FieldOf(TJSONObject(Data), 'app');
    if (App <> nil) and (App.JSONType = jtObject) then
    begin
      Config.AppName := FieldText(TJSONObject(App), 'name');
      Config.AppDescription := FieldText(TJSONObject(App), 'description');
    end;
    Model := FieldOf(TJSONObject(Data), 'model');
    if (Model <> nil) and (Model.JSONType = jtObject) then
      Config.ModelId := FieldText(TJSONObject(Model), 'id');
    Observability := FieldOf(TJSONObject(Data), 'observability');
    if (Observability <> nil) and (Observability.JSONType = jtObject) then
      Config.LogLevel := FieldText(TJSONObject(Observability), 'log_level');
    Profile := FieldOf(TJSONObject(Data), 'profile');
    if (Profile <> nil) and (Profile.JSONType = jtObject) then
    begin
      Config.ProfileMode := FieldText(TJSONObject(Profile), 'mode');
      Config.ProfileEffort := FieldText(TJSONObject(Profile), 'effort');
    end;
    Tools := FieldOf(TJSONObject(Data), 'tools');
    if (Tools <> nil) and (Tools.JSONType = jtArray) then
    begin
      SetLength(Config.Tools, TJSONArray(Tools).Count);
      for i := 0 to TJSONArray(Tools).Count - 1 do
        Config.Tools[i] := FieldText(TJSONObject(TJSONArray(Tools).Items[i]), 'name');
    end;
    Result := ppsOk;
  finally
    Data.Free;
  end;
end;

function PraxoPortableAllowsTool(const Config: TPraxoPortableConfig;
  const Name: UTF8String): Boolean;
var
  i: Integer;
begin
  for i := 0 to High(Config.Tools) do
    if Config.Tools[i] = Name then
      Exit(True);
  Result := False;
end;

end.
