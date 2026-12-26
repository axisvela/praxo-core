unit spec04_support;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, SyncObjs, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_contract04_json, praxo_contract04_schema, praxo_contract04_types,
  praxo_contract04_lifecycle, praxo_contract04_config,
  praxo_contract04_delegation;

const
  SPEC04_GOVERNANCE_FIXTURE_FILE = 'governance.json';
  SPEC04_CONFIGURATION_FIXTURE_FILE = 'configuration.json';
  SPEC04_CONFIG_MANIFEST_FIXTURE_FILE = 'config-manifest.json';
  SPEC04_DELEGATION_FIXTURE_FILE = 'delegation.json';
  SPEC04_SUPPORT_FILE = {$I %FILE%};
  SPEC04_DONE_MARKER = 'SPEC04-DELPHI-PASS';

type
  TResBox04 = class
  public
    LabelText: UTF8String;
    constructor CreateLabel(const ALabel: UTF8String);
  end;

  TStringLog04 = class
  private
    FLock: TCriticalSection;
    FItems: TPraxoStringArray;
  public
    constructor Create;
    procedure Add(const Text: UTF8String);
    function Snapshot: TPraxoStringArray;
    function Count: Integer;
  end;

  TEffectsBox04 = class
  private
    FLock: TCriticalSection;
    FValue: Int64;
  public
    constructor Create;
    function IncValue: Int64;
    function Value: Int64;
  end;

  TStaticModel04 = class(TPraxoContract04Model)
  public
    Content: UTF8String;
    constructor CreateContent(const AContent: UTF8String);
    function Generate(Messages: TJSONArray): TJSONObject; override;
  end;

  TScriptModel04 = class(TPraxoContract04Model)
  public
    Script: TJSONArray;
    Calls: Integer;
    constructor CreateScript(const ScriptText: UTF8String);
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
  end;

  TToolInvokeHook04 = function(Arguments: TJSONObject): TJSONData of object;

  TTool04 = class(TPraxoContract04Tool)
  public
    NameValue: UTF8String;
    DescriptionValue: UTF8String;
    ResultText: UTF8String;
    UseResultText: Boolean;
    Calls: Integer;
    Effects: TEffectsBox04;
    InvokeHook: TToolInvokeHook04;
    constructor CreateTool(const AName: UTF8String);
    function Name: UTF8String; override;
    function Description: UTF8String; override;
    function Invoke(Arguments: TJSONObject): TJSONData; override;
  end;

  TMockExtensionInstaller04 = class
  public
    Log: TStringLog04;
    FailActivate: Boolean;
    FailCleanup: Boolean;
    function PlanHook(const Id: UTF8String;
      Config: TJSONObject): TPraxoContract04ExtensionPlan;
    function VerifyHook(Plan: TPraxoContract04ExtensionPlan): Boolean;
    function InstallHook(Plan: TPraxoContract04ExtensionPlan): TObject;
    procedure ActivateHook(Resource: TObject);
    procedure CleanupHook(Resource: TObject);
  end;

var
  TestModel04: TPraxoContract04Model;
  TestToolFactory04: TPraxoContract04ToolFactory;
  TestPolicyHook04: TPraxoContract04Policy;
  TestExtensionInstaller04: TPraxoContract04ExtensionInstaller;
  TestSupportsExtension04: TPraxoContract04SupportsFunc;
  TestMcpPlanner04: TPraxoContract04McpPlanner;
  TestModelFactoryCalls04: Integer;
  TestToolFactoryCalls04: Integer;
  TestPolicyFactoryCalls04: Integer;
  TestSpecRootOverride04: UTF8String;

