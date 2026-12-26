unit praxo_contract04_schema;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo, praxo_contract04_json;

type
  TPraxoContract04Diagnostic = record
    Stage: UTF8String;
    Code: UTF8String;
    Path: UTF8String;
    Message: UTF8String;
  end;

  TPraxoContract04Diagnostics = array of TPraxoContract04Diagnostic;

procedure PraxoContract04AddDiagnostic(var Diagnostics: TPraxoContract04Diagnostics;
  const Stage, Code, Path, MessageText: UTF8String);
function PraxoContract04HasDiagnostic(
  const Diagnostics: TPraxoContract04Diagnostics;
  const Stage, Code: UTF8String): Boolean;
function PraxoContract04DiagnosticPair(
  const Diagnostic: TPraxoContract04Diagnostic): UTF8String;
function PraxoContract04DiagnosticText(
  const Diagnostic: TPraxoContract04Diagnostic): UTF8String;
procedure PraxoContract04SortDiagnostics(
  var Diagnostics: TPraxoContract04Diagnostics);
function PraxoContract04SchemaDiagnostics(Root: TJSONObject):
  TPraxoContract04Diagnostics;
function PraxoContract04SemanticDiagnostics(Root: TJSONObject;
  HostAllowNoPolicy: Boolean): TPraxoContract04Diagnostics;
function PraxoContract04ValidateDocument(Root: TJSONObject;
  HostAllowNoPolicy: Boolean;
  var Diagnostics: TPraxoContract04Diagnostics): Boolean;
function PraxoContract04ValidateText(const Text: UTF8String;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoContract04Diagnostics): Boolean;
function PraxoContract04IsSemverText(const Text: UTF8String): Boolean;
function PraxoContract04BindingSafe(const Value: UTF8String): Boolean;

implementation

function JoinPath(const Base, Segment: UTF8String): UTF8String;
begin
  if Base = '' then
    Result := Segment
  else
    Result := Base + '.' + Segment;
end;

procedure AddDiag(var Diagnostics: TPraxoContract04Diagnostics;
  const Stage, Code, Path, MessageText: UTF8String);
var
  Index: Integer;
begin
  Index := Length(Diagnostics);
  SetLength(Diagnostics, Index + 1);
  Diagnostics[Index].Stage := Stage;
  Diagnostics[Index].Code := Code;
  Diagnostics[Index].Path := Path;
  Diagnostics[Index].Message := MessageText;
end;

procedure PraxoContract04AddDiagnostic(var Diagnostics: TPraxoContract04Diagnostics;
  const Stage, Code, Path, MessageText: UTF8String);
begin
  AddDiag(Diagnostics, Stage, Code, Path, MessageText);
end;

function PraxoContract04HasDiagnostic(
  const Diagnostics: TPraxoContract04Diagnostics;
  const Stage, Code: UTF8String): Boolean;
var
  Index: Integer;
begin
  for Index := 0 to High(Diagnostics) do
    if (TrimRight(Diagnostics[Index].Stage) = TrimRight(Stage)) and
      (TrimRight(Diagnostics[Index].Code) = TrimRight(Code)) then
      Exit(True);
  Result := False;
end;

function PraxoContract04DiagnosticPair(
  const Diagnostic: TPraxoContract04Diagnostic): UTF8String;
begin
  Result := Diagnostic.Stage + '/' + Diagnostic.Code;
end;

function PraxoContract04DiagnosticText(
  const Diagnostic: TPraxoContract04Diagnostic): UTF8String;
begin
  Result := Diagnostic.Stage + '/' + Diagnostic.Code;
  if Diagnostic.Path <> '' then
    Result := Result + ' ' + Diagnostic.Path;
  Result := Result + ': ' + Diagnostic.Message;
end;

function StageRank(const Stage: UTF8String): Integer;
begin
  if Stage = 'parse' then
    Result := 0
  else if Stage = 'schema' then
    Result := 1
  else if Stage = 'semantics' then
    Result := 2
  else if Stage = 'binding' then
    Result := 3
  else if Stage = 'run' then
    Result := 4
  else
    Result := 9;
end;

function CompareDiagnostics(const Left, Right: TPraxoContract04Diagnostic): Integer;
begin
  Result := StageRank(Left.Stage) - StageRank(Right.Stage);
  if Result <> 0 then
    Exit;
  if Left.Path < Right.Path then
    Result := -1
  else if Left.Path > Right.Path then
    Result := 1
  else if Left.Code < Right.Code then
    Result := -1
  else if Left.Code > Right.Code then
    Result := 1
  else
    Result := 0;
end;

procedure PraxoContract04SortDiagnostics(
  var Diagnostics: TPraxoContract04Diagnostics);
var
  I, J: Integer;
  Key: TPraxoContract04Diagnostic;
begin
  for I := 1 to High(Diagnostics) do
  begin
    Key := Diagnostics[I];
    J := I - 1;
    while (J >= 0) and (CompareDiagnostics(Diagnostics[J], Key) > 0) do
    begin
      Diagnostics[J + 1] := Diagnostics[J];
      Dec(J);
    end;
    Diagnostics[J + 1] := Key;
  end;
