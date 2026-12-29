unit praxo_contract04_delegation;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, SyncObjs, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_candidate_types, praxo_candidate, praxo_contract04_json,
  praxo_contract04_schema, praxo_contract04_types;

type
  TPraxoContract04Action = record
    Kind: UTF8String;
    SessionId: UTF8String;
    ToolName: UTF8String;
    Arguments: TJSONObject;
    HasArguments: Boolean;
  end;

  TPraxoContract04Parent = class
  public
    ParentNode: TPraxoContract04Parent;
    DepthValue: Integer;
    ToolNamesValue: TPraxoStringArray;
    DelegableValue: TPraxoStringArray;
    DeniedValue: TPraxoStringArray;
    PoliciesValue: TPraxoContract04PolicyArray;
    PolicyErrorValue: Boolean;
    CancelledValue: Boolean;
    constructor Create(AParent: TPraxoContract04Parent; ADepth: Integer;
      const ATools, ADelegable, ADenied: TPraxoStringArray;
      const APolicies: TPraxoContract04PolicyArray; APolicyError: Boolean);
    function Depth: Integer;
    function Tools: TPraxoStringArray;
    function IsCancelled: Boolean;
  end;

  TPraxoContract04Admission = class
  public
    Outcome: UTF8String;
    Parent: TPraxoContract04Parent;
    constructor Create(const AOutcome: UTF8String;
      AParent: TPraxoContract04Parent = nil);
  end;

  TPraxoContract04Reservation = class
  public
    Node: TPraxoContract04Parent;
    UnitValue: UTF8String;
    ToolValue: UTF8String;
    Action: TPraxoContract04Action;
    HasAction: Boolean;
    Identity: UTF8String;
    constructor Create(ANode: TPraxoContract04Parent;
      const AUnit, ATool: UTF8String; const AAction: TPraxoContract04Action;
      AHasAction: Boolean; const AIdentity: UTF8String);
    function UnitText: UTF8String;
    function ToolName: UTF8String;
  end;

  TPraxoContract04ReservationResult = class
  public
    Outcome: UTF8String;
    Reservation: TPraxoContract04Reservation;
    constructor Create(const AOutcome: UTF8String;
      AReservation: TPraxoContract04Reservation = nil);
  end;

  TPraxoContract04Delegation = class;

  TPraxoContract04TaskResult = record
    State: UTF8String;
    Result: TPraxoAgentResult;
    HasError: Boolean;
    ErrorCode: UTF8String;
    ErrorMessage: UTF8String;
  end;

  TPraxoContract04Task = class
  private
    FLock: TCriticalSection;
    FManager: TPraxoContract04Delegation;
    FNode: TPraxoContract04Parent;
    FModel: TPraxoContract04Model;
    FSessionId: UTF8String;
    FPrompt: UTF8String;
    FInterruptHandler: TPraxoAgentDecisionHook;
    FInterruptOn: TPraxoStringArray;
    FState: UTF8String;
    FDone: Boolean;
    FResult: TPraxoAgentResult;
    FHasError: Boolean;
    FErrorCode: UTF8String;
    FErrorMessage: UTF8String;
  public
    constructor Create(AManager: TPraxoContract04Delegation;
      ANode: TPraxoContract04Parent; AModel: TPraxoContract04Model;
      const ASessionId, APrompt: UTF8String;
      AInterruptHandler: TPraxoAgentDecisionHook;
      const AInterruptOn: TPraxoStringArray);
    function Parent: TPraxoContract04Parent;
    function State: UTF8String;
    function IsDone: Boolean;
    function HasError: Boolean;
    function ErrorCode: UTF8String;
    function ErrorMessage: UTF8String;
    procedure MarkQueuedCancelled;
    procedure ExecuteBody;
    function Wait(TimeoutMs: Integer = 10000): TPraxoContract04TaskResult;
  end;

  TPraxoContract04Delegation = class
  private
    FMaxDepth: Integer;
    FLimits: array[0..2] of Int64;
    FConsumed: array[0..2] of Int64;
    FRoot: TPraxoContract04Parent;
    FBaseHost: TPraxoAgentHost;
    FFrozenNames: TPraxoStringArray;
    FFrozenTools: array of TObject;
    FAllNodes: array of TPraxoContract04Parent;
    FIdentities: TPraxoStringArray;
    FReservationIdentities: TPraxoStringArray;
    FReservations: array of TPraxoContract04Reservation;
    FUsedReservations: TPraxoStringArray;
    FSequence: Integer;
    FEffects: Int64;
    FWorkers: Integer;
    FQueueCapacity: Integer;
    FQueue: array of TPraxoContract04Task;
    FTasks: array of TPraxoContract04Task;
    FActive: Integer;
    FPaused: Boolean;
    FLock: TCriticalSection;
    function AvailableLocked(const UnitText: UTF8String): Boolean;
    function UnitIndex(const UnitText: UTF8String): Integer;
    function HasNodeLocked(Node: TPraxoContract04Parent): Boolean;
    function AdmitLocked(Parent: TPraxoContract04Parent;
      const Tools: TPraxoStringArray; const Identity: UTF8String;
      const DeniedTools: TPraxoStringArray; Policy: TPraxoContract04Policy;
      Request: TJSONObject): TPraxoContract04Admission;
    function AuthorizeLocked(Node: TPraxoContract04Parent;
      const UnitText, Tool: UTF8String;
      const Action: TPraxoContract04Action;
      HasAction: Boolean): UTF8String;
    function ReserveLocked(Node: TPraxoContract04Parent;
      const UnitText, Identity, Tool: UTF8String;
      const Action: TPraxoContract04Action;
      HasAction: Boolean): TPraxoContract04ReservationResult;
    function DispatchLocked(Target: TPraxoContract04Reservation): UTF8String;
    procedure PumpLocked;
    function RunAgentInternal(Node: TPraxoContract04Parent;
      Model: TPraxoContract04Model; const SessionId, Prompt: UTF8String;
      OnInterruptDecision: TPraxoAgentDecisionHook;
      const InterruptOn: TPraxoStringArray): TPraxoAgentResult;
  public
    constructor Create(MaxDepth: TJSONData; Limits: TJSONObject;
      const Tools, Delegable, Ceiling: TPraxoStringArray;
      BaseHost: TPraxoAgentHost = nil;
      const Policies: TPraxoContract04PolicyArray = nil;
      const DeniedTools: TPraxoStringArray = nil;
      PolicyError: Boolean = False; Workers: Integer = 1;
      QueueCapacity: Integer = 64); overload;
    constructor CreateFromRoot(RootConfig: TJSONObject;
      BaseHost: TPraxoAgentHost = nil;
      const Policies: TPraxoContract04PolicyArray = nil;
      Workers: Integer = 1; QueueCapacity: Integer = 64); overload;
    function MaxDepth: Integer;
    function Limit(const UnitText: UTF8String): Int64;
    function Consumed(const UnitText: UTF8String): Int64;
    function Effects: Int64;
    function Root: TPraxoContract04Parent;
    function FrozenTool(const Name: UTF8String): TObject;
    function HasNode(Node: TPraxoContract04Parent): Boolean;
    function IsNodeCancelled(Node: TPraxoContract04Parent): Boolean;
    function Admit(Parent: TPraxoContract04Parent;
      const Tools: TPraxoStringArray; const Identity: UTF8String = '';
      const DeniedTools: TPraxoStringArray = nil;
      Policy: TPraxoContract04Policy = nil;
      Request: TJSONObject = nil): TPraxoContract04Admission;
    function AuthorizeCode(Node: TPraxoContract04Parent;
      const UnitText: UTF8String; const Tool: UTF8String = ''): UTF8String; overload;
    function AuthorizeCodeAction(Node: TPraxoContract04Parent;
      const UnitText, Tool: UTF8String;
      const Action: TPraxoContract04Action;
      HasAction: Boolean): UTF8String;
    function Reserve(Node: TPraxoContract04Parent;
      const UnitText, Identity: UTF8String;
      const Tool: UTF8String = ''): TPraxoContract04ReservationResult;
      overload;
    function ReserveAction(Node: TPraxoContract04Parent;
      const UnitText, Identity, Tool: UTF8String;
      const Action: TPraxoContract04Action;
      HasAction: Boolean): TPraxoContract04ReservationResult; overload;
    function Dispatch(Target: TPraxoContract04Reservation): UTF8String;
    function Release(Target: TPraxoContract04Reservation): UTF8String;
    function Call(Node: TPraxoContract04Parent;
      const UnitText: UTF8String; const Tool: UTF8String = ''): UTF8String; overload;
    function CallAction(Node: TPraxoContract04Parent;
      const UnitText, Tool: UTF8String;
      const Action: TPraxoContract04Action;
      HasAction: Boolean): UTF8String; overload;
    function Cancel(Node: TPraxoContract04Parent): UTF8String;
    procedure Pause;
    procedure Resume;
    function LaunchAgent(Node: TPraxoContract04Parent;
      const Tools: TPraxoStringArray; Model: TPraxoContract04Model;
      const SessionId, Prompt: UTF8String;
      Policy: TPraxoContract04Policy = nil; Request: TJSONObject = nil;
      OnInterruptDecision: TPraxoAgentDecisionHook = nil;
      const InterruptOn: TPraxoStringArray = nil): TPraxoContract04Task;
    function RunAgent(Node: TPraxoContract04Parent;
      Model: TPraxoContract04Model; const SessionId, Prompt: UTF8String;
      OnInterruptDecision: TPraxoAgentDecisionHook = nil;
      const InterruptOn: TPraxoStringArray = nil): TPraxoAgentResult;
    procedure TaskComplete;
  end;