procedure SetSpecRoot04(const Root: UTF8String);
function SpecRoot04: UTF8String;
function PortableRoot04: UTF8String;
function ReadText04(const Path: UTF8String): UTF8String;
function Fixture04(const RelativePath: UTF8String): TJSONData;
function GovernanceFixture04: TJSONData;
function ConfigurationFixture04: TJSONData;
function ConfigManifestFixture04: TJSONData;
function DelegationFixture04: TJSONData;
procedure Check04(Condition: Boolean; const MessageText: UTF8String);
function Copy04(Data: TJSONData): TJSONData;
function Equal04(Left, Right: TJSONData; const MessageText: UTF8String): Boolean;
function Promote04(const Text: UTF8String): UTF8String;
function GetStrArray04(Obj: TJSONObject; const Key: UTF8String): TPraxoStringArray;
function OptString04(Obj: TJSONObject; const Key: UTF8String;
  const Fallback: UTF8String = ''): UTF8String;
function Names04(const Values: array of UTF8String): TPraxoStringArray;
function NameInList04(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;
function AllowDecision04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
function DenyToolsDecision04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
function ModelFactory04(const Adapter, ModelName: UTF8String;
  const Hints: TPraxoContract04ModelHints): TPraxoContract04Model;
function ToolFactory04(const Name, Binding: UTF8String): TPraxoContract04Tool;
function PolicyFactory04(const Binding: UTF8String): TPraxoContract04Policy;
function DefaultMcpPlanner04(const Id, Binding: UTF8String):
  TPraxoContract04McpPlan;
function SupportsExtension04(const Id: UTF8String): Boolean;
function MockInstaller04(Log: TStringLog04; FailActivate: Boolean = False;
  FailCleanup: Boolean = False): TPraxoContract04ExtensionInstaller;
function DefaultBindings04: TPraxoContract04Bindings;
function Minimal04Document(const Tools: TPraxoStringArray = nil): TJSONObject;
function OneToolModel04(const ToolName: UTF8String): TScriptModel04;
procedure ResetBindings04;
function JsonInt04(Value: Int64): TJSONData;

implementation

constructor TResBox04.CreateLabel(const ALabel: UTF8String);
begin
  inherited Create;
  LabelText := ALabel;
end;

constructor TStringLog04.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FItems := nil;
end;

procedure TStringLog04.Add(const Text: UTF8String);
begin
  FLock.Enter;
  try
    SetLength(FItems, Length(FItems) + 1);
    FItems[High(FItems)] := Text;
  finally
    FLock.Leave;
  end;
end;

function TStringLog04.Snapshot: TPraxoStringArray;
var
  Index: Integer;
begin
  FLock.Enter;
  try
    SetLength(Result, Length(FItems));
    for Index := 0 to High(FItems) do
      Result[Index] := FItems[Index];
  finally
    FLock.Leave;
  end;
end;

function TStringLog04.Count: Integer;
begin
  FLock.Enter;
  try
    Result := Length(FItems);
  finally
    FLock.Leave;
  end;
end;

constructor TEffectsBox04.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FValue := 0;
end;

function TEffectsBox04.IncValue: Int64;
begin
  FLock.Enter;
  try
    Inc(FValue);
    Result := FValue;
  finally
    FLock.Leave;
  end;
end;

function TEffectsBox04.Value: Int64;
begin
  FLock.Enter;
  try
    Result := FValue;
  finally
    FLock.Leave;
  end;
end;

constructor TStaticModel04.CreateContent(const AContent: UTF8String);
begin
  inherited Create;
  Content := AContent;
end;

function TStaticModel04.Generate(Messages: TJSONArray): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('content', Content);
end;

constructor TScriptModel04.CreateScript(const ScriptText: UTF8String);
begin
  inherited Create;
  Script := TJSONArray(PraxoParseJSON(ScriptText));
  Calls := 0;
end;

destructor TScriptModel04.Destroy;
begin
  Script.Free;
  inherited Destroy;
end;

function TScriptModel04.Generate(Messages: TJSONArray): TJSONObject;
var
  Item: TJSONObject;
  ContentData: TJSONData;
begin
  Inc(Calls);
  if Calls > Script.Count then
    raise Exception.Create('script exhausted');
  Item := TJSONObject(Script.Items[Calls - 1].Clone);
  Result := Item;
  if Result.Find('content') = nil then
    Result.Add('content', '');
  ContentData := Result.Find('content');
  if (ContentData <> nil) and (ContentData.JSONType <> jtString) then
    raise Exception.Create('script content must be string');
end;

constructor TTool04.CreateTool(const AName: UTF8String);
begin
  inherited Create;
  NameValue := AName;
  DescriptionValue := AName;
  ResultText := '';
  UseResultText := False;
  Calls := 0;
  Effects := nil;
  InvokeHook := nil;
end;

function TTool04.Name: UTF8String;
begin
  Result := NameValue;
end;

function TTool04.Description: UTF8String;
begin
  Result := DescriptionValue;
end;

function TTool04.Invoke(Arguments: TJSONObject): TJSONData;
begin
  Inc(Calls);
  if Effects <> nil then
    Effects.IncValue;
  if Assigned(InvokeHook) then
    Exit(InvokeHook(Arguments));
  if UseResultText then
    Result := TJSONString.Create(ResultText)
  else if Arguments <> nil then
    Result := Arguments.Clone
  else
    Result := TJSONObject.Create;
end;

function TMockExtensionInstaller04.PlanHook(const Id: UTF8String;
  Config: TJSONObject): TPraxoContract04ExtensionPlan;
begin
  if Log <> nil then
    Log.Add('plan:' + Id);
  Result := TPraxoContract04ExtensionPlan.Create(Id);
end;

function TMockExtensionInstaller04.VerifyHook(
  Plan: TPraxoContract04ExtensionPlan): Boolean;
begin
  if Log <> nil then
    Log.Add('verify:' + Plan.Id);
  Result := True;
end;

function TMockExtensionInstaller04.InstallHook(
  Plan: TPraxoContract04ExtensionPlan): TObject;
begin
  if Log <> nil then
    Log.Add('install:' + Plan.Id);
  Result := TResBox04.CreateLabel(Plan.Id);
end;

procedure TMockExtensionInstaller04.ActivateHook(Resource: TObject);
var
  Box: TResBox04;
begin
  Box := TResBox04(Resource);
  if Log <> nil then
    Log.Add('activate:' + Box.LabelText);
  if FailActivate then
    raise Exception.Create('activation failed');
end;

procedure TMockExtensionInstaller04.CleanupHook(Resource: TObject);
var
  Box: TResBox04;
begin
  Box := TResBox04(Resource);
  if Log <> nil then
    Log.Add('cleanup:' + Box.LabelText);
  if FailCleanup then
    raise Exception.Create('cleanup failed');
end;

procedure SetSpecRoot04(const Root: UTF8String);
begin
  TestSpecRootOverride04 := Root;
end;

function IsSpecRoot04(const Path: UTF8String): Boolean;
begin
  Result := (Length(Path) > 0) and
    FileExists(IncludeTrailingPathDelimiter(Path) + 'contract-0.4.0' +
      PathDelim + SPEC04_GOVERNANCE_FIXTURE_FILE);
end;

function SpecRoot04: UTF8String;
var
  EnvRoot, Current, Parent: UTF8String;
  Index: Integer;
begin
  if Length(TestSpecRootOverride04) > 0 then
  begin
    if IsSpecRoot04(TestSpecRootOverride04) then
      Exit(TestSpecRootOverride04);
    if IsSpecRoot04(IncludeTrailingPathDelimiter(TestSpecRootOverride04) +
      'spec') then
      Exit(IncludeTrailingPathDelimiter(TestSpecRootOverride04) + 'spec');
    raise Exception.Create('configured PRAXO spec root missing: ' +
      TestSpecRootOverride04);
  end;
  EnvRoot := GetEnvironmentVariable('PRAXO_SPEC_ROOT');
  if Length(EnvRoot) > 0 then
  begin
    if IsSpecRoot04(EnvRoot) then
      Exit(EnvRoot);
    if IsSpecRoot04(IncludeTrailingPathDelimiter(EnvRoot) + 'spec') then
      Exit(IncludeTrailingPathDelimiter(EnvRoot) + 'spec');
    raise Exception.Create('PRAXO_SPEC_ROOT missing contract-0.4.0: ' +
      EnvRoot);
  end;
  Current := GetCurrentDir;
  for Index := 0 to 9 do
  begin
    if IsSpecRoot04(IncludeTrailingPathDelimiter(Current) + 'spec') then
      Exit(IncludeTrailingPathDelimiter(Current) + 'spec');
    if IsSpecRoot04(Current) then
      Exit(Current);
    Parent := ExtractFileDir(ExcludeTrailingPathDelimiter(Current));
    if (Parent = '') or (Parent = Current) then
      Break;
    Current := Parent;
  end;
  raise Exception.Create('active spec fixtures not found from cwd ' +
    GetCurrentDir);
end;

function PortableRoot04: UTF8String;
begin
  Result := IncludeTrailingPathDelimiter(SpecRoot04) + 'portable-config';
end;

function ReadText04(const Path: UTF8String): UTF8String;
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, Stream.Size);
    if Stream.Size > 0 then
      Stream.ReadBuffer(Result[1], Stream.Size);
  finally
    Stream.Free;
  end;