end;

function IsDigits(const Text: UTF8String): Boolean;
var
  Index: Integer;
begin
  if Length(Text) = 0 then
    Exit(False);
  for Index := 1 to Length(Text) do
    if (Text[Index] < '0') or (Text[Index] > '9') then
      Exit(False);
  Result := True;
end;

function SplitDots(const Text: UTF8String): TPraxoStringArray;
var
  Index, Start: Integer;
begin
  Result := nil;
  Start := 1;
  for Index := 1 to Length(Text) do
    if Text[Index] = '.' then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Copy(Text, Start, Index - Start);
      Start := Index + 1;
    end;
  SetLength(Result, Length(Result) + 1);
  Result[High(Result)] := Copy(Text, Start, Length(Text) - Start + 1);
end;

function PraxoContract04IsSemverText(const Text: UTF8String): Boolean;
var
  Parts: TPraxoStringArray;
begin
  Parts := SplitDots(Text);
  Result := (Length(Parts) = 3) and IsDigits(Parts[0]) and
    IsDigits(Parts[1]) and IsDigits(Parts[2]);
end;

function IsLowerAlnumDash(const Text: UTF8String; FirstMustBeLetter,
  FirstMustBeLower: Boolean): Boolean;
var
  Index: Integer;
  Ch: Char;
begin
  if Length(Text) = 0 then
    Exit(False);
  Ch := Text[1];
  if FirstMustBeLetter then
  begin
    if (Ch < 'a') or (Ch > 'z') then
      Exit(False);
  end
  else if FirstMustBeLower then
  begin
    if not (((Ch >= 'a') and (Ch <= 'z')) or
      ((Ch >= '0') and (Ch <= '9'))) then
      Exit(False);
  end;
  for Index := 1 to Length(Text) do
  begin
    Ch := Text[Index];
    if not (((Ch >= 'a') and (Ch <= 'z')) or
      ((Ch >= '0') and (Ch <= '9')) or (Ch = '-')) then
      Exit(False);
  end;
  Result := True;
end;

function VersionedId(const Text: UTF8String; ExtensionId: Boolean): Boolean;
var
  Parts: TPraxoStringArray;
  Index: Integer;
  Last: UTF8String;
begin
  Parts := SplitDots(Text);
  if ExtensionId then
  begin
    if Length(Parts) < 3 then
      Exit(False);
  end
  else if Length(Parts) < 2 then
    Exit(False);
  Last := Parts[High(Parts)];
  if (Length(Last) < 2) or (Last[1] <> 'v') or
    not IsDigits(Copy(Last, 2, Length(Last) - 1)) then
    Exit(False);
  if not IsLowerAlnumDash(Parts[0], True, False) then
    Exit(False);
  for Index := 1 to High(Parts) - 1 do
    if not IsLowerAlnumDash(Parts[Index], False, True) then
      Exit(False);
  Result := True;
end;

function IsEnvName(const Text: UTF8String): Boolean;
var
  Index: Integer;
  Ch: Char;
begin
  if Length(Text) = 0 then
    Exit(False);
  Ch := Text[1];
  if not (((Ch >= 'A') and (Ch <= 'Z')) or
    ((Ch >= 'a') and (Ch <= 'z')) or (Ch = '_')) then
    Exit(False);
  for Index := 1 to Length(Text) do
  begin
    Ch := Text[Index];
    if not (((Ch >= 'A') and (Ch <= 'Z')) or
      ((Ch >= 'a') and (Ch <= 'z')) or
      ((Ch >= '0') and (Ch <= '9')) or (Ch = '_')) then
      Exit(False);
  end;
  Result := True;
end;

function IsRequirementId(const Text: UTF8String): Boolean;
var
  Index: Integer;
  Ch: Char;
begin
  if Length(Text) = 0 then
    Exit(False);
  Ch := Text[1];
  if not (((Ch >= 'a') and (Ch <= 'z')) or
    ((Ch >= '0') and (Ch <= '9'))) then
    Exit(False);
  for Index := 1 to Length(Text) do
  begin
    Ch := Text[Index];
    if not (((Ch >= 'a') and (Ch <= 'z')) or
      ((Ch >= '0') and (Ch <= '9')) or (Ch = '.') or (Ch = '-')) then
      Exit(False);
  end;
  Result := True;
end;

function ValidHttpBaseUrl(const Value: UTF8String): Boolean;
var
  Rest: UTF8String;
  Index, EndPos: Integer;
  Ch: Char;
begin
  if Copy(Value, 1, 7) = 'http://' then
    Rest := Copy(Value, 8, MaxInt)
  else if Copy(Value, 1, 8) = 'https://' then
    Rest := Copy(Value, 9, MaxInt)
  else
    Exit(False);
  for Index := 1 to Length(Value) do
  begin
    Ch := Value[Index];
    if (Ord(Ch) <= $20) or (Ord(Ch) = $7F) then
      Exit(False);
  end;
  EndPos := Length(Rest);
  for Index := 1 to Length(Rest) do
    if (Rest[Index] = '/') or (Rest[Index] = '?') or
      (Rest[Index] = '#') then
    begin
      EndPos := Index - 1;
      Break;
    end;
  Result := EndPos > 0;
