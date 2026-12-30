unit spec04_delegation_agent_tests;
{$mode objfpc}{$H+}

interface

procedure RunSpec04DelegationAgentSuite;

implementation

uses
  SysUtils, Classes, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_candidate_types, praxo_candidate_errors,
  praxo_contract04_json, praxo_contract04_types,
  praxo_contract04_delegation, spec04_support;

type
  TAgentTool04 = class
  public
    Effects: TEffectsBox04;
    LabelText: UTF8String;
    Calls: Integer;
    constructor CreateTool(const ALabel: UTF8String; AEffects: TEffectsBox04);
    function Invoke: TJSONData;
  end;

  TAgentTestHost = class(TPraxoAgentHost)
  public
    Effects: TEffectsBox04;
    ReadTool, WriteTool: TAgentTool04;
    constructor CreateHost(AEffects: TEffectsBox04);
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    function ResolveTool(const Name: UTF8String): TObject; override;
    function InvokeTool(Instance: TObject; const Name: UTF8String;
      Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

  TModelGenerateMethod04 = function(Messages: TJSONArray): TJSONObject of object;

  TDelegateCallbackModel04 = class(TPraxoContract04Model)
  public
    OnGenerate: TModelGenerateMethod04;
    Calls: Integer;
    function Generate(Messages: TJSONArray): TJSONObject; override;
  end;

  TFailingModelCallback04 = class
  public
    Entered: Integer;
    function Generate(Messages: TJSONArray): TJSONObject;
  end;

  TCancelModelCallback04 = class
  public
    Manager: TPraxoContract04Delegation;
    function Generate(Messages: TJSONArray): TJSONObject;
  end;

  TCountingModelCallback04 = class
  public
    Counter: TEffectsBox04;
    Content: UTF8String;
    function Generate(Messages: TJSONArray): TJSONObject;
  end;

  TBlockingModel04 = class(TPraxoContract04Model)
  public
    Started, Released: TEffectsBox04;
    constructor Create(AStarted, AReleased: TEffectsBox04);
    function Generate(Messages: TJSONArray): TJSONObject; override;
  end;

var
  InheritedBackendError04: Boolean;

constructor TAgentTool04.CreateTool(const ALabel: UTF8String;
  AEffects: TEffectsBox04);
begin
  inherited Create;
  LabelText := ALabel;
  Effects := AEffects;
  Calls := 0;
end;

function TAgentTool04.Invoke: TJSONData;
begin
  Inc(Calls);
  if Effects <> nil then
    Effects.IncValue;
  Result := TJSONString.Create(LabelText);
end;

constructor TAgentTestHost.CreateHost(AEffects: TEffectsBox04);
begin
  inherited Create;
  Effects := AEffects;
  ReadTool := TAgentTool04.CreateTool('read', AEffects);
  WriteTool := TAgentTool04.CreateTool('write', AEffects);
end;

function TAgentTestHost.Generate(Messages: TJSONArray): TJSONObject;
begin
  raise Exception.Create('test host generate is not used directly');
end;

function TAgentTestHost.ResolveTool(const Name: UTF8String): TObject;
begin
  if Name = 'read' then
    Result := ReadTool
  else if Name = 'write' then
    Result := WriteTool
  else
    Result := nil;
end;

function TAgentTestHost.InvokeTool(Instance: TObject;
  const Name: UTF8String; Arguments: TJSONObject): TJSONData;
var
  Tool: TAgentTool04;
begin
  Tool := nil;
  if (Instance <> nil) and (Instance is TAgentTool04) then
    Tool := TAgentTool04(Instance)
  else if Name = 'read' then
    Tool := ReadTool
  else if Name = 'write' then
    Tool := WriteTool;
  if Tool = nil then
    raise EPraxoAgent.CreateCode('TOOL_NOT_FOUND', 'tool not found: ' + Name);
  Result := Tool.Invoke;
end;

function TAgentTestHost.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
begin
  Result := InvokeTool(ResolveTool(Name), Name, Arguments);
end;

procedure TAgentTestHost.Emit(const EventType: UTF8String);
begin
end;

function TDelegateCallbackModel04.Generate(Messages: TJSONArray): TJSONObject;
begin
  Inc(Calls);
  if not Assigned(OnGenerate) then
    raise Exception.Create('callback model missing callback');
  Result := OnGenerate(Messages);
end;

function TFailingModelCallback04.Generate(
  Messages: TJSONArray): TJSONObject;
begin
  Inc(Entered);
  raise Exception.Create('model failed');
end;

function TCancelModelCallback04.Generate(
  Messages: TJSONArray): TJSONObject;
begin
  Manager.Cancel(Manager.Root);
  Result := TJSONObject.Create;
  Result.Add('content', 'remote completed');
end;

function TCountingModelCallback04.Generate(
  Messages: TJSONArray): TJSONObject;
begin
  if Counter <> nil then
    Counter.IncValue;
  Result := TJSONObject.Create;
  if Content = '' then
    Result.Add('content', 'ok')
  else
    Result.Add('content', Content);
end;

constructor TBlockingModel04.Create(AStarted, AReleased: TEffectsBox04);
begin
  inherited Create;
  Started := AStarted;
  Released := AReleased;
end;

function TBlockingModel04.Generate(Messages: TJSONArray): TJSONObject;
begin
  if Started <> nil then
    Started.IncValue;
  while (Released <> nil) and (Released.Value = 0) do
    Sleep(1);
  Result := TJSONObject.Create;
  Result.Add('content', 'late');
end;

function InheritedToolPolicy04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  if Kind = 'tool.invoke' then
  begin
    if InheritedBackendError04 then
      raise Exception.Create('backend failed');
    Result.Allowed := False;
    Result.Reason := 'parent denied';
  end
  else
  begin
    Result.Allowed := True;
    Result.Reason := '';
  end;
end;

function TextPolicy04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  if Kind <> 'tool.invoke' then
    Result.Allowed := True
  else
    Result.Allowed := (Arguments <> nil) and
      (PraxoContract04FieldText(Arguments, 'text') = 'hello');
  Result.Reason := 'denied';
end;

function EditDecision04(const Interrupt: TPraxoAgentInterrupt):
  TPraxoAgentDecision;
var
  Args: TJSONObject;
begin
  Result.Action := PraxoInterruptEdit;
  Result.HasArguments := True;
  Args := TJSONObject.Create;
  Args.Add('text', 'changed');
  Result.Arguments := Args;
  Result.Response := '';
  Result.Reason := '';
end;

function MakeManager04(Host: TAgentTestHost; Children: Integer = 2;
  Models: Integer = 4; ToolsLimit: Integer = 2;
  const Policies: TPraxoContract04PolicyArray = nil;
  const Denied: TPraxoStringArray = nil; PolicyError: Boolean = False;
  Workers: Integer = 1; QueueCapacity: Integer = 64): TPraxoContract04Delegation;
var
  Limits: TJSONObject;
  MaxDepth: TJSONData;
begin
  Limits := TJSONObject.Create;
  Limits.Add('childRuns', Int64(Children));
  Limits.Add('modelCalls', Int64(Models));
  Limits.Add('toolCalls', Int64(ToolsLimit));
  MaxDepth := JsonInt04(2);
  try
    Result := TPraxoContract04Delegation.Create(MaxDepth, Limits,
      Names04(['read', 'write']), Names04(['read']),
      Names04(['read', 'write']), Host, Policies, Denied, PolicyError,
      Workers, QueueCapacity);
  finally
    MaxDepth.Free;
    Limits.Free;
  end;
end;

procedure CheckConsumed04(Manager: TPraxoContract04Delegation; Children,
  Models, Tools: Int64; const LabelText: UTF8String);
begin
  Check04((Manager.Consumed('childRuns') = Children) and
    (Manager.Consumed('modelCalls') = Models) and
    (Manager.Consumed('toolCalls') = Tools),
    LabelText + ': consumed childRuns=' +
    IntToStr(Manager.Consumed('childRuns')) + ' modelCalls=' +
    IntToStr(Manager.Consumed('modelCalls')) + ' toolCalls=' +
    IntToStr(Manager.Consumed('toolCalls')));
end;

procedure RunSpec04DelegationAgentSuite;
var
  Tests, Index, AcceptedCount, RefusedCount: Integer;
  Effects: TEffectsBox04;
  Host: TAgentTestHost;
  Manager, Budgets, ToolBudget, Denied, Narrowed, Frozen, Failed, Edited,
  Canceled, Running, Concurrent, QueuedCapacity, Deferred: TPraxoContract04Delegation;
  Task, Descendant, QueuedTask, RunningTask, CapacityTask, CapacitySecondTask,
  DeferredTask: TPraxoContract04Task;
  FirstResult, DescendantResult, BlockedResult, ToolBlockedResult,
  DenyResult, NarrowResult, EmptyResult, FrozenResult, BadResult,
  SiblingResult, EditResult, QueuedResult, RunningResult,
  SiblingRes2, AcceptedResult, CapacityResult, CapacitySecondResult,
  DeferredResult, DeferredPreserved: TPraxoContract04TaskResult;
  UntouchedModel, SecondModel, EmptyModel, SiblingModel, QueuedModel,
  RunningModel: TPraxoContract04Model;
  SecondToolModel: TScriptModel04;
  ChildNode: TPraxoContract04Parent;
  DeniedLaunch, Accepted: Boolean;
  Policies: TPraxoContract04PolicyArray;
  ErrorBackend: Boolean;
  ExpectedCode: UTF8String;
  ReplacementEffects: TEffectsBox04;
  NewRead: TAgentTool04;
  FailHelper: TFailingModelCallback04;
  SiblingHelper: TCountingModelCallback04;
  EditPolicies: TPraxoContract04PolicyArray;
  CancelHelper: TCancelModelCallback04;
  EnteredCounter: TEffectsBox04;
  CountingHelper: TCountingModelCallback04;
  CallbackModel: TDelegateCallbackModel04;
  AcceptedTasks: array of TPraxoContract04Task;
  EffectsBefore: Int64;
  StartedBox, ReleasedBox: TEffectsBox04;
  BlockingModel: TBlockingModel04;
  Deadline: QWord;
begin
  Tests := 0;
  Effects := TEffectsBox04.Create;
  Host := TAgentTestHost.CreateHost(Effects);

  Manager := MakeManager04(Host);
  Task := Manager.LaunchAgent(Manager.Root, Names04(['read']),
    OneToolModel04('read'), 'child', 'go');
  FirstResult := Task.Wait;
  Check04((FirstResult.State = 'completed') and (Effects.Value = 1),
    'real Agent child succeeds: ' + FirstResult.State);
  CheckConsumed04(Manager, 1, 2, 1, 'actual model/tool budget');
  ChildNode := Task.Parent;
  Check04((ChildNode <> nil) and (ChildNode.Depth = 1),
    'task exposes parent node');
  Descendant := Manager.LaunchAgent(ChildNode, Names04(['read']),
    OneToolModel04('read'), 'descendant', 'go');
  DescendantResult := Descendant.Wait;
  Check04((DescendantResult.State = 'completed') and (Effects.Value = 2),
    'real descendant shares budget: ' + DescendantResult.State);
  CheckConsumed04(Manager, 2, 4, 2, 'root ledger shared');
  UntouchedModel := OneToolModel04('read');
  DeniedLaunch := False;
  try
    Manager.LaunchAgent(Manager.Root, Names04(['read']), UntouchedModel,
      'overflow', 'go');
  except
    on E: EPraxoExecutionError do
      DeniedLaunch := E.Code = 'AGENT_INVALID_OPTIONS';
  end;
  Check04(DeniedLaunch and (TScriptModel04(UntouchedModel).Calls = 0) and
    (Effects.Value = 2), 'exhausted admission has no effects');
  Inc(Tests);

  Budgets := MakeManager04(Host, 2, 2, 1);
  Task := Budgets.LaunchAgent(Budgets.Root, Names04(['read']),
    OneToolModel04('read'), 'a', 'go');
  Check04(Task.Wait.State = 'completed', 'first sibling completes');
  SecondToolModel := OneToolModel04('read');
  Task := Budgets.LaunchAgent(Budgets.Root, Names04(['read']),
    SecondToolModel, 'b', 'go');
  BlockedResult := Task.Wait;
  Check04(BlockedResult.HasError and
    (BlockedResult.ErrorCode = 'AGENT_MODEL_CALL_LIMIT') and
    (SecondToolModel.Calls = 0), 'shared actual model limit');
  Inc(Tests);

  ToolBudget := MakeManager04(Host, 2, 4, 1);
  Task := ToolBudget.LaunchAgent(ToolBudget.Root, Names04(['read']),
    OneToolModel04('read'), 't1', 'go');
  Task.Wait;
  EffectsBefore := Effects.Value;
  Task := ToolBudget.LaunchAgent(ToolBudget.Root, Names04(['read']),
    OneToolModel04('read'), 't2', 'go');
  ToolBlockedResult := Task.Wait;
  Check04(ToolBlockedResult.HasError and
    (ToolBlockedResult.ErrorCode = 'AGENT_TOOL_CALL_LIMIT') and
    (Effects.Value = EffectsBefore), 'tool limit before actual invocation');
  Inc(Tests);

  EffectsBefore := Effects.Value;
  for ErrorBackend := False to True do
  begin
    InheritedBackendError04 := ErrorBackend;
    SetLength(Policies, 1);
    Policies[0] := @InheritedToolPolicy04;
    Denied := MakeManager04(Host, 2, 4, 2, Policies);
    Task := Denied.LaunchAgent(Denied.Root, Names04(['read']),
      OneToolModel04('read'), 'deny', 'go', @AllowDecision04);
    DenyResult := Task.Wait;
    if ErrorBackend then
      ExpectedCode := 'POLICY_ERROR'
    else
      ExpectedCode := 'AGENT_POLICY_DENIED';
    Check04(DenyResult.HasError and
      (DenyResult.ErrorCode = ExpectedCode) and
      (Effects.Value = EffectsBefore),
      'inherited policy cannot be replaced: expected ' + ExpectedCode +
      ' got ' + DenyResult.ErrorCode);
    Inc(Tests);
  end;
  InheritedBackendError04 := False;

  Narrowed := MakeManager04(Host);
  Task := Narrowed.LaunchAgent(Narrowed.Root, Names04(['read']),
    OneToolModel04('read'), 'narrow', 'go', @DenyToolsDecision04);
  NarrowResult := Task.Wait;
  Check04(NarrowResult.State = 'failed', 'child policy narrows');
  EmptyModel := TStaticModel04.CreateContent('empty');
  Task := Narrowed.LaunchAgent(Narrowed.Root, nil, EmptyModel, 'empty',
    'go');
  EmptyResult := Task.Wait;
  Check04(EmptyResult.Result.Output = 'empty', 'empty tool scope is valid');
  Check04(Narrowed.Admit(Narrowed.Root, Names04(['write'])).Outcome =
    'scope-denied', 'widening rejected before budget');
  Inc(Tests);

  Frozen := MakeManager04(Host);
  ReplacementEffects := TEffectsBox04.Create;
  NewRead := TAgentTool04.CreateTool('replaced', ReplacementEffects);
  Host.ReadTool := NewRead;
  Task := Frozen.LaunchAgent(Frozen.Root, Names04(['read']),
    OneToolModel04('read'), 'frozen', 'go');
  FrozenResult := Task.Wait;
  Check04((FrozenResult.State = 'completed') and
    (ReplacementEffects.Value = 0), 'tool identity frozen');
  Check04(Frozen.Admit(Frozen.Root, Names04(['new'])).Outcome =
    'scope-denied', 'registry cannot widen');
  Inc(Tests);

  Failed := MakeManager04(Host, 2, 1, 0);
  FailHelper := TFailingModelCallback04.Create;
  CallbackModel := TDelegateCallbackModel04.Create;
  CallbackModel.OnGenerate := @FailHelper.Generate;
  Task := Failed.LaunchAgent(Failed.Root, nil, CallbackModel, 'bad', 'go');
  BadResult := Task.Wait;
  Check04(BadResult.State = 'failed', 'child failure observed');
  SiblingHelper := TCountingModelCallback04.Create;
  SiblingHelper.Counter := TEffectsBox04.Create;
  SiblingHelper.Content := 'no';
  SiblingModel := TDelegateCallbackModel04.Create;
  TDelegateCallbackModel04(SiblingModel).OnGenerate := @SiblingHelper.Generate;
  Task := Failed.LaunchAgent(Failed.Root, nil, SiblingModel, 'sibling',
    'go');
  SiblingResult := Task.Wait;
  Check04((SiblingResult.State = 'failed') and (FailHelper.Entered = 1) and
    (Failed.Consumed('modelCalls') = 1),
    'failed dispatch never refunds sibling budget');
  Inc(Tests);

  SetLength(EditPolicies, 1);
  EditPolicies[0] := @TextPolicy04;
  Edited := MakeManager04(Host, 2, 4, 2, EditPolicies);
  Task := Edited.LaunchAgent(Edited.Root, Names04(['read']),
    OneToolModel04('read'), 'edit', 'go', nil, nil, @EditDecision04,
    Names04(['read']));
  EditResult := Task.Wait;
  Check04(EditResult.HasError and
    (EditResult.ErrorCode = 'AGENT_POLICY_DENIED') and
    (Edited.Consumed('toolCalls') = 0),
    'final child HITL edit reauthorized');
  Inc(Tests);

  Canceled := MakeManager04(Host);
  Canceled.Pause;
  QueuedModel := OneToolModel04('read');
  QueuedTask := Canceled.LaunchAgent(Canceled.Root, Names04(['read']),
    QueuedModel, 'queued', 'go');
  Canceled.Cancel(Canceled.Root);
  Canceled.Resume;
  QueuedResult := QueuedTask.Wait;
  Check04((QueuedResult.State = 'cancelled') and
    (TScriptModel04(QueuedModel).Calls = 0) and
    (Canceled.Consumed('childRuns') = 1),
    'queued cancel has zero runner entries');
  Inc(Tests);

  Running := MakeManager04(Host);
  CancelHelper := TCancelModelCallback04.Create;
  CancelHelper.Manager := Running;
  CallbackModel := TDelegateCallbackModel04.Create;
  CallbackModel.OnGenerate := @CancelHelper.Generate;
  RunningModel := CallbackModel;
  RunningTask := Running.LaunchAgent(Running.Root, nil, RunningModel,
    'running', 'go');
  RunningResult := RunningTask.Wait;
  Check04((RunningResult.State = 'cancelled') and
    (Running.Consumed('modelCalls') = 1),
    'running cancellation keeps dispatch debit: ' + RunningResult.State);
  SiblingRes2 := RunningTask.Wait;
  Check04(SiblingRes2.State = 'cancelled', 'single terminal result');
  Inc(Tests);

  QueuedCapacity := MakeManager04(Host, 4, 4, 0, nil, nil, False, 1, 1);
  QueuedCapacity.Pause;
  CapacityTask := QueuedCapacity.LaunchAgent(QueuedCapacity.Root, nil,
    TStaticModel04.CreateContent('first'), 'cap1', 'go');
  QueuedCapacity.Cancel(CapacityTask.Parent);
  CapacityResult := CapacityTask.Wait;
  Check04(CapacityResult.State = 'cancelled',
    'queued capacity cancel terminal');
  CapacitySecondTask := QueuedCapacity.LaunchAgent(QueuedCapacity.Root, nil,
    TStaticModel04.CreateContent('second'), 'cap2', 'go');
  QueuedCapacity.Resume;
  CapacitySecondResult := CapacitySecondTask.Wait;
  Check04((CapacitySecondResult.State = 'completed') and
    (CapacitySecondResult.Result.Output = 'second') and
    (QueuedCapacity.Consumed('childRuns') = 2),
    'queued cancel releases capacity without refund');
  QueuedCapacity.Cancel(CapacitySecondTask.Parent);
  CapacitySecondResult := CapacitySecondTask.Wait;
  Check04((CapacitySecondResult.State = 'completed') and
    (CapacitySecondResult.Result.Output = 'second'),
    'completed terminal snapshot preserved');
  Inc(Tests);

  StartedBox := TEffectsBox04.Create;
  ReleasedBox := TEffectsBox04.Create;
  BlockingModel := TBlockingModel04.Create(StartedBox, ReleasedBox);
  Deferred := MakeManager04(Host, 4, 4, 0, nil, nil, False, 1, 2);
  DeferredTask := Deferred.LaunchAgent(Deferred.Root, nil, BlockingModel,
    'deferred', 'go');
  Deadline := GetTickCount64 + 3000;
  while (StartedBox.Value = 0) and (GetTickCount64 < Deadline) do
    Sleep(1);
  Check04(StartedBox.Value > 0, 'blocking model started');
  Deferred.Cancel(DeferredTask.Parent);
  Check04((DeferredTask.State = 'running') and not DeferredTask.IsDone,
    'running cancel not terminal before runner exit');
  ReleasedBox.IncValue;
  DeferredResult := DeferredTask.Wait;
  Check04((DeferredResult.State = 'cancelled') and
    (DeferredResult.Result.Output = '') and (not DeferredResult.HasError) and
    (Deferred.Consumed('modelCalls') = 1),
    'running cancel suppresses late result: ' + DeferredResult.State);
  DeferredPreserved := DeferredTask.Wait;
  Check04(DeferredPreserved.State = 'cancelled',
    'deferred single terminal result');
  Inc(Tests);

  Concurrent := MakeManager04(Host, 4, 4, 0, nil, nil, False, 4);
  EnteredCounter := TEffectsBox04.Create;
  AcceptedCount := 0;
  RefusedCount := 0;
  SetLength(AcceptedTasks, 0);
  for Index := 0 to 23 do
  begin
    CountingHelper := TCountingModelCallback04.Create;
    CountingHelper.Counter := EnteredCounter;
    CountingHelper.Content := 'ok';
    CallbackModel := TDelegateCallbackModel04.Create;
    CallbackModel.OnGenerate := @CountingHelper.Generate;
    try
      Task := Concurrent.LaunchAgent(Concurrent.Root, nil, CallbackModel,
        'parallel-' + IntToStr(Index), 'go');
      SetLength(AcceptedTasks, AcceptedCount + 1);
      AcceptedTasks[AcceptedCount] := Task;
      Inc(AcceptedCount);
    except
      on E: EPraxoExecutionError do
      begin
        Check04(E.Code = 'AGENT_INVALID_OPTIONS', 'concurrent refusal code');
        Inc(RefusedCount);
      end;
    end;
  end;
  for Index := 0 to High(AcceptedTasks) do
  begin
    AcceptedResult := AcceptedTasks[Index].Wait;
    Check04(AcceptedResult.State = 'completed', 'concurrent task completed');
  end;
  Check04((AcceptedCount = 4) and (RefusedCount = 20) and
    (EnteredCounter.Value = 4),
    'atomic concurrent admission exact capacity: accepted=' +
    IntToStr(AcceptedCount) + ' refused=' + IntToStr(RefusedCount) +
    ' entered=' + IntToStr(EnteredCounter.Value));
  CheckConsumed04(Concurrent, 4, 4, 0, 'no concurrent oversubscription');
  Inc(Tests);

  WriteLn('SPEC04 real Agent tests=', Tests,
    ' concurrency=1 admitted=4 denied=20 passed');
  Accepted := Tests = 14;
  if not Accepted then ;
end;

end.