end;

function Fixture04(const RelativePath: UTF8String): TJSONData;
begin
  Result := PraxoParseJSON(ReadText04(IncludeTrailingPathDelimiter(
    SpecRoot04) + StringReplace(RelativePath, '/', PathDelim,
    [rfReplaceAll])));
end;

function GovernanceFixture04: TJSONData;
begin
  Result := Fixture04('contract-0.4.0/' + SPEC04_GOVERNANCE_FIXTURE_FILE);
end;

function ConfigurationFixture04: TJSONData;
begin
  Result := Fixture04('contract-0.4.0/' + SPEC04_CONFIGURATION_FIXTURE_FILE);
end;

function ConfigManifestFixture04: TJSONData;
begin
  Result := Fixture04('contract-0.4.0/' + SPEC04_CONFIG_MANIFEST_FIXTURE_FILE);
end;

function DelegationFixture04: TJSONData;
begin
  Result := Fixture04('contract-0.4.0/' + SPEC04_DELEGATION_FIXTURE_FILE);
end;

procedure Check04(Condition: Boolean; const MessageText: UTF8String);
begin
  if not Condition then
    raise Exception.Create('SPEC04 check failed: ' + MessageText);
end;

function Copy04(Data: TJSONData): TJSONData;
begin
  if Data = nil then
    Result := nil
  else
    Result := Data.Clone;