end;

function UniqueNonEmptyStrings(Data: TJSONData): Boolean;
var
  List: TJSONArray;
  Index, Previous: Integer;
  Seen: TPraxoStringArray;
begin
  if (Data = nil) or (Data.JSONType <> jtArray) then
    Exit(False);
  List := TJSONArray(Data);
  if List.Count = 0 then
    Exit(False);
  Seen := nil;
  for Index := 0 to List.Count - 1 do
  begin
    if (List.Items[Index].JSONType <> jtString) or
      (Length(List.Items[Index].AsString) = 0) then
      Exit(False);
    for Previous := 0 to High(Seen) do
      if Seen[Previous] = List.Items[Index].AsString then
        Exit(False);
    SetLength(Seen, Length(Seen) + 1);
    Seen[High(Seen)] := List.Items[Index].AsString;
  end;
  Result := True;
end;

procedure CheckKeys(Obj: TJSONObject; const Allowed: array of UTF8String;
  const Required: array of UTF8String; const Path: UTF8String;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Index, A: Integer;
  Key: UTF8String;
  Found: Boolean;
begin
  for Index := Low(Required) to High(Required) do
    if Obj.Find(Required[Index]) = nil then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(Path, Required[Index]), 'required field is missing');
  for Index := 0 to Obj.Count - 1 do
  begin
    Key := Obj.Names[Index];
    Found := False;
    for A := Low(Allowed) to High(Allowed) do
      if Allowed[A] = Key then
      begin
        Found := True;
        Break;
      end;
    if not Found then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(Path, Key), 'unknown field');
  end;
end;

function NonEmptyString(Data: TJSONData): Boolean;
begin
  Result := (Data <> nil) and (Data.JSONType = jtString) and
    (Length(Data.AsString) > 0);
end;

procedure CheckModel(Model: TJSONObject;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Path, CredPath: UTF8String;
  Data: TJSONData;
  Cred: TJSONObject;
  FieldName: UTF8String;
  Fields: array[0..1] of UTF8String;
  Index: Integer;
begin
  Path := 'agent.model';
  if Model = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'model must be an object');
    Exit;
  end;
  CheckKeys(Model, ['adapter', 'model', 'baseUrl', 'credentials',
    'timeoutMs'], ['adapter', 'model'], Path, Diagnostics);
  Fields[0] := 'adapter';
  Fields[1] := 'model';
  for Index := 0 to 1 do
    if not NonEmptyString(Model.Find(Fields[Index])) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(Path, Fields[Index]), Fields[Index] +
        ' must be a non-empty string');
  Data := Model.Find('baseUrl');
  if Data <> nil then
    if (Data.JSONType <> jtString) or not ValidHttpBaseUrl(Data.AsString) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(Path, 'baseUrl'), 'baseUrl must be an HTTP(S) URI');
  Data := Model.Find('credentials');
  if Data <> nil then
  begin
    CredPath := JoinPath(Path, 'credentials');
    if Data.JSONType <> jtObject then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', CredPath,
        'credentials must be an object')
    else
    begin
      Cred := TJSONObject(Data);
      CheckKeys(Cred, ['apiKeyEnv'], ['apiKeyEnv'], CredPath, Diagnostics);
      Data := Cred.Find('apiKeyEnv');
      if (Data = nil) or (Data.JSONType <> jtString) or
        not IsEnvName(Data.AsString) then
        AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
          JoinPath(CredPath, 'apiKeyEnv'),
          'apiKeyEnv must be an environment variable name');
    end;
  end;
  Data := Model.Find('timeoutMs');
  if (Data <> nil) and not PraxoContract04IsPortableInt(Data, 1) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'timeoutMs'), 'timeoutMs is outside the portable range');
  FieldName := '';
  if FieldName = '' then ;
end;

procedure CheckPolicy(Policy: TJSONObject; const Path: UTF8String;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  ModeData: TJSONData;
  Mode: UTF8String;
  IsRequired, IsNone: Boolean;
begin
  if Policy = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'policy must be an object');
    Exit;
  end;
  CheckKeys(Policy, ['mode', 'binding'], ['mode'], Path, Diagnostics);
  ModeData := Policy.Find('mode');
  Mode := '';
  if (ModeData <> nil) and (ModeData.JSONType = jtString) then
    Mode := ModeData.AsString;
  IsRequired := Mode = 'required';
  IsNone := Mode = 'none';
  if not IsRequired and not IsNone then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'mode'), 'unsupported policy mode');
  if (Policy.Find('binding') <> nil) and
    not NonEmptyString(Policy.Find('binding')) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'binding'), 'binding must be a non-empty string');
  if IsRequired and (Policy.Find('binding') = nil) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'binding'), 'required policy needs a binding')
  else if (not IsRequired) and (Policy.Find('binding') <> nil) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'binding'), 'binding is not permitted for this policy mode');