procedure PraxoContract04DelegationReject(const Outcome, UnitText: UTF8String);

implementation

threadvar
  ActiveDelegation: TPraxoContract04Delegation;
  ActiveDelegationNode: TPraxoContract04Parent;

type
  TContract04ChildHost = class(TPraxoAgentHost)
  public
    Manager: TPraxoContract04Delegation;
    Node: TPraxoContract04Parent;
    BaseHost: TPraxoAgentHost;
    Model: TPraxoContract04Model;
    SessionId: UTF8String;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    function ResolveTool(const Name: UTF8String): TObject; override;
    function InvokeTool(Instance: TObject; const Name: UTF8String;
      Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
    function CancelledHook: Boolean;
  end;

  TTaskWorker = class(TThread)
  private
    FTask: TPraxoContract04Task;
  protected
    procedure Execute; override;
  public
    constructor Create(ATask: TPraxoContract04Task);
  end;

function CopyNames(const Source: array of UTF8String): TPraxoStringArray;
var
  Index: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Source));
  for Index := 0 to High(Source) do
    Result[Index] := Source[Index];
end;

function CopyPolicies(const Source: array of TPraxoContract04Policy):
  TPraxoContract04PolicyArray;
var
  Index: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Source));
  for Index := 0 to High(Source) do
    Result[Index] := Source[Index];
end;