end;

function Equal04(Left, Right: TJSONData; const MessageText: UTF8String): Boolean;
var
  LeftText, RightText: UTF8String;
begin
  if not PraxoJSONEqual(Left, Right) then
  begin
    if Left = nil then LeftText := 'null' else LeftText := Left.AsJSON;
    if Right = nil then RightText := 'null' else RightText := Right.AsJSON;
    raise Exception.Create('SPEC04 equality failed: ' + MessageText +
      ': actual=' + LeftText + ' expected=' + RightText);
  end;
  Result := True;
end;

function Promote04(const Text: UTF8String): UTF8String;
const
  Needle = '"contractVersion": "0.3.0"';
  Replacement = '"contractVersion": "0.4.0"';
var
  Index, Offset, OutPos, OutLen, NeedleLen, ReplLen: Integer;
  Matches: Boolean;
begin
  NeedleLen := Length(Needle);
  ReplLen := Length(Replacement);
  OutLen := Length(Text);
  Index := 1;
  while Index <= Length(Text) - NeedleLen + 1 do
  begin
    Matches := True;
    for Offset := 1 to NeedleLen do
      if Ord(Text[Index + Offset - 1]) <> Ord(Needle[Offset]) then
      begin
        Matches := False;
        Break;
      end;
    if Matches then
    begin
      Inc(OutLen, ReplLen - NeedleLen);
      Inc(Index, NeedleLen);
    end
    else
      Inc(Index);
  end;
  SetLength(Result, OutLen);
  Index := 1;
  OutPos := 1;
  while Index <= Length(Text) do
  begin
    Matches := (Index + NeedleLen - 1 <= Length(Text));
    if Matches then
      for Offset := 1 to NeedleLen do
        if Ord(Text[Index + Offset - 1]) <> Ord(Needle[Offset]) then
        begin
          Matches := False;
          Break;
        end;
    if Matches then
    begin
      for Offset := 1 to ReplLen do
      begin
        Result[OutPos] := Chr(Ord(Replacement[Offset]));
        Inc(OutPos);
      end;
      Inc(Index, NeedleLen);
    end
    else
    begin
      Result[OutPos] := Chr(Ord(Text[Index]));
      Inc(OutPos);
      Inc(Index);
    end;
  end;