end;

procedure CheckToolScope(Scope: TJSONObject; const Path: UTF8String;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  ModeData: TJSONData;
  Mode: UTF8String;
  KnownMode: Boolean;
begin
  if Scope = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'toolScope must be an object');
    Exit;
  end;
  CheckKeys(Scope, ['mode', 'names'], ['mode'], Path, Diagnostics);
  ModeData := Scope.Find('mode');
  Mode := '';
  if (ModeData <> nil) and (ModeData.JSONType = jtString) then
    Mode := ModeData.AsString;
  KnownMode := (Mode = 'none') or (Mode = 'named') or
    (Mode = 'all-registered');
  if not KnownMode then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'mode'), 'unsupported tool scope mode');
  if (Scope.Find('names') <> nil) and
    not UniqueNonEmptyStrings(Scope.Find('names')) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'names'), 'names must be a non-empty unique string array');
  if (Mode = 'named') and (Scope.Find('names') = nil) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'names'), 'named scope requires names')
  else if (Mode <> 'named') and (Scope.Find('names') <> nil) then
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
      JoinPath(Path, 'names'), 'names are not permitted for this scope mode');
end;

procedure CheckTools(Tools: TJSONArray;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Path, EntryPath: UTF8String;
  Index: Integer;
  Tool: TJSONObject;
begin
  Path := 'agent.tools';
  if Tools = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'tools must be an array');
    Exit;
  end;
  for Index := 0 to Tools.Count - 1 do
  begin
    EntryPath := JoinPath(Path, IntToStr(Index));
    if Tools.Items[Index].JSONType <> jtObject then
    begin
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', EntryPath,
        'tool entry must be an object');
      Continue;
    end;
    Tool := TJSONObject(Tools.Items[Index]);
    CheckKeys(Tool, ['name', 'binding'], ['name', 'binding'], EntryPath,
      Diagnostics);
    if not NonEmptyString(Tool.Find('name')) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'name'), 'name must be a non-empty string');
    if not NonEmptyString(Tool.Find('binding')) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'binding'), 'binding must be a non-empty string');
  end;
end;

procedure CheckGovernance(Governance: TJSONObject;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Path: UTF8String;
  Data: TJSONData;
begin
  Path := 'agent.governance';
  if Governance = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'governance must be an object');
    Exit;
  end;
  CheckKeys(Governance, ['policy', 'toolScope'], ['toolScope'], Path,
    Diagnostics);
  Data := Governance.Find('policy');
  if Data <> nil then
  begin
    if Data.JSONType = jtObject then
      CheckPolicy(TJSONObject(Data), JoinPath(Path, 'policy'), Diagnostics)
    else
      CheckPolicy(nil, JoinPath(Path, 'policy'), Diagnostics);
  end;
  Data := Governance.Find('toolScope');
  if Data <> nil then
  begin
    if Data.JSONType = jtObject then
      CheckToolScope(TJSONObject(Data), JoinPath(Path, 'toolScope'),
        Diagnostics)
    else
      CheckToolScope(nil, JoinPath(Path, 'toolScope'), Diagnostics);
  end;
end;

procedure CheckAgent(Agent: TJSONObject;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Path, LimitPath, ReqPath: UTF8String;
  Data: TJSONData;
  Limits: TJSONObject;
  Reqs: TJSONArray;
  Index, Previous: Integer;
  Seen: TPraxoStringArray;
  Duplicate: Boolean;
  Item: TJSONData;
begin
  Path := 'agent';
  if Agent = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'agent must be an object');
    Exit;
  end;
  CheckKeys(Agent, ['model', 'governance', 'tools', 'limits', 'requirements'],
    ['model', 'governance'], Path, Diagnostics);
  Data := Agent.Find('model');
  if Data <> nil then
  begin
    if Data.JSONType = jtObject then
      CheckModel(TJSONObject(Data), Diagnostics)
    else
      CheckModel(nil, Diagnostics);
  end;
  Data := Agent.Find('governance');
  if Data <> nil then
  begin
    if Data.JSONType = jtObject then
      CheckGovernance(TJSONObject(Data), Diagnostics)
    else
      CheckGovernance(nil, Diagnostics);
  end;
  Data := Agent.Find('tools');
  if Data <> nil then
  begin
    if Data.JSONType = jtArray then
      CheckTools(TJSONArray(Data), Diagnostics)
    else
      CheckTools(nil, Diagnostics);
  end;
  Data := Agent.Find('limits');
  if Data <> nil then
  begin
    LimitPath := JoinPath(Path, 'limits');
    if Data.JSONType <> jtObject then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', LimitPath,
        'limits must be an object')
    else
    begin
      Limits := TJSONObject(Data);
      CheckKeys(Limits, ['maxSteps'], [], LimitPath, Diagnostics);
      Data := Limits.Find('maxSteps');
      if (Data <> nil) and not PraxoContract04IsPortableInt(Data, 1) then
        AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
          JoinPath(LimitPath, 'maxSteps'),
          'maxSteps is outside the portable range');
    end;
  end;
  Data := Agent.Find('requirements');
  if Data <> nil then
  begin
    ReqPath := JoinPath(Path, 'requirements');
    if Data.JSONType <> jtArray then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', ReqPath,
        'requirements must be an array')
    else
    begin
      Reqs := TJSONArray(Data);
      Seen := nil;
      for Index := 0 to Reqs.Count - 1 do
      begin
        Item := Reqs.Items[Index];
        Duplicate := False;
        if Item.JSONType = jtString then
        begin
          for Previous := 0 to High(Seen) do
            if Seen[Previous] = Item.AsString then
              Duplicate := True;
          SetLength(Seen, Length(Seen) + 1);
          Seen[High(Seen)] := Item.AsString;
        end;
        if (Item.JSONType <> jtString) or
          not IsRequirementId(Item.AsString) or Duplicate then
          AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
            JoinPath(ReqPath, IntToStr(Index)), 'invalid capability identifier');
      end;
    end;
  end;