function StringInList(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;
var
  Index: Integer;
begin
  for Index := 0 to High(Values) do
    if Values[Index] = Value then
      Exit(True);
  Result := False;
end;

function UniqueSortedNames(const Values: TPraxoStringArray): TPraxoStringArray;
var
  Index, J: Integer;
  Temporary: UTF8String;
begin
  Result := nil;
  for Index := 0 to High(Values) do
    if not StringInList(Result, Values[Index]) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Values[Index];
    end;
  for Index := 0 to High(Result) - 1 do
    for J := Index + 1 to High(Result) do
      if Result[J] < Result[Index] then
      begin
        Temporary := Result[Index];
        Result[Index] := Result[J];
        Result[J] := Temporary;
      end;
end;

function IntersectNames(const Left, Right: TPraxoStringArray):
  TPraxoStringArray;
var
  Index: Integer;
begin
  Result := nil;
  for Index := 0 to High(Left) do
    if StringInList(Right, Left[Index]) and
      not StringInList(Result, Left[Index]) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := Left[Index];
    end;
  Result := UniqueSortedNames(Result);
end;

function PortableIntField(Data: TJSONData; const LabelName: UTF8String): Int64;
begin
  if not PraxoContract04IsPortableInt(Data, 0) then
    raise EPraxoAgent.CreateCode('AGENT_INVALID_OPTIONS',
      'invalid portable integer: ' + LabelName);
  Result := PraxoContract04IntValue(Data);
end;

procedure PraxoContract04DelegationReject(const Outcome,
  UnitText: UTF8String);
var
  Code: UTF8String;
begin
  if Outcome = 'scope-denied' then
  begin
    if UnitText = 'childRuns' then
      Code := 'AGENT_INVALID_OPTIONS'
    else
      Code := 'AGENT_TOOL_NOT_ALLOWED';
  end
  else if Outcome = 'policy-denied' then
    Code := 'AGENT_POLICY_DENIED'
  else if Outcome = 'policy-error' then
    Code := 'POLICY_ERROR'
  else if Outcome = 'cancelled' then
    Code := 'AGENT_CANCELLED'
  else if Outcome = 'budget-denied' then
  begin
    if UnitText = 'modelCalls' then
      Code := 'AGENT_MODEL_CALL_LIMIT'
    else if UnitText = 'toolCalls' then
      Code := 'AGENT_TOOL_CALL_LIMIT'
    else
      Code := 'AGENT_INVALID_OPTIONS';
  end
  else
    Code := 'AGENT_INVALID_OPTIONS';
  raise EPraxoAgent.CreateCode(Code, 'governed delegation ' + Outcome);
end;

constructor TPraxoContract04Parent.Create(AParent: TPraxoContract04Parent;
  ADepth: Integer; const ATools, ADelegable, ADenied: TPraxoStringArray;
  const APolicies: TPraxoContract04PolicyArray; APolicyError: Boolean);
begin
  inherited Create;
  ParentNode := AParent;
  DepthValue := ADepth;
  ToolNamesValue := CopyNames(ATools);
  DelegableValue := CopyNames(ADelegable);
  DeniedValue := CopyNames(ADenied);
  PoliciesValue := CopyPolicies(APolicies);
  PolicyErrorValue := APolicyError;
  CancelledValue := False;
end;

function TPraxoContract04Parent.Depth: Integer;
begin
  Result := DepthValue;
end;

function TPraxoContract04Parent.Tools: TPraxoStringArray;
begin
  Result := CopyNames(ToolNamesValue);
end;

function TPraxoContract04Parent.IsCancelled: Boolean;
begin
  Result := CancelledValue;
end;

constructor TPraxoContract04Admission.Create(const AOutcome: UTF8String;
  AParent: TPraxoContract04Parent);
begin
  inherited Create;
  Outcome := AOutcome;
  Parent := AParent;
end;

constructor TPraxoContract04Reservation.Create(ANode: TPraxoContract04Parent;
  const AUnit, ATool: UTF8String; const AAction: TPraxoContract04Action;
  AHasAction: Boolean; const AIdentity: UTF8String);
begin
  inherited Create;
  Node := ANode;
  UnitValue := AUnit;
  ToolValue := ATool;
  Action := AAction;
  HasAction := AHasAction;
  Identity := AIdentity;
end;

function TPraxoContract04Reservation.UnitText: UTF8String;
begin
  Result := UnitValue;
end;

function TPraxoContract04Reservation.ToolName: UTF8String;
begin
  Result := ToolValue;
end;

constructor TPraxoContract04ReservationResult.Create(const AOutcome: UTF8String;
  AReservation: TPraxoContract04Reservation);
begin
  inherited Create;
  Outcome := AOutcome;
  Reservation := AReservation;
end;

constructor TPraxoContract04Task.Create(AManager: TPraxoContract04Delegation;
  ANode: TPraxoContract04Parent; AModel: TPraxoContract04Model;
  const ASessionId, APrompt: UTF8String;
  AInterruptHandler: TPraxoAgentDecisionHook;
  const AInterruptOn: TPraxoStringArray);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FManager := AManager;
  FNode := ANode;
  FModel := AModel;
  FSessionId := ASessionId;
  FPrompt := APrompt;
  FInterruptHandler := AInterruptHandler;
  FInterruptOn := CopyNames(AInterruptOn);
  FState := 'queued';
  FDone := False;
  FResult.Output := '';
  FResult.Steps := 0;
  FResult.InputTokens := 0;
  FResult.OutputTokens := 0;
  FResult.Messages := nil;
  FHasError := False;
  FErrorCode := '';
  FErrorMessage := '';
end;

function TPraxoContract04Task.Parent: TPraxoContract04Parent;
begin
  Result := FNode;
end;

function TPraxoContract04Task.State: UTF8String;
begin
  FLock.Enter;
  try
    Result := FState;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Task.IsDone: Boolean;
begin
  FLock.Enter;
  try
    Result := FDone;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Task.HasError: Boolean;
begin
  FLock.Enter;
  try
    Result := FHasError;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Task.ErrorCode: UTF8String;
begin
  FLock.Enter;
  try
    Result := FErrorCode;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Task.ErrorMessage: UTF8String;
begin
  FLock.Enter;
  try
    Result := FErrorMessage;
  finally
    FLock.Leave;
  end;
end;

procedure TPraxoContract04Task.MarkQueuedCancelled;
begin
  FLock.Enter;
  try
    if FState = 'queued' then
    begin
      FState := 'cancelled';
      FDone := True;
    end;
  finally
    FLock.Leave;
  end;
end;

procedure TPraxoContract04Task.ExecuteBody;
var
  RunResult: TPraxoAgentResult;
  Failed, Aborted: Boolean;
  ErrorCodeValue, ErrorMessageValue, FinalState: UTF8String;
begin
  Aborted := False;
  FLock.Enter;
  try
    if FState <> 'queued' then
      Aborted := True
    else
      FState := 'running';
  finally
    FLock.Leave;
  end;
  if Aborted then
  begin
    FManager.TaskComplete;
    Exit;
  end;
  Failed := False;
  ErrorCodeValue := '';
  ErrorMessageValue := '';
  RunResult.Output := '';
  RunResult.Steps := 0;
  RunResult.InputTokens := 0;
  RunResult.OutputTokens := 0;
  RunResult.Messages := nil;
  try
    RunResult := FManager.RunAgentInternal(FNode, FModel, FSessionId, FPrompt,
      FInterruptHandler, FInterruptOn);
  except
    on E: EPraxoExecutionError do
    begin
      Failed := True;
      ErrorCodeValue := E.Code;
      ErrorMessageValue := E.Message;
    end;
    on E: Exception do
    begin
      Failed := True;
      ErrorCodeValue := 'EXECUTION_INTERNAL';
      ErrorMessageValue := E.Message;
    end;
  end;
  if FNode.CancelledValue then
    FinalState := 'cancelled'
  else if Failed then
    FinalState := 'failed'
  else
    FinalState := 'completed';
  FLock.Enter;
  try
    if (FState = 'running') and not FDone then
    begin
      if FinalState = 'cancelled' then
      begin
        FResult.Output := '';
        FResult.Steps := 0;
        FResult.InputTokens := 0;
        FResult.OutputTokens := 0;
        FResult.Messages := nil;
        FHasError := False;
        FErrorCode := '';
        FErrorMessage := '';
      end
      else
      begin
        FResult := RunResult;
        FHasError := Failed;
        FErrorCode := ErrorCodeValue;
        FErrorMessage := ErrorMessageValue;
      end;
      FState := FinalState;
    end;
  finally
    FLock.Leave;
  end;
  FManager.TaskComplete;
  FLock.Enter;
  try
    FDone := True;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Task.Wait(
  TimeoutMs: Integer): TPraxoContract04TaskResult;
var
  Deadline: QWord;
begin
  Deadline := GetTickCount64 + QWord(TimeoutMs);
  while True do
  begin
    FLock.Enter;
    try
      if FDone then
      begin
        Result.State := FState;
        Result.Result := FResult;
        Result.HasError := FHasError;
        Result.ErrorCode := FErrorCode;
        Result.ErrorMessage := FErrorMessage;
        Exit;
      end;
    finally
      FLock.Leave;
    end;
    if GetTickCount64 >= Deadline then
      raise Exception.Create('contract04 delegation task wait timed out');
    Sleep(1);
  end;
end;

constructor TTaskWorker.Create(ATask: TPraxoContract04Task);
begin
  inherited Create(True);
  FreeOnTerminate := True;
  FTask := ATask;
end;

procedure TTaskWorker.Execute;
begin
  FTask.ExecuteBody;
end;

function TContract04ChildHost.Generate(Messages: TJSONArray): TJSONObject;
var
  Action: TPraxoContract04Action;
  Outcome: UTF8String;
begin
  Action.Kind := '';
  Action.SessionId := '';
  Action.ToolName := '';
  Action.Arguments := nil;
  Action.HasArguments := False;
  Outcome := Manager.CallAction(Node, 'modelCalls', '', Action, False);
  if Outcome <> 'dispatched' then
    PraxoContract04DelegationReject(Outcome, 'modelCalls');
  Result := Model.Generate(Messages);
end;

function TContract04ChildHost.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
begin
  Result := InvokeTool(ResolveTool(Name), Name, Arguments);
end;

function TContract04ChildHost.ResolveTool(const Name: UTF8String): TObject;
begin
  Result := Manager.FrozenTool(Name);
end;

function TContract04ChildHost.InvokeTool(Instance: TObject;
  const Name: UTF8String; Arguments: TJSONObject): TJSONData;
var
  Snapshot: TJSONObject;
  Action: TPraxoContract04Action;
  Outcome: UTF8String;
  Data: TJSONData;
begin
  Snapshot := nil;
  if Arguments <> nil then
    Snapshot := TJSONObject(PraxoContract04CopyJson(Arguments))
  else
    Snapshot := TJSONObject.Create;
  try
    Action.Kind := 'tool.invoke';
    Action.SessionId := SessionId;
    Action.ToolName := Name;
    Action.Arguments := Snapshot;
    Action.HasArguments := True;
    Outcome := Manager.CallAction(Node, 'toolCalls', Name, Action, True);
    if Outcome <> 'dispatched' then
      PraxoContract04DelegationReject(Outcome, 'toolCalls');
    if BaseHost = nil then
      raise EPraxoAgent.CreateCode('TOOL_NOT_FOUND', 'tool not found: ' + Name);
    Data := BaseHost.InvokeTool(Instance, Name, Snapshot);
    Result := Data;
  finally
    Snapshot.Free;
  end;
end;

procedure TContract04ChildHost.Emit(const EventType: UTF8String);
begin
end;

function TContract04ChildHost.CancelledHook: Boolean;
begin
  Result := Manager.IsNodeCancelled(Node);
end;

function DelegationAuthorizeBridge(const Kind, ToolName: UTF8String;
  Arguments: TJSONObject): Boolean;
var
  Manager: TPraxoContract04Delegation;
  Node: TPraxoContract04Parent;
  UnitText, Outcome: UTF8String;
  Action: TPraxoContract04Action;
begin
  Manager := ActiveDelegation;
  Node := ActiveDelegationNode;
  if Manager = nil then
    raise EPraxoAgent.CreateCode('POLICY_ERROR', 'policy backend unavailable');
  if Kind = 'tool.invoke' then
    UnitText := 'toolCalls'
  else
    UnitText := 'modelCalls';
  Action.Kind := Kind;
  Action.SessionId := '';
  Action.ToolName := ToolName;
  if Arguments <> nil then
    Action.Arguments := TJSONObject(Arguments.Clone)
  else
    Action.Arguments := TJSONObject.Create;
  Action.HasArguments := True;
  try
    Outcome := Manager.AuthorizeCodeAction(Node, UnitText, ToolName, Action, True);
    if (Outcome = 'allowed') or (Outcome = 'cancelled') then
      Result := True
    else
    begin
      PraxoContract04DelegationReject(Outcome, UnitText);
      Result := False;
    end;
  finally
    Action.Arguments.Free;
  end;
end;

constructor TPraxoContract04Delegation.Create(MaxDepth: TJSONData;
  Limits: TJSONObject; const Tools, Delegable, Ceiling: TPraxoStringArray;
  BaseHost: TPraxoAgentHost; const Policies: TPraxoContract04PolicyArray;
  const DeniedTools: TPraxoStringArray; PolicyError: Boolean;
  Workers: Integer; QueueCapacity: Integer);
var
  UnitText, ToolName: UTF8String;
  Index: Integer;
  MaxDepthValue: Int64;
  Frozen, FrozenDelegable: TPraxoStringArray;
  Instance: TObject;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  MaxDepthValue := PortableIntField(MaxDepth, 'maxDepth');
  FMaxDepth := Integer(MaxDepthValue);
  if (Limits = nil) or (Limits.Count <> 3) then
    raise EPraxoAgent.CreateCode('AGENT_INVALID_OPTIONS',
      'three explicit budgets required');
  for Index := 0 to 2 do
  begin
    if Index = 0 then UnitText := 'childRuns'
    else if Index = 1 then UnitText := 'modelCalls'
    else UnitText := 'toolCalls';
    if Limits.Find(UnitText) = nil then
      raise EPraxoAgent.CreateCode('AGENT_INVALID_OPTIONS',
        'three explicit budgets required');
    FLimits[Index] := PortableIntField(Limits.Find(UnitText), UnitText);
    FConsumed[Index] := 0;
  end;
  if (Workers < 1) or (Workers > 1024) or (QueueCapacity < 1) or
    (QueueCapacity > 2147483647) then
    raise EPraxoAgent.CreateCode('AGENT_INVALID_OPTIONS',
      'invalid worker bound');
  FWorkers := Workers;
  FQueueCapacity := QueueCapacity;
  FBaseHost := BaseHost;
  Frozen := IntersectNames(Tools, Ceiling);
  for Index := 0 to High(Frozen) do
  begin
    if BaseHost = nil then
      Continue;
    try
      Instance := BaseHost.ResolveTool(Frozen[Index]);
      if Instance <> nil then
      begin
        SetLength(FFrozenNames, Length(FFrozenNames) + 1);
        SetLength(FFrozenTools, Length(FFrozenTools) + 1);
        FFrozenNames[High(FFrozenNames)] := Frozen[Index];
        FFrozenTools[High(FFrozenTools)] := Instance;
      end;
    except
    end;
  end;
  FrozenDelegable := UniqueSortedNames(Delegable);
  FRoot := TPraxoContract04Parent.Create(nil, 0, Frozen, FrozenDelegable,
    UniqueSortedNames(DeniedTools), Policies, PolicyError);
  SetLength(FAllNodes, 1);
  FAllNodes[0] := FRoot;
  SetLength(FIdentities, 1);
  FIdentities[0] := 'root';
  FSequence := 0;
  FEffects := 0;
  FActive := 0;
  FPaused := False;
  ToolName := '';
  if ToolName = '' then ;
end;

constructor TPraxoContract04Delegation.CreateFromRoot(RootConfig: TJSONObject;
  BaseHost: TPraxoAgentHost; const Policies: TPraxoContract04PolicyArray;
  Workers: Integer; QueueCapacity: Integer);
var
  MaxDepthData, LimitsData: TJSONData;
  Limits: TJSONObject;
  Tools, Delegable, Ceiling, Denied: TPraxoStringArray;
begin
  MaxDepthData := PraxoContract04FieldOf(RootConfig, 'maxDepth');
  LimitsData := PraxoContract04FieldOf(RootConfig, 'limits');
  Limits := nil;
  if (LimitsData <> nil) and (LimitsData.JSONType = jtObject) then
    Limits := TJSONObject(LimitsData);
  Tools := PraxoContract04StringArrayOf(PraxoContract04FieldOf(RootConfig,
    'tools'));
  Delegable := PraxoContract04StringArrayOf(PraxoContract04FieldOf(
    RootConfig, 'delegable'));
  Ceiling := PraxoContract04StringArrayOf(PraxoContract04FieldOf(RootConfig,
    'ceiling'));
  Denied := PraxoContract04StringArrayOf(PraxoContract04FieldOf(RootConfig,
    'deniedTools'));
  Create(MaxDepthData, Limits, Tools, Delegable, Ceiling, BaseHost, Policies,
    Denied, PraxoContract04FieldBool(RootConfig, 'policyError', False),
    Workers, QueueCapacity);
end;

function TPraxoContract04Delegation.MaxDepth: Integer;
begin
  Result := FMaxDepth;
end;

function TPraxoContract04Delegation.UnitIndex(const UnitText: UTF8String): Integer;
begin
  if UnitText = 'childRuns' then
    Result := 0
  else if UnitText = 'modelCalls' then
    Result := 1
  else if UnitText = 'toolCalls' then
    Result := 2
  else
    Result := -1;
end;

function TPraxoContract04Delegation.Limit(const UnitText: UTF8String): Int64;
var
  Index: Integer;
begin
  Index := UnitIndex(UnitText);
  if Index < 0 then
    Exit(0);
  FLock.Enter;
  try
    Result := FLimits[Index];
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.Consumed(
  const UnitText: UTF8String): Int64;
var
  Index: Integer;
begin
  Index := UnitIndex(UnitText);
  if Index < 0 then
    Exit(0);
  FLock.Enter;
  try
    Result := FConsumed[Index];
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.Effects: Int64;
begin
  FLock.Enter;
  try
    Result := FEffects;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.Root: TPraxoContract04Parent;
begin
  Result := FRoot;
end;

function TPraxoContract04Delegation.FrozenTool(
  const Name: UTF8String): TObject;
var
  Index: Integer;
begin
  FLock.Enter;
  try
    for Index := 0 to High(FFrozenNames) do
      if FFrozenNames[Index] = Name then
        Exit(FFrozenTools[Index]);
    Result := nil;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.HasNodeLocked(
  Node: TPraxoContract04Parent): Boolean;
var
  Index: Integer;
begin
  if Node = nil then
    Exit(False);
  for Index := 0 to High(FAllNodes) do
    if FAllNodes[Index] = Node then
      Exit(True);
  Result := False;
end;

function TPraxoContract04Delegation.HasNode(
  Node: TPraxoContract04Parent): Boolean;
begin
  FLock.Enter;
  try
    Result := HasNodeLocked(Node);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.IsNodeCancelled(
  Node: TPraxoContract04Parent): Boolean;
begin
  FLock.Enter;
  try
    Result := (Node = nil) or Node.CancelledValue;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.AvailableLocked(
  const UnitText: UTF8String): Boolean;
var
  Index, Held, UnitIdx: Integer;
begin
  UnitIdx := UnitIndex(UnitText);
  if UnitIdx < 0 then
    Exit(False);
  Held := 0;
  for Index := 0 to High(FReservations) do
    if FReservations[Index].UnitValue = UnitText then
      Inc(Held);
  Result := FConsumed[UnitIdx] + Held < FLimits[UnitIdx];
end;

function TPraxoContract04Delegation.AdmitLocked(Parent: TPraxoContract04Parent;
  const Tools: TPraxoStringArray; const Identity: UTF8String;
  const DeniedTools: TPraxoStringArray; Policy: TPraxoContract04Policy;
  Request: TJSONObject): TPraxoContract04Admission;
const
  ForbiddenKeys: array[0..5] of UTF8String = (
    'depth', 'maxDepth', 'limits', 'ledger', 'allowNoPolicy', 'policy'
  );
var
  Index: Integer;
  IdText: UTF8String;
  Names, AllowedScope, ChildDelegable, CombinedDenied: TPraxoStringArray;
  ChildPolicies: TPraxoContract04PolicyArray;
  Node: TPraxoContract04Parent;
begin
  if Request <> nil then
    for Index := 0 to High(ForbiddenKeys) do
      if Request.Find(ForbiddenKeys[Index]) <> nil then
        Exit(TPraxoContract04Admission.Create('reset-denied'));
  if (Parent = nil) or not HasNodeLocked(Parent) then
    Exit(TPraxoContract04Admission.Create('parent-denied'));
  if Parent.CancelledValue then
    Exit(TPraxoContract04Admission.Create('cancelled'));
  if Identity <> '' then
    IdText := Identity
  else
  begin
    Inc(FSequence);
    IdText := 'child-' + IntToStr(FSequence);
  end;
  if StringInList(FIdentities, IdText) then
    Exit(TPraxoContract04Admission.Create('identity-denied'));
  if Parent.DepthValue + 1 > FMaxDepth then
    Exit(TPraxoContract04Admission.Create('depth-denied'));
  Names := UniqueSortedNames(Tools);
  AllowedScope := IntersectNames(Parent.ToolNamesValue,
    Parent.DelegableValue);
  for Index := 0 to High(Names) do
    if not StringInList(AllowedScope, Names[Index]) then
      Exit(TPraxoContract04Admission.Create('scope-denied'));
  if not AvailableLocked('childRuns') then
    Exit(TPraxoContract04Admission.Create('budget-denied'));
  Inc(FConsumed[0]);
  ChildPolicies := CopyPolicies(Parent.PoliciesValue);
  if Assigned(Policy) then
  begin
    SetLength(ChildPolicies, Length(ChildPolicies) + 1);
    ChildPolicies[High(ChildPolicies)] := Policy;
  end;
  ChildDelegable := IntersectNames(Names, Parent.DelegableValue);
  CombinedDenied := CopyNames(Parent.DeniedValue);
  if DeniedTools <> nil then
    for Index := 0 to High(DeniedTools) do
    begin
      SetLength(CombinedDenied, Length(CombinedDenied) + 1);
      CombinedDenied[High(CombinedDenied)] := DeniedTools[Index];
    end;
  ChildDelegable := UniqueSortedNames(ChildDelegable);
  CombinedDenied := UniqueSortedNames(CombinedDenied);
  Node := TPraxoContract04Parent.Create(Parent, Parent.DepthValue + 1, Names,
    ChildDelegable, CombinedDenied, ChildPolicies,
    Parent.PolicyErrorValue);
  SetLength(FAllNodes, Length(FAllNodes) + 1);
  FAllNodes[High(FAllNodes)] := Node;
  SetLength(FIdentities, Length(FIdentities) + 1);
  FIdentities[High(FIdentities)] := IdText;
  Result := TPraxoContract04Admission.Create('admitted', Node);
end;

function TPraxoContract04Delegation.Admit(Parent: TPraxoContract04Parent;
  const Tools: TPraxoStringArray; const Identity: UTF8String;
  const DeniedTools: TPraxoStringArray; Policy: TPraxoContract04Policy;
  Request: TJSONObject): TPraxoContract04Admission;
begin
  FLock.Enter;
  try
    Result := AdmitLocked(Parent, Tools, Identity, DeniedTools, Policy,
      Request);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.AuthorizeLocked(
  Node: TPraxoContract04Parent; const UnitText, Tool: UTF8String;
  const Action: TPraxoContract04Action; HasAction: Boolean): UTF8String;
var
  Index: Integer;
  PolicyFn: TPraxoContract04Policy;
  PolicyAction: TPraxoContract04Action;
  Decision: TPraxoContract04PolicyDecision;
begin
  if (Node = nil) or not HasNodeLocked(Node) then
    Exit('parent-denied');
  if Node.CancelledValue then
    Exit('cancelled');
  if (UnitText <> 'modelCalls') and (UnitText <> 'toolCalls') then
    Exit('unit-denied');
  if (UnitText = 'toolCalls') and
    not StringInList(Node.ToolNamesValue, Tool) then
    Exit('scope-denied');
  if Node.PolicyErrorValue then
    Exit('policy-error');
  if (UnitText = 'toolCalls') and StringInList(Node.DeniedValue, Tool) then
    Exit('policy-denied');
  for Index := 0 to High(Node.PoliciesValue) do
  begin
    PolicyFn := Node.PoliciesValue[Index];
    if not Assigned(PolicyFn) then
      Continue;
    if HasAction and (Action.Kind <> '') then
      PolicyAction.Kind := Action.Kind
    else if UnitText = 'modelCalls' then
      PolicyAction.Kind := 'model.generate'
    else
      PolicyAction.Kind := 'tool.invoke';
    PolicyAction.SessionId := Action.SessionId;
    if Tool <> '' then
      PolicyAction.ToolName := Tool
    else
      PolicyAction.ToolName := Action.ToolName;
    PolicyAction.HasArguments := HasAction;
    if HasAction and (Action.Arguments <> nil) then
      PolicyAction.Arguments := TJSONObject(PraxoContract04CopyJson(Action.Arguments))
    else
      PolicyAction.Arguments := TJSONObject.Create;
    try
      try
        Decision := PolicyFn(PolicyAction.Kind, PolicyAction.SessionId,
          PolicyAction.ToolName, PolicyAction.Arguments);
        if not Decision.Allowed then
          Exit('policy-denied');
      except
        Exit('policy-error');
      end;
    finally
      PolicyAction.Arguments.Free;
    end;
  end;
  Result := 'allowed';
end;

function TPraxoContract04Delegation.AuthorizeCode(Node: TPraxoContract04Parent;
  const UnitText: UTF8String; const Tool: UTF8String): UTF8String;
var
  Action: TPraxoContract04Action;
begin
  Action.Kind := '';
  Action.SessionId := '';
  Action.ToolName := '';
  Action.Arguments := nil;
  Action.HasArguments := False;
  FLock.Enter;
  try
    Result := AuthorizeLocked(Node, UnitText, Tool, Action, False);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.AuthorizeCodeAction(
  Node: TPraxoContract04Parent; const UnitText, Tool: UTF8String;
  const Action: TPraxoContract04Action; HasAction: Boolean): UTF8String;
begin
  FLock.Enter;
  try
    Result := AuthorizeLocked(Node, UnitText, Tool, Action, HasAction);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.ReserveLocked(
  Node: TPraxoContract04Parent; const UnitText, Identity, Tool: UTF8String;
  const Action: TPraxoContract04Action;
  HasAction: Boolean): TPraxoContract04ReservationResult;
var
  Auth: UTF8String;
  SavedAction: TPraxoContract04Action;
  Reservation: TPraxoContract04Reservation;
  Index: Integer;
begin
  Auth := AuthorizeLocked(Node, UnitText, Tool, Action, HasAction);
  if Auth <> 'allowed' then
    Exit(TPraxoContract04ReservationResult.Create(Auth));
  if StringInList(FUsedReservations, Identity) then
    Exit(TPraxoContract04ReservationResult.Create('reservation-denied'));
  if not AvailableLocked(UnitText) then
    Exit(TPraxoContract04ReservationResult.Create('budget-denied'));
  SavedAction.Kind := Action.Kind;
  SavedAction.SessionId := Action.SessionId;
  SavedAction.ToolName := Action.ToolName;
  SavedAction.HasArguments := HasAction;
  if HasAction and (Action.Arguments <> nil) then
    SavedAction.Arguments := TJSONObject(PraxoContract04CopyJson(Action.Arguments))
  else
    SavedAction.Arguments := TJSONObject.Create;
  Reservation := TPraxoContract04Reservation.Create(Node, UnitText, Tool,
    SavedAction, HasAction, Identity);
  SetLength(FUsedReservations, Length(FUsedReservations) + 1);
  FUsedReservations[High(FUsedReservations)] := Identity;
  Index := Length(FReservations);
  SetLength(FReservations, Index + 1);
  FReservations[Index] := Reservation;
  Result := TPraxoContract04ReservationResult.Create('reserved', Reservation);
end;

function TPraxoContract04Delegation.Reserve(Node: TPraxoContract04Parent;
  const UnitText, Identity, Tool: UTF8String): TPraxoContract04ReservationResult;
var
  Action: TPraxoContract04Action;
begin
  Action.Kind := '';
  Action.SessionId := '';
  Action.ToolName := '';
  Action.Arguments := nil;
  Action.HasArguments := False;
  Result := ReserveAction(Node, UnitText, Identity, Tool, Action, False);
end;

function TPraxoContract04Delegation.ReserveAction(
  Node: TPraxoContract04Parent; const UnitText, Identity, Tool: UTF8String;
  const Action: TPraxoContract04Action;
  HasAction: Boolean): TPraxoContract04ReservationResult;
begin
  FLock.Enter;
  try
    Result := ReserveLocked(Node, UnitText, Identity, Tool, Action, HasAction);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.DispatchLocked(
  Target: TPraxoContract04Reservation): UTF8String;
var
  Index, FoundIndex, UnitIdx: Integer;
  Saved: TPraxoContract04Reservation;
  Auth: UTF8String;
begin
  if Target = nil then
    Exit('reservation-denied');
  FoundIndex := -1;
  for Index := 0 to High(FReservations) do
    if FReservations[Index] = Target then
    begin
      FoundIndex := Index;
      Break;
    end;
  if FoundIndex < 0 then
    Exit('reservation-denied');
  Saved := FReservations[FoundIndex];
  for Index := FoundIndex to High(FReservations) - 1 do
    FReservations[Index] := FReservations[Index + 1];
  SetLength(FReservations, Length(FReservations) - 1);
  Auth := AuthorizeLocked(Saved.Node, Saved.UnitValue, Saved.ToolValue,
    Saved.Action, Saved.HasAction);
  if Auth <> 'allowed' then
    Exit(Auth);
  UnitIdx := UnitIndex(Saved.UnitValue);
  if UnitIdx >= 0 then
    Inc(FConsumed[UnitIdx]);
  if Saved.UnitValue = 'toolCalls' then
    Inc(FEffects);
  Result := 'dispatched';
end;

function TPraxoContract04Delegation.Dispatch(
  Target: TPraxoContract04Reservation): UTF8String;
begin
  FLock.Enter;
  try
    Result := DispatchLocked(Target);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.Release(
  Target: TPraxoContract04Reservation): UTF8String;
var
  Index, FoundIndex: Integer;
begin
  FLock.Enter;
  try
    if Target = nil then
      Exit('reservation-denied');
    FoundIndex := -1;
    for Index := 0 to High(FReservations) do
      if FReservations[Index] = Target then
      begin
        FoundIndex := Index;
        Break;
      end;
    if FoundIndex < 0 then
      Exit('reservation-denied');
    for Index := FoundIndex to High(FReservations) - 1 do
      FReservations[Index] := FReservations[Index + 1];
    SetLength(FReservations, Length(FReservations) - 1);
    Result := 'released';
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.Call(Node: TPraxoContract04Parent;
  const UnitText: UTF8String; const Tool: UTF8String): UTF8String;
var
  Action: TPraxoContract04Action;
begin
  Action.Kind := '';
  Action.SessionId := '';
  Action.ToolName := '';
  Action.Arguments := nil;
  Action.HasArguments := False;
  Result := CallAction(Node, UnitText, Tool, Action, False);
end;

function TPraxoContract04Delegation.CallAction(Node: TPraxoContract04Parent;
  const UnitText, Tool: UTF8String; const Action: TPraxoContract04Action;
  HasAction: Boolean): UTF8String;
var
  Key: UTF8String;
  Reserved: TPraxoContract04ReservationResult;
begin
  FLock.Enter;
  try
    Inc(FSequence);
    Key := 'call-' + IntToStr(FSequence);
    Reserved := ReserveLocked(Node, UnitText, Key, Tool, Action, HasAction);
    if Reserved.Outcome <> 'reserved' then
      Exit(Reserved.Outcome);
    Result := DispatchLocked(Reserved.Reservation);
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.Cancel(
  Node: TPraxoContract04Parent): UTF8String;
var
  Index, ResIndex, QueueIndex: Integer;
  Current: TPraxoContract04Parent;
  NodeIndex: Integer;
  Remove: Boolean;
begin
  FLock.Enter;
  try
    if (Node = nil) or not HasNodeLocked(Node) then
      Exit('parent-denied');
    for Index := 0 to High(FAllNodes) do
    begin
      Current := FAllNodes[Index];
      while Current <> nil do
      begin
        if Current = Node then
        begin
          FAllNodes[Index].CancelledValue := True;
          Break;
        end;
        Current := Current.ParentNode;
      end;
    end;
    ResIndex := 0;
    while ResIndex < Length(FReservations) do
    begin
      Remove := FReservations[ResIndex].Node.CancelledValue;
      if Remove then
      begin
        for NodeIndex := ResIndex to High(FReservations) - 1 do
          FReservations[NodeIndex] := FReservations[NodeIndex + 1];
        SetLength(FReservations, Length(FReservations) - 1);
      end
      else
        Inc(ResIndex);
    end;
    for Index := 0 to High(FTasks) do
      if FTasks[Index].Parent.CancelledValue and
        (FTasks[Index].State = 'queued') then
        FTasks[Index].MarkQueuedCancelled;
    QueueIndex := 0;
    for Index := 0 to High(FQueue) do
      if FQueue[Index].State = 'queued' then
      begin
        FQueue[QueueIndex] := FQueue[Index];
        Inc(QueueIndex);
      end;
    SetLength(FQueue, QueueIndex);
    Result := 'cancelled';
  finally
    FLock.Leave;
  end;
end;

procedure TPraxoContract04Delegation.Pause;
begin
  FLock.Enter;
  try
    FPaused := True;
  finally
    FLock.Leave;
  end;
end;

procedure TPraxoContract04Delegation.Resume;
begin
  FLock.Enter;
  try
    FPaused := False;
    PumpLocked;
  finally
    FLock.Leave;
  end;
end;

procedure TPraxoContract04Delegation.PumpLocked;
var
  NextTask: TPraxoContract04Task;
  Index, QueueIndex: Integer;
  Candidate: TPraxoContract04Task;
  Worker: TTaskWorker;
begin
  while (not FPaused) and (FActive < FWorkers) do
  begin
    NextTask := nil;
    QueueIndex := 0;
    while QueueIndex < Length(FQueue) do
    begin
      Candidate := FQueue[QueueIndex];
      Inc(QueueIndex);
      if Candidate.State <> 'queued' then
        Continue;
      if Candidate.Parent.CancelledValue then
      begin
        Candidate.MarkQueuedCancelled;
        Continue;
      end;
      NextTask := Candidate;
      Break;
    end;
    if QueueIndex > 0 then
    begin
      if QueueIndex >= Length(FQueue) then
        SetLength(FQueue, 0)
      else
      begin
        for Index := 0 to Length(FQueue) - QueueIndex - 1 do
          FQueue[Index] := FQueue[Index + QueueIndex];
        SetLength(FQueue, Length(FQueue) - QueueIndex);
      end;
    end;
    if NextTask = nil then
      Exit;
    Inc(FActive);
    Worker := TTaskWorker.Create(NextTask);
    Worker.Start;
  end;
end;

procedure TPraxoContract04Delegation.TaskComplete;
begin
  FLock.Enter;
  try
    if FActive > 0 then
      Dec(FActive);
    PumpLocked;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.LaunchAgent(
  Node: TPraxoContract04Parent; const Tools: TPraxoStringArray;
  Model: TPraxoContract04Model; const SessionId, Prompt: UTF8String;
  Policy: TPraxoContract04Policy; Request: TJSONObject;
  OnInterruptDecision: TPraxoAgentDecisionHook;
  const InterruptOn: TPraxoStringArray): TPraxoContract04Task;
var
  QueuedCount, Index: Integer;
  Admission: TPraxoContract04Admission;
  Task: TPraxoContract04Task;
begin
  FLock.Enter;
  try
    QueuedCount := 0;
    for Index := 0 to High(FQueue) do
      if FQueue[Index].State = 'queued' then
        Inc(QueuedCount);
    if QueuedCount + FActive >= FQueueCapacity + FWorkers then
      PraxoContract04DelegationReject('queue-denied', 'childRuns');
    Admission := AdmitLocked(Node, Tools, '', nil, Policy, Request);
    if Admission.Parent = nil then
      PraxoContract04DelegationReject(Admission.Outcome, 'childRuns');
    Task := TPraxoContract04Task.Create(Self, Admission.Parent, Model,
      SessionId, Prompt, OnInterruptDecision, InterruptOn);
    SetLength(FTasks, Length(FTasks) + 1);
    FTasks[High(FTasks)] := Task;
    SetLength(FQueue, Length(FQueue) + 1);
    FQueue[High(FQueue)] := Task;
    PumpLocked;
    Result := Task;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04Delegation.RunAgentInternal(
  Node: TPraxoContract04Parent; Model: TPraxoContract04Model;
  const SessionId, Prompt: UTF8String;
  OnInterruptDecision: TPraxoAgentDecisionHook;
  const InterruptOn: TPraxoStringArray): TPraxoAgentResult;
var
  ChildHost: TContract04ChildHost;
  Options: TPraxoCandidateOptions;
  PreviousManager: TPraxoContract04Delegation;
  PreviousNode: TPraxoContract04Parent;
begin
  if not HasNode(Node) then
    PraxoContract04DelegationReject('parent-denied', 'childRuns');
  if Model = nil then
    raise EPraxoAgent.CreateCode('AGENT_MODEL_REQUIRED', 'model required');
  ChildHost := TContract04ChildHost.Create;
  ChildHost.Manager := Self;
  ChildHost.Node := Node;
  ChildHost.BaseHost := FBaseHost;
  ChildHost.Model := Model;
  ChildHost.SessionId := SessionId;
  Options := PraxoCandidateOptionsNew;
  Options.MaxSteps := 8;
  Options.HasToolScope := True;
  Options.AllowedTools := CopyNames(Node.ToolNamesValue);
  Options.AllowAllRegisteredTools := False;
  Options.RequireToolScope := False;
  Options.RequirePolicy := True;
  Options.AllowWithoutPolicy := False;
  Options.Policy := nil;
  Options.Authorize := @DelegationAuthorizeBridge;
  Options.Cancelled := @ChildHost.CancelledHook;
  Options.InterruptOn := CopyNames(InterruptOn);
  Options.OnInterruptDecision := OnInterruptDecision;
  Options.SessionId := SessionId;
  PreviousManager := ActiveDelegation;
  PreviousNode := ActiveDelegationNode;
  ActiveDelegation := Self;
  ActiveDelegationNode := Node;
  try
    try
      Result := PraxoCandidateRun(ChildHost, Prompt, Options);
    finally
      ActiveDelegation := PreviousManager;
      ActiveDelegationNode := PreviousNode;
    end;
  finally
    ChildHost.Free;
  end;
end;

function TPraxoContract04Delegation.RunAgent(Node: TPraxoContract04Parent;
  Model: TPraxoContract04Model; const SessionId, Prompt: UTF8String;
  OnInterruptDecision: TPraxoAgentDecisionHook;
  const InterruptOn: TPraxoStringArray): TPraxoAgentResult;
begin
  Result := RunAgentInternal(Node, Model, SessionId, Prompt,
    OnInterruptDecision, InterruptOn);
end;

initialization
  IsMultiThread := True;
end.