end;

function GetStrArray04(Obj: TJSONObject;
  const Key: UTF8String): TPraxoStringArray;
var
  Data: TJSONData;
  List: TJSONArray;
  Index: Integer;
begin
  Result := nil;
  Data := PraxoContract04FieldOf(Obj, Key);
  if (Data = nil) or (Data.JSONType <> jtArray) then
    Exit;
  List := TJSONArray(Data);
  for Index := 0 to List.Count - 1 do
    if List.Items[Index].JSONType = jtString then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := List.Items[Index].AsString;
    end;
end;

function OptString04(Obj: TJSONObject; const Key: UTF8String;
  const Fallback: UTF8String): UTF8String;
var
  Data: TJSONData;
begin
  Data := PraxoContract04FieldOf(Obj, Key);
  if (Data <> nil) and (Data.JSONType = jtString) then
    Result := Data.AsString
  else
    Result := Fallback;
end;

function Names04(const Values: array of UTF8String): TPraxoStringArray;
var
  Index: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Values));
  for Index := 0 to High(Values) do
    Result[Index] := Values[Index];
end;

function NameInList04(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;
var
  Index: Integer;
begin
  for Index := 0 to High(Values) do
    if Values[Index] = Value then
      Exit(True);
  Result := False;
end;

function AllowDecision04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  Result.Allowed := True;
  Result.Reason := '';
end;

function DenyToolsDecision04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  Result.Allowed := Kind <> 'tool.invoke';
  Result.Reason := 'denied';
end;

function ModelFactory04(const Adapter, ModelName: UTF8String;
  const Hints: TPraxoContract04ModelHints): TPraxoContract04Model;
begin
  Inc(TestModelFactoryCalls04);
  if TestModel04 <> nil then
    Result := TestModel04
  else
    Result := TStaticModel04.CreateContent('done');
end;

function ToolFactory04(const Name, Binding: UTF8String): TPraxoContract04Tool;
begin
  Inc(TestToolFactoryCalls04);
  if Assigned(TestToolFactory04) then
    Result := TestToolFactory04(Name, Binding)
  else
    Result := TTool04.CreateTool(Name);
end;

function PolicyFactory04(const Binding: UTF8String): TPraxoContract04Policy;
begin
  Inc(TestPolicyFactoryCalls04);
  if Assigned(TestPolicyHook04) then
    Result := TestPolicyHook04
  else
    Result := @AllowDecision04;
end;

function DefaultMcpPlanner04(const Id, Binding: UTF8String):
  TPraxoContract04McpPlan;
begin
  if Assigned(TestMcpPlanner04) then
    Exit(TestMcpPlanner04(Id, Binding));
  Result := TPraxoContract04McpPlan.Create(
    TPraxoContract04McpServerBinding.Create(Id, Binding,
      ['tools.list', 'tools.call', 'tools.read']));
end;

function SupportsExtension04(const Id: UTF8String): Boolean;
begin
  if Assigned(TestSupportsExtension04) then
    Result := TestSupportsExtension04(Id)
  else
    Result := True;
end;

function MockInstaller04(Log: TStringLog04; FailActivate: Boolean;
  FailCleanup: Boolean): TPraxoContract04ExtensionInstaller;
var
  Helper: TMockExtensionInstaller04;
begin
  Helper := TMockExtensionInstaller04.Create;
  Helper.Log := Log;
  Helper.FailActivate := FailActivate;
  Helper.FailCleanup := FailCleanup;
  Result := TPraxoContract04ExtensionInstaller.Create;
  Result.Plan := @Helper.PlanHook;
  Result.Verify := @Helper.VerifyHook;
  Result.Install := @Helper.InstallHook;
  Result.Activate := @Helper.ActivateHook;
  Result.Cleanup := @Helper.CleanupHook;
end;

function DefaultBindings04: TPraxoContract04Bindings;
begin
  Result := PraxoContract04BindingsNew;
  Result.Model := @ModelFactory04;
  Result.Tool := @ToolFactory04;
  Result.Policy := @PolicyFactory04;
  Result.SupportsCapability := nil;
  Result.Capabilities := Names04(['final-tool-reauthorization']);
  Result.McpPlanner := @DefaultMcpPlanner04;
  Result.McpServers := nil;
  Result.SupportsExtension := @SupportsExtension04;
  if TestExtensionInstaller04 <> nil then
    Result.ExtensionInstaller := TestExtensionInstaller04
  else
    Result.ExtensionInstaller := MockInstaller04(nil);
end;

procedure ResetBindings04;
begin
  TestModel04 := nil;
  TestToolFactory04 := nil;
  TestPolicyHook04 := @AllowDecision04;
  TestExtensionInstaller04 := nil;
  TestSupportsExtension04 := nil;
  TestMcpPlanner04 := nil;
  TestModelFactoryCalls04 := 0;
  TestToolFactoryCalls04 := 0;
  TestPolicyFactoryCalls04 := 0;
end;

function Minimal04Document(const Tools: TPraxoStringArray): TJSONObject;
var
  ModelObj, PolicyObj, ScopeObj, GovernanceObj, AgentObj, ToolObj, ToolDef: TJSONObject;
  ToolDefs: TJSONArray;
  Index: Integer;
begin
  ModelObj := TJSONObject.Create;
  ModelObj.Add('adapter', 'fixture');
  ModelObj.Add('model', 'fixture');
  PolicyObj := TJSONObject.Create;
  PolicyObj.Add('mode', 'required');
  PolicyObj.Add('binding', 'policy.read.v1');
  ScopeObj := TJSONObject.Create;
  ScopeObj.Add('mode', 'all-registered');
  GovernanceObj := TJSONObject.Create;
  GovernanceObj.Add('policy', PolicyObj);
  GovernanceObj.Add('toolScope', ScopeObj);
  ToolDefs := TJSONArray.Create;
  for Index := 0 to High(Tools) do
  begin
    ToolDef := TJSONObject.Create;
    ToolDef.Add('name', Tools[Index]);
    ToolDef.Add('binding', 'tool.' + Tools[Index] + '.v1');
    ToolDefs.Add(ToolDef);
  end;
  AgentObj := TJSONObject.Create;
  AgentObj.Add('model', ModelObj);
  AgentObj.Add('governance', GovernanceObj);
  AgentObj.Add('tools', ToolDefs);
  Result := TJSONObject.Create;
  Result.Add('apiVersion', PraxoContract04ApiVersion);
  Result.Add('contractVersion', PraxoContract04SpecVersion);
  Result.Add('agent', AgentObj);
  ToolObj := nil;
  if ToolObj = nil then ;
end;

function OneToolModel04(const ToolName: UTF8String): TScriptModel04;
var
  Script, ToolCalls: TJSONArray;
  First, Call, Arguments, Second: TJSONObject;
begin
  Script := TJSONArray.Create;
  First := TJSONObject.Create;
  First.Add('content', '');
  ToolCalls := TJSONArray.Create;
  Call := TJSONObject.Create;
  Call.Add('id', 'c1');
  Call.Add('name', ToolName);
  Arguments := TJSONObject.Create;
  Arguments.Add('text', 'hello');
  Call.Add('arguments', Arguments);
  ToolCalls.Add(Call);
  First.Add('toolCalls', ToolCalls);
  Script.Add(First);
  Second := TJSONObject.Create;
  Second.Add('content', 'done');
  Script.Add(Second);
  Result := TScriptModel04.CreateScript(PraxoEncodeJSON(Script));
  Script.Free;
end;

function JsonInt04(Value: Int64): TJSONData;
begin
  Result := TJSONInt64Number.Create(Value);
end;

initialization
  TestPolicyHook04 := @AllowDecision04;
  TestSpecRootOverride04 := '';
end.