end;

procedure CheckExtensions(Extensions: TJSONArray;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Path, EntryPath, IdText: UTF8String;
  Index: Integer;
  Item: TJSONData;
  Ext: TJSONObject;
  ReqData: TJSONData;
begin
  Path := 'extensions';
  if Extensions = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'extensions must be an array');
    Exit;
  end;
  for Index := 0 to Extensions.Count - 1 do
  begin
    EntryPath := JoinPath(Path, IntToStr(Index));
    Item := Extensions.Items[Index];
    if Item.JSONType <> jtObject then
    begin
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', EntryPath,
        'extension entry must be an object');
      Continue;
    end;
    Ext := TJSONObject(Item);
    CheckKeys(Ext, ['id', 'required', 'config'], ['id'], EntryPath,
      Diagnostics);
    IdText := '';
    Item := Ext.Find('id');
    if (Item <> nil) and (Item.JSONType = jtString) then
      IdText := Item.AsString;
    if (Item = nil) or (Item.JSONType <> jtString) or
      not VersionedId(IdText, True) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'id'),
        'extension id must be a versioned stable identifier');
    ReqData := Ext.Find('required');
    if (ReqData <> nil) and (ReqData.JSONType <> jtBoolean) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'required'), 'required must be a boolean');
    Item := Ext.Find('config');
    if (Item <> nil) and (Item.JSONType <> jtObject) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'config'), 'extension config must be a JSON object');
  end;
end;

procedure CheckMcpServers(Servers: TJSONArray;
  var Diagnostics: TPraxoContract04Diagnostics);
var
  Path, EntryPath, TextValue: UTF8String;
  Index, CapIndex, Previous: Integer;
  Item: TJSONData;
  Server: TJSONObject;
  ReqData, IdData, Transport: TJSONData;
  Caps: TJSONArray;
  Valid: Boolean;
  Seen: TPraxoStringArray;
begin
  Path := 'mcpServers';
  if Servers = nil then
  begin
    AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', Path,
      'mcpServers must be an array');
    Exit;
  end;
  for Index := 0 to Servers.Count - 1 do
  begin
    EntryPath := JoinPath(Path, IntToStr(Index));
    Item := Servers.Items[Index];
    if Item.JSONType <> jtObject then
    begin
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID', EntryPath,
        'MCP server entry must be an object');
      Continue;
    end;
    Server := TJSONObject(Item);
    CheckKeys(Server, ['id', 'transport', 'required', 'capabilities', 'binding'],
      ['id', 'transport', 'binding'], EntryPath, Diagnostics);
    IdData := Server.Find('id');
    TextValue := '';
    if (IdData <> nil) and (IdData.JSONType = jtString) then
      TextValue := IdData.AsString;
    if (IdData = nil) or (IdData.JSONType <> jtString) or
      not VersionedId(TextValue, False) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'id'), 'invalid MCP server id');
    Transport := Server.Find('transport');
    if (Transport = nil) or (Transport.JSONType <> jtString) or
      (Transport.AsString <> 'host-bound') then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'transport'), 'transport must be host-bound');
    ReqData := Server.Find('required');
    if (ReqData <> nil) and (ReqData.JSONType <> jtBoolean) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'required'), 'required must be a boolean');
    if not NonEmptyString(Server.Find('binding')) then
      AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
        JoinPath(EntryPath, 'binding'), 'binding must be a non-empty string');
    Item := Server.Find('capabilities');
    if Item <> nil then
    begin
      Valid := Item.JSONType = jtArray;
      Seen := nil;
      if Valid then
      begin
        Caps := TJSONArray(Item);
        for CapIndex := 0 to Caps.Count - 1 do
        begin
          if (Caps.Items[CapIndex].JSONType <> jtString) or
            ((Caps.Items[CapIndex].AsString <> 'tools.list') and
             (Caps.Items[CapIndex].AsString <> 'tools.call') and
             (Caps.Items[CapIndex].AsString <> 'tools.read')) then
          begin
            Valid := False;
            Break;
          end;
          for Previous := 0 to High(Seen) do
            if Seen[Previous] = Caps.Items[CapIndex].AsString then
              Valid := False;
          SetLength(Seen, Length(Seen) + 1);
          Seen[High(Seen)] := Caps.Items[CapIndex].AsString;
        end;
      end;
      if not Valid then
        AddDiag(Diagnostics, 'schema', 'CONFIG_SCHEMA_INVALID',
          JoinPath(EntryPath, 'capabilities'),
          'unsupported or duplicate MCP capability');
    end;
  end;
