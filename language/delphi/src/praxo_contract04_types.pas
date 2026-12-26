unit praxo_contract04_types;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo, praxo_agent, praxo_execution, praxo_candidate_types,
  praxo_contract04_json, praxo_contract04_schema;

type
  TPraxoContract04PolicyDecision = record
    Allowed: Boolean;
    Reason: UTF8String;
  end;

  TPraxoContract04Policy = function(const ActionKind, SessionId,
    ToolName: UTF8String; Arguments: TJSONObject):
    TPraxoContract04PolicyDecision;
  TPraxoContract04PolicyArray = array of TPraxoContract04Policy;

  TPraxoContract04Model = class
  public
    function Generate(Messages: TJSONArray): TJSONObject; virtual; abstract;
  end;

  TPraxoContract04Tool = class
  public
    function Name: UTF8String; virtual; abstract;
    function Description: UTF8String; virtual;
    function Invoke(Arguments: TJSONObject): TJSONData; virtual; abstract;
  end;

  TPraxoContract04ModelHints = record
    BaseUrl: UTF8String;
    CredentialEnv: UTF8String;
    TimeoutMs: Int64;
    HasBaseUrl: Boolean;
    HasCredentialEnv: Boolean;
    HasTimeout: Boolean;
  end;

  TPraxoContract04ModelFactory = function(const Adapter, ModelName: UTF8String;
    const Hints: TPraxoContract04ModelHints): TPraxoContract04Model;
  TPraxoContract04ToolFactory = function(const Name,
    Binding: UTF8String): TPraxoContract04Tool;
  TPraxoContract04PolicyFactory = function(const Binding: UTF8String):
    TPraxoContract04Policy;
  TPraxoContract04SupportsFunc = function(const Id: UTF8String): Boolean;

  TPraxoContract04McpServerBinding = class
  public
    Id: UTF8String;
    Binding: UTF8String;
    Capabilities: TPraxoStringArray;
    Value: TObject;
    constructor Create(const AId, ABinding: UTF8String;
      const ACapabilities: array of UTF8String; AValue: TObject = nil);
  end;

  TPraxoContract04OpenMethod = function: TObject of object;
  TPraxoContract04CloseMethod = procedure(Resource: TObject) of object;

  TPraxoContract04McpPlan = class
  public
    Binding: TPraxoContract04McpServerBinding;
    Open: TPraxoContract04OpenMethod;
    Close: TPraxoContract04CloseMethod;
    constructor Create(ABinding: TPraxoContract04McpServerBinding;
      const AOpen: TPraxoContract04OpenMethod = nil;
      const AClose: TPraxoContract04CloseMethod = nil);
  end;

  EPraxoContract04McpAbsent = class(Exception)
  end;

  TPraxoContract04McpPlanner = function(const Id,
    Binding: UTF8String): TPraxoContract04McpPlan;

  TPraxoContract04McpPlanMap = class
  private
    FKeys: TPraxoStringArray;
    FPlans: array of TPraxoContract04McpPlan;
  public
    procedure Add(const Key: UTF8String; Plan: TPraxoContract04McpPlan);
    function Find(const Key: UTF8String): TPraxoContract04McpPlan;
  end;

  TPraxoContract04ExtensionPlan = class
  public
    Id: UTF8String;
    Version: UTF8String;
    Digest: UTF8String;
    constructor Create(const AId: UTF8String;
      const AVersion: UTF8String = '1.0.0';
      const ADigest: UTF8String = '');
  end;

  TPraxoContract04ExtensionPlanFunc = function(const Id: UTF8String;
    Config: TJSONObject): TPraxoContract04ExtensionPlan of object;
  TPraxoContract04ExtensionVerifyFunc = function(
    Plan: TPraxoContract04ExtensionPlan): Boolean of object;
  TPraxoContract04ExtensionInstallFunc = function(
    Plan: TPraxoContract04ExtensionPlan): TObject of object;
  TPraxoContract04ExtensionActivateProc = procedure(
    Resource: TObject) of object;
  TPraxoContract04ExtensionCleanupProc = procedure(
    Resource: TObject) of object;

  TPraxoContract04ExtensionInstaller = class
  public
    Plan: TPraxoContract04ExtensionPlanFunc;
    Verify: TPraxoContract04ExtensionVerifyFunc;
    Install: TPraxoContract04ExtensionInstallFunc;
    Activate: TPraxoContract04ExtensionActivateProc;
    Cleanup: TPraxoContract04ExtensionCleanupProc;
    function IsComplete: Boolean;
  end;

  TPraxoContract04Bindings = record
    Model: TPraxoContract04ModelFactory;
    Tool: TPraxoContract04ToolFactory;
    Policy: TPraxoContract04PolicyFactory;
    SupportsCapability: TPraxoContract04SupportsFunc;
    Capabilities: TPraxoStringArray;
    McpPlanner: TPraxoContract04McpPlanner;
    McpServers: TPraxoContract04McpPlanMap;
    SupportsExtension: TPraxoContract04SupportsFunc;
    ExtensionInstaller: TPraxoContract04ExtensionInstaller;
  end;

  EPraxoContract04PartialResource = class(Exception)
  public
    Resource: TObject;
    constructor CreateResource(AResource: TObject;
      const AMessage: UTF8String = 'candidate resource preparation failed with partial resource');
  end;

  TPraxoContract04LifetimeBase = class
  public
    function Release: TPraxoContract04Diagnostics; virtual; abstract;
  end;

  TPraxoContract04AssemblyReport = class;

  EPraxoContract04Config = class(Exception)
  public
    Diagnostics: TPraxoContract04Diagnostics;
    CleanupDiagnostics: TPraxoContract04Diagnostics;
    Report: TPraxoContract04AssemblyReport;
    constructor CreateConfig(const ADiagnostics: TPraxoContract04Diagnostics;
      AReport: TPraxoContract04AssemblyReport = nil;
      const ACleanup: TPraxoContract04Diagnostics = nil);
    function PrimaryCode: UTF8String;
  end;

  TPraxoContract04AssemblyReport = class
  private
    FLifetime: TPraxoContract04LifetimeBase;
    FReleased: Boolean;
    FReleaseCache: TPraxoContract04Diagnostics;
  public
    Extensions: TPraxoStringArray;
    SkippedExtensions: TPraxoStringArray;
    McpServers: TPraxoStringArray;
    SkippedMcpServers: TPraxoStringArray;
    Revision: UTF8String;
    constructor Create(ALifetime: TPraxoContract04LifetimeBase;
      const ARevision: UTF8String);
    function Release: TPraxoContract04Diagnostics;
    function Close: TPraxoContract04Diagnostics;
  end;

  TPraxoContract04AssemblyHost = class(TPraxoAgentHost)
  private
    FModel: TPraxoContract04Model;
    FToolNames: TPraxoStringArray;
    FTools: array of TPraxoContract04Tool;
    function FindTool(const Name: UTF8String): TPraxoContract04Tool;
  public
    constructor Create(AModel: TPraxoContract04Model;
      const ANames: TPraxoStringArray;
      const ATools: array of TPraxoContract04Tool);
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    function ResolveTool(const Name: UTF8String): TObject; override;
    function InvokeTool(Instance: TObject; const Name: UTF8String;
      Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

  TPraxoContract04AssemblyHandle = class
  private
    FClosed: Boolean;
  public
    Report: TPraxoContract04AssemblyReport;
    Revision: UTF8String;
    DefinitionDigest: UTF8String;
    Options: TPraxoCandidateOptions;
    Host: TPraxoContract04AssemblyHost;
    Policy: TPraxoContract04Policy;
    McpResources: array of TObject;
    constructor Create(AReport: TPraxoContract04AssemblyReport;
      const ARevision, ADigest: UTF8String;
      AHost: TPraxoContract04AssemblyHost;
      const AOptions: TPraxoCandidateOptions; APolicy: TPraxoContract04Policy);
    function IsClosed: Boolean;
    function Run(const SessionId, Prompt: UTF8String): TPraxoAgentResult;
    function Close: TPraxoContract04Diagnostics;
    function Release: TPraxoContract04Diagnostics;
    function Dispose: TPraxoContract04Diagnostics;
  end;

function PraxoContract04BindingsNew: TPraxoContract04Bindings;
function PraxoContract04AuthorizeBridge(const Kind, ToolName: UTF8String;
  Arguments: TJSONObject): Boolean;

implementation

uses
  praxo_candidate;

threadvar
  PraxoContract04ActivePolicy: TPraxoContract04Policy;

function PraxoContract04BindingsNew: TPraxoContract04Bindings;
begin
  Result.Model := nil;
  Result.Tool := nil;
  Result.Policy := nil;
  Result.SupportsCapability := nil;
  SetLength(Result.Capabilities, 1);
  Result.Capabilities[0] := 'final-tool-reauthorization';
  Result.McpPlanner := nil;
  Result.McpServers := nil;
  Result.SupportsExtension := nil;
  Result.ExtensionInstaller := nil;
end;

function TPraxoContract04Tool.Description: UTF8String;
begin
  Result := Name;
end;

constructor TPraxoContract04McpServerBinding.Create(const AId,
  ABinding: UTF8String; const ACapabilities: array of UTF8String;
  AValue: TObject);
var
  Index: Integer;
begin
  inherited Create;
  Id := AId;
  Binding := ABinding;
  SetLength(Capabilities, Length(ACapabilities));
  for Index := 0 to High(ACapabilities) do
    Capabilities[Index] := ACapabilities[Index];
  Value := AValue;
end;

constructor TPraxoContract04McpPlan.Create(
  ABinding: TPraxoContract04McpServerBinding;
  const AOpen: TPraxoContract04OpenMethod;
  const AClose: TPraxoContract04CloseMethod);
begin
  inherited Create;
  Binding := ABinding;
  Open := AOpen;
  Close := AClose;
end;

procedure TPraxoContract04McpPlanMap.Add(const Key: UTF8String;
  Plan: TPraxoContract04McpPlan);
var
  Index: Integer;
begin
  for Index := 0 to High(FKeys) do
    if FKeys[Index] = Key then
    begin
      FPlans[Index] := Plan;
      Exit;
    end;
  SetLength(FKeys, Length(FKeys) + 1);
  SetLength(FPlans, Length(FPlans) + 1);
  FKeys[High(FKeys)] := Key;
  FPlans[High(FPlans)] := Plan;
end;

function TPraxoContract04McpPlanMap.Find(
  const Key: UTF8String): TPraxoContract04McpPlan;
var
  Index: Integer;
begin
  for Index := 0 to High(FKeys) do
    if FKeys[Index] = Key then
      Exit(FPlans[Index]);
  Result := nil;
end;

constructor TPraxoContract04ExtensionPlan.Create(const AId,
  AVersion, ADigest: UTF8String);
begin
  inherited Create;
  Id := AId;
  Version := AVersion;
  Digest := ADigest;
end;

function TPraxoContract04ExtensionInstaller.IsComplete: Boolean;
begin
  Result := Assigned(Plan) and Assigned(Verify) and Assigned(Install) and
    Assigned(Activate) and Assigned(Cleanup);
end;

constructor EPraxoContract04PartialResource.CreateResource(AResource: TObject;
  const AMessage: UTF8String);
begin
  inherited Create(AMessage);
  Resource := AResource;
end;

constructor EPraxoContract04Config.CreateConfig(
  const ADiagnostics: TPraxoContract04Diagnostics;
  AReport: TPraxoContract04AssemblyReport;
  const ACleanup: TPraxoContract04Diagnostics);
var
  Index: Integer;
  MessageText: UTF8String;
begin
  MessageText := 'contract04 configuration rejected';
  if Length(ADiagnostics) > 0 then
    MessageText := PraxoContract04DiagnosticText(ADiagnostics[0]);
  inherited Create(MessageText);
  SetLength(Diagnostics, Length(ADiagnostics));
  for Index := 0 to High(ADiagnostics) do
    Diagnostics[Index] := ADiagnostics[Index];
  SetLength(CleanupDiagnostics, Length(ACleanup));
  for Index := 0 to High(ACleanup) do
    CleanupDiagnostics[Index] := ACleanup[Index];
  Report := AReport;
end;

function EPraxoContract04Config.PrimaryCode: UTF8String;
begin
  if Length(Diagnostics) > 0 then
    Result := Diagnostics[0].Code
  else
    Result := '';
end;

constructor TPraxoContract04AssemblyReport.Create(
  ALifetime: TPraxoContract04LifetimeBase; const ARevision: UTF8String);
begin
  inherited Create;
  FLifetime := ALifetime;
  Revision := ARevision;
  FReleased := False;
  FReleaseCache := nil;
end;

function TPraxoContract04AssemblyReport.Release: TPraxoContract04Diagnostics;
var
  Index: Integer;
begin
  if FReleased then
  begin
    SetLength(Result, Length(FReleaseCache));
    for Index := 0 to High(FReleaseCache) do
      Result[Index] := FReleaseCache[Index];
    Exit;
  end;
  FReleased := True;
  if FLifetime <> nil then
    FReleaseCache := FLifetime.Release
  else
    FReleaseCache := nil;
  SetLength(Result, Length(FReleaseCache));
  for Index := 0 to High(FReleaseCache) do
    Result[Index] := FReleaseCache[Index];
end;

function TPraxoContract04AssemblyReport.Close: TPraxoContract04Diagnostics;
begin
  Result := Release;
end;

function TPraxoContract04AssemblyHost.FindTool(
  const Name: UTF8String): TPraxoContract04Tool;
var
  Index: Integer;
begin
  for Index := 0 to High(FToolNames) do
    if FToolNames[Index] = Name then
      Exit(FTools[Index]);
  Result := nil;
end;

constructor TPraxoContract04AssemblyHost.Create(AModel: TPraxoContract04Model;
  const ANames: TPraxoStringArray;
  const ATools: array of TPraxoContract04Tool);
var
  Index: Integer;
begin
  inherited Create;
  FModel := AModel;
  SetLength(FToolNames, Length(ANames));
  SetLength(FTools, Length(ANames));
  for Index := 0 to High(ANames) do
  begin
    FToolNames[Index] := ANames[Index];
    if Index <= High(ATools) then
      FTools[Index] := ATools[Index]
    else
      FTools[Index] := nil;
  end;
end;

function TPraxoContract04AssemblyHost.Generate(
  Messages: TJSONArray): TJSONObject;
begin
  if FModel = nil then
    raise EPraxoAgent.CreateCode('AGENT_MODEL_REQUIRED', 'model required');
  Result := FModel.Generate(Messages);
end;

function TPraxoContract04AssemblyHost.ResolveTool(
  const Name: UTF8String): TObject;
begin
  Result := FindTool(Name);
end;

function TPraxoContract04AssemblyHost.InvokeTool(Instance: TObject;
  const Name: UTF8String; Arguments: TJSONObject): TJSONData;
var
  Tool: TPraxoContract04Tool;
begin
  Tool := nil;
  if (Instance <> nil) and (Instance is TPraxoContract04Tool) then
    Tool := TPraxoContract04Tool(Instance)
  else
    Tool := FindTool(Name);
  if Tool = nil then
    raise EPraxoAgent.CreateCode('TOOL_NOT_FOUND', 'tool not found: ' + Name);
  Result := Tool.Invoke(Arguments);
end;

function TPraxoContract04AssemblyHost.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
begin
  Result := InvokeTool(FindTool(Name), Name, Arguments);
end;

procedure TPraxoContract04AssemblyHost.Emit(const EventType: UTF8String);
begin
end;

function PraxoContract04AuthorizeBridge(const Kind, ToolName: UTF8String;
  Arguments: TJSONObject): Boolean;
var
  Decision: TPraxoContract04PolicyDecision;
  Args: TJSONObject;
begin
  if not Assigned(PraxoContract04ActivePolicy) then
    Exit(False);
  if Arguments <> nil then
    Args := TJSONObject(Arguments.Clone)
  else
    Args := TJSONObject.Create;
  try
    try
      Decision := PraxoContract04ActivePolicy(Kind, '', ToolName, Args);
    except
      raise EPraxoAgent.CreateCode('POLICY_ERROR', 'policy backend unavailable');
    end;
    Result := Decision.Allowed;
  finally
    Args.Free;
  end;
end;

constructor TPraxoContract04AssemblyHandle.Create(
  AReport: TPraxoContract04AssemblyReport; const ARevision,
  ADigest: UTF8String; AHost: TPraxoContract04AssemblyHost;
  const AOptions: TPraxoCandidateOptions; APolicy: TPraxoContract04Policy);
begin
  inherited Create;
  Report := AReport;
  Revision := ARevision;
  DefinitionDigest := ADigest;
  Host := AHost;
  Options := AOptions;
  Policy := APolicy;
  if Assigned(APolicy) then
    Options.Authorize := @PraxoContract04AuthorizeBridge;
  FClosed := False;
end;

function TPraxoContract04AssemblyHandle.IsClosed: Boolean;
begin
  Result := FClosed;
end;

function TPraxoContract04AssemblyHandle.Run(const SessionId,
  Prompt: UTF8String): TPraxoAgentResult;
var
  Previous: TPraxoContract04Policy;
  RunOptions: TPraxoCandidateOptions;
begin
  if FClosed then
    raise EPraxoAgent.CreateCode('AGENT_INVALID_OPTIONS',
      'contract04 assembly handle is closed');
  Previous := PraxoContract04ActivePolicy;
  PraxoContract04ActivePolicy := Policy;
  try
    RunOptions := Options;
    if SessionId <> '' then
      RunOptions.SessionId := SessionId;
    Result := PraxoCandidateRun(Host, Prompt, RunOptions);
  finally
    PraxoContract04ActivePolicy := Previous;
  end;
end;

function TPraxoContract04AssemblyHandle.Close: TPraxoContract04Diagnostics;
begin
  FClosed := True;
  if Report <> nil then
    Result := Report.Release
  else
    Result := nil;
end;

function TPraxoContract04AssemblyHandle.Release: TPraxoContract04Diagnostics;
begin
  Result := Close;
end;

function TPraxoContract04AssemblyHandle.Dispose: TPraxoContract04Diagnostics;
begin
  Result := Close;
end;

end.