end;

function PraxoContract04SchemaDiagnostics(Root: TJSONObject):
  TPraxoContract04Diagnostics;
var
  Data: TJSONData;
  ContractText: UTF8String;
begin
  Result := nil;
  if Root = nil then
  begin
    AddDiag(Result, 'schema', 'CONFIG_SCHEMA_INVALID', '',
      'configuration must be an object');
    Exit;
  end;
  CheckKeys(Root, ['apiVersion', 'contractVersion', 'agent', 'extensions',
    'mcpServers'], ['apiVersion', 'contractVersion', 'agent'], '', Result);
  Data := Root.Find('apiVersion');
  if (Data = nil) or (Data.JSONType <> jtString) or
    (Data.AsString <> PraxoContract04ApiVersion) then
    AddDiag(Result, 'schema', 'CONFIG_SCHEMA_INVALID', 'apiVersion',
      'unsupported apiVersion');
  Data := Root.Find('contractVersion');
  ContractText := '';
  if (Data <> nil) and (Data.JSONType = jtString) then
    ContractText := Data.AsString;
  if (Data = nil) or (Data.JSONType <> jtString) or
    not PraxoContract04IsSemverText(ContractText) then
    AddDiag(Result, 'schema', 'CONFIG_SCHEMA_INVALID', 'contractVersion',
      'contractVersion must be a semantic version string');
  Data := Root.Find('agent');
  if Data <> nil then
  begin
    if Data.JSONType = jtObject then
      CheckAgent(TJSONObject(Data), Result)
    else
      CheckAgent(nil, Result);
  end;
  Data := Root.Find('extensions');
  if Data <> nil then
  begin
    if Data.JSONType = jtArray then
      CheckExtensions(TJSONArray(Data), Result)
    else
      CheckExtensions(nil, Result);
  end;
  Data := Root.Find('mcpServers');
  if Data <> nil then
  begin
    if Data.JSONType = jtArray then
      CheckMcpServers(TJSONArray(Data), Result)
    else
      CheckMcpServers(nil, Result);
  end;
end;

function PraxoContract04BindingSafe(const Value: UTF8String): Boolean;
begin
  if (Length(Value) = 0) or (Value[1] = '.') then
    Exit(False);
  Result := (Pos('://', Value) = 0) and (Pos('/', Value) = 0) and
    (Pos('\', Value) = 0) and (Pos(' ', Value) = 0) and
    (Pos(#9, Value) = 0) and (Pos(#10, Value) = 0);
end;

function PraxoContract04SemanticDiagnostics(Root: TJSONObject;
  HostAllowNoPolicy: Boolean): TPraxoContract04Diagnostics;
var
  VersionVal, AgentVal, GovernanceVal, PolicyVal, ModeVal, BindingVal: TJSONData;
  Policy, Governance, Agent, PolicyObj, ScopeNode: TJSONObject;
  VersionText, ModeText, PolicyBinding, BindingText, NameText: UTF8String;
  DeclaredTools, DuplicateTools, DeclaredExtensions,
  DeclaredServers: TPraxoStringArray;
  ScopeModeVal, NamesArr, ToolsNode, ExtensionsNode, ServersNode: TJSONData;
  ToolsList, ExtList, ServersList, NamesList: TJSONArray;
  Index, SubIndex: Integer;
  Entry, Server: TJSONObject;
  Found, Seen: Boolean;
  ScopeMode, IdText: UTF8String;
begin
  Result := nil;
  AgentVal := nil;
  GovernanceVal := nil;
  PolicyVal := nil;
  VersionVal := Root.Find('contractVersion');
  if (VersionVal <> nil) and (VersionVal.JSONType = jtString) then
  begin
    VersionText := VersionVal.AsString;
    if PraxoContract04IsSemverText(VersionText) and
      (VersionText <> PraxoContract04SpecVersion) then
      AddDiag(Result, 'semantics', 'CONFIG_CONTRACT_UNSUPPORTED',
        'contractVersion',
        'execution contract must match the installed release');
  end;
  AgentVal := Root.Find('agent');
  Agent := nil;
  if (AgentVal <> nil) and (AgentVal.JSONType = jtObject) then
    Agent := TJSONObject(AgentVal);
  GovernanceVal := nil;
  if Agent <> nil then
    GovernanceVal := Agent.Find('governance');
  Governance := nil;
  if (GovernanceVal <> nil) and (GovernanceVal.JSONType = jtObject) then
    Governance := TJSONObject(GovernanceVal);
  PolicyVal := nil;
  if Governance <> nil then
    PolicyVal := Governance.Find('policy');
  if (PolicyVal = nil) or (PolicyVal.JSONType = jtNull) then
    AddDiag(Result, 'semantics', 'CONFIG_POLICY_REQUIRED',
      'agent.governance.policy',
      'policy must be explicitly configured or explicitly opted out');
  PolicyObj := nil;
  if (PolicyVal <> nil) and (PolicyVal.JSONType = jtObject) then
    PolicyObj := TJSONObject(PolicyVal);
  ModeVal := nil;
  if PolicyObj <> nil then
    ModeVal := PolicyObj.Find('mode');
  ModeText := '';
  if (ModeVal <> nil) and (ModeVal.JSONType = jtString) then
    ModeText := ModeVal.AsString;
  if (ModeText = 'none') and not HostAllowNoPolicy then
    AddDiag(Result, 'semantics', 'CONFIG_POLICY_NOT_PERMITTED',
      'agent.governance.policy.mode',
      'no-policy mode requires a trusted host opt-in');
  BindingVal := nil;
  if PolicyObj <> nil then
    BindingVal := PolicyObj.Find('binding');
  if (BindingVal <> nil) and (BindingVal.JSONType = jtString) and
    not PraxoContract04BindingSafe(BindingVal.AsString) then
    AddDiag(Result, 'semantics', 'CONFIG_BINDING_INVALID',
      'agent.governance.policy.binding',
      'binding must be a stable identifier, not a URL or path');
  DeclaredTools := nil;
  DuplicateTools := nil;
  ToolsNode := nil;
  if Agent <> nil then
    ToolsNode := Agent.Find('tools');
  if (ToolsNode <> nil) and (ToolsNode.JSONType = jtArray) then
  begin
    ToolsList := TJSONArray(ToolsNode);
    for Index := 0 to ToolsList.Count - 1 do
    begin
      Entry := nil;
      if ToolsList.Items[Index].JSONType = jtObject then
        Entry := TJSONObject(ToolsList.Items[Index]);
      if Entry <> nil then
      begin
        VersionVal := Entry.Find('name');
        if (VersionVal <> nil) and (VersionVal.JSONType = jtString) then
        begin
          NameText := VersionVal.AsString;
          Seen := False;
          for SubIndex := 0 to High(DeclaredTools) do
            if DeclaredTools[SubIndex] = NameText then
              Seen := True;
          if Seen then
          begin
            Found := False;
            for SubIndex := 0 to High(DuplicateTools) do
              if DuplicateTools[SubIndex] = NameText then
                Found := True;
            if not Found then
            begin
              SetLength(DuplicateTools, Length(DuplicateTools) + 1);
              DuplicateTools[High(DuplicateTools)] := NameText;
            end;
          end
          else
          begin
            SetLength(DeclaredTools, Length(DeclaredTools) + 1);
            DeclaredTools[High(DeclaredTools)] := NameText;
          end;
        end;
        BindingVal := Entry.Find('binding');
        if (BindingVal <> nil) and (BindingVal.JSONType = jtString) and
          not PraxoContract04BindingSafe(BindingVal.AsString) then
          AddDiag(Result, 'semantics', 'CONFIG_BINDING_INVALID',
            'agent.tools.' + IntToStr(Index) + '.binding',
            'binding must be a stable identifier, not a URL or path');
      end;
    end;
  end;
  for Index := 0 to High(DuplicateTools) do
    AddDiag(Result, 'semantics', 'CONFIG_DUPLICATE_TOOL', 'agent.tools',
      'duplicate tool name');
  ScopeNode := nil;
  if Governance <> nil then
  begin
    ToolsNode := Governance.Find('toolScope');
    if (ToolsNode <> nil) and (ToolsNode.JSONType = jtObject) then
      ScopeNode := TJSONObject(ToolsNode);
  end;
  ScopeMode := '';
  if ScopeNode <> nil then
  begin
    ScopeModeVal := ScopeNode.Find('mode');
    if (ScopeModeVal <> nil) and (ScopeModeVal.JSONType = jtString) then
      ScopeMode := ScopeModeVal.AsString;
  end;
  if ScopeMode = 'named' then
  begin
    NamesArr := ScopeNode.Find('names');
    if (NamesArr <> nil) and (NamesArr.JSONType = jtArray) then
    begin
      NamesList := TJSONArray(NamesArr);
      for Index := 0 to NamesList.Count - 1 do
      begin
        if NamesList.Items[Index].JSONType = jtString then
        begin
          NameText := NamesList.Items[Index].AsString;
          Found := False;
          for SubIndex := 0 to High(DeclaredTools) do
            if DeclaredTools[SubIndex] = NameText then
              Found := True;
          if not Found then
            AddDiag(Result, 'semantics', 'CONFIG_SCOPE_UNKNOWN_TOOL',
              'agent.governance.toolScope.names.' + IntToStr(Index),
              'named scope references undeclared tool');
        end;
      end;
    end;
  end;
  DeclaredExtensions := nil;
  Seen := False;
  ExtensionsNode := Root.Find('extensions');
  if (ExtensionsNode <> nil) and (ExtensionsNode.JSONType = jtArray) then
  begin
    ExtList := TJSONArray(ExtensionsNode);
    for Index := 0 to ExtList.Count - 1 do
    begin
      Entry := nil;
      if ExtList.Items[Index].JSONType = jtObject then
        Entry := TJSONObject(ExtList.Items[Index]);
      if Entry <> nil then
      begin
        VersionVal := Entry.Find('id');
        if (VersionVal <> nil) and (VersionVal.JSONType = jtString) then
        begin
          IdText := VersionVal.AsString;
          Found := False;
          for SubIndex := 0 to High(DeclaredExtensions) do
            if DeclaredExtensions[SubIndex] = IdText then
              Found := True;
          if Found then
            Seen := True
          else
          begin
            SetLength(DeclaredExtensions, Length(DeclaredExtensions) + 1);
            DeclaredExtensions[High(DeclaredExtensions)] := IdText;
          end;
        end;
      end;
    end;
  end;
  if Seen then
    AddDiag(Result, 'semantics', 'CONFIG_DUPLICATE_EXTENSION', 'extensions',
      'duplicate extension id');
  DeclaredServers := nil;
  Seen := False;
  ServersNode := Root.Find('mcpServers');
  if (ServersNode <> nil) and (ServersNode.JSONType = jtArray) then
  begin
    ServersList := TJSONArray(ServersNode);
    for Index := 0 to ServersList.Count - 1 do
    begin
      Server := nil;
      if ServersList.Items[Index].JSONType = jtObject then
        Server := TJSONObject(ServersList.Items[Index]);
      if Server <> nil then
      begin
        VersionVal := Server.Find('id');
        if (VersionVal <> nil) and (VersionVal.JSONType = jtString) then
        begin
          IdText := VersionVal.AsString;
          Found := False;
          for SubIndex := 0 to High(DeclaredServers) do
            if DeclaredServers[SubIndex] = IdText then
              Found := True;
          if Found then
            Seen := True
          else
          begin
            SetLength(DeclaredServers, Length(DeclaredServers) + 1);
            DeclaredServers[High(DeclaredServers)] := IdText;
          end;
        end;
        BindingVal := Server.Find('binding');
        if (BindingVal <> nil) and (BindingVal.JSONType = jtString) and
          (Length(BindingVal.AsString) > 0) and
          not PraxoContract04BindingSafe(BindingVal.AsString) then
          AddDiag(Result, 'semantics', 'CONFIG_BINDING_INVALID',
            'mcpServers.' + IntToStr(Index) + '.binding',
            'binding must be a stable identifier, not a URL or path');
      end;
    end;
  end;
  if Seen then
    AddDiag(Result, 'semantics', 'CONFIG_DUPLICATE_MCP_SERVER', 'mcpServers',
      'duplicate MCP server id');
  BindingText := '';
  if BindingText = '' then ;
end;

function PraxoContract04ValidateDocument(Root: TJSONObject;
  HostAllowNoPolicy: Boolean;
  var Diagnostics: TPraxoContract04Diagnostics): Boolean;
var
  SchemaDiags, SemanticDiags: TPraxoContract04Diagnostics;
  Index: Integer;
begin
  SchemaDiags := PraxoContract04SchemaDiagnostics(Root);
  SemanticDiags := PraxoContract04SemanticDiagnostics(Root, HostAllowNoPolicy);
  SetLength(Diagnostics, Length(SchemaDiags) + Length(SemanticDiags));
  for Index := 0 to High(SchemaDiags) do
    Diagnostics[Index] := SchemaDiags[Index];
  for Index := 0 to High(SemanticDiags) do
    Diagnostics[Length(SchemaDiags) + Index] := SemanticDiags[Index];
  PraxoContract04SortDiagnostics(Diagnostics);
  Result := Length(Diagnostics) = 0;
end;

function PraxoContract04ValidateText(const Text: UTF8String;
  HostAllowNoPolicy: Boolean;
  out Diagnostics: TPraxoContract04Diagnostics): Boolean;
var
  Root: TJSONObject;
begin
  Diagnostics := nil;
  Root := nil;
  try
    try
      Root := PraxoContract04ParseStrictDocument(Text);
    except
      on E: EPraxoContract04Json do
      begin
        AddDiag(Diagnostics, 'parse', E.Code, '', E.Message);
        Exit(False);
      end;
    end;
    Result := PraxoContract04ValidateDocument(Root, HostAllowNoPolicy,
      Diagnostics);
    if not Result then
      PraxoContract04SortDiagnostics(Diagnostics);
  finally
    Root.Free;
  end;
end;

end.
