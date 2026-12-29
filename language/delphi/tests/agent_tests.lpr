program agent_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, Classes, SyncObjs, fpjson, praxo, praxo_agent, praxo_execution;

type
  TTestHost = class(TPraxoAgentHost)
    Script, Tools, Events: TJSONArray;
    Next, Invocations: Integer;
    FailModel, FailTool, FailEvent: Boolean;
    constructor Create;
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

  TCorrelationHost = class(TPraxoAgentHost)
  public
    Step: Integer;
    RunChild, ChildFails, FailModel, InjectToolCall: Boolean;
    ModelCorrelation, ToolCorrelation: TPraxoExecutionCorrelation;
    ChildCorrelation, ChildAfterError, AfterChildCorrelation: TPraxoExecutionCorrelation;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

  TCorrelationBarrier = class
  public
    Lock: TCriticalSection;
    Entered: Integer;
    constructor Create;
    destructor Destroy; override;
    procedure Arrive;
  end;

  TConcurrentCorrelationHost = class(TPraxoAgentHost)
  public
    Barrier: TCorrelationBarrier;
    Seen: TPraxoExecutionCorrelation;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

  TCorrelationWorker = class(TThread)
  public
    Barrier: TCorrelationBarrier;
    SessionId: UTF8String;
    Seen: TPraxoExecutionCorrelation;
    Completed: Boolean;
    procedure Execute; override;
  end;

var
  PolicyCorrelation: TPraxoExecutionCorrelation;
  PolicyCalls: Integer;

constructor TTestHost.Create;
begin
  inherited Create;
  Events := TJSONArray.Create;
end;

destructor TTestHost.Destroy;
begin
  Events.Free;
  inherited Destroy;
end;

function TTestHost.Generate(Messages: TJSONArray): TJSONObject;
begin
  if FailModel then raise Exception.Create('model failure');
  if Next >= Script.Count then raise Exception.Create('script exhausted');
  if (Next > 0) and (Messages.Count < 3) then raise Exception.Create('missing history');
  if (Next > 0) and ((TJSONObject(Messages.Items[1]).Get('role', '') <> 'assistant') or
    (TJSONObject(Messages.Items[2]).Get('role', '') <> 'tool') or
    (TJSONObject(Messages.Items[2]).Get('toolId', '') <> 'c1') or
    (TJSONObject(Messages.Items[2]).Get('content', '') = '')) then
    raise Exception.Create('invalid tool history');
  Result := TJSONObject(Script.Items[Next].Clone);
  Inc(Next);
end;

function TTestHost.Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
var I: Integer;
begin
  if FailTool then raise Exception.Create('tool failure');
  if Tools <> nil then
    for I := 0 to Tools.Count - 1 do
      if TJSONObject(Tools.Items[I]).Get('name', '') = Name then
      begin
        Inc(Invocations);
        Exit(Arguments.Clone);
      end;
  raise Exception.Create('unknown tool');
end;

procedure TTestHost.Emit(const EventType: UTF8String);
begin
  Events.Add(EventType);
  if FailEvent and (EventType = 'tool.call') then raise Exception.Create('event failure');
end;

procedure Check(Condition: Boolean; const Detail: UTF8String);
begin
  if not Condition then raise Exception.Create(Detail);
end;

function CorrelationEquals(const Left, Right: TPraxoExecutionCorrelation): Boolean;
begin
  Result := (Left.RunId = Right.RunId) and
    (Left.RootRunId = Right.RootRunId) and
    (Left.ParentRunId = Right.ParentRunId) and
    (Left.SessionId = Right.SessionId);
end;

function RecordCorrelationPolicy(const Kind: UTF8String): Boolean;
begin
  Inc(PolicyCalls);
  PolicyCorrelation := PraxoExecutionCorrelationCurrent;
  Result := True;
end;

function TCorrelationHost.Generate(Messages: TJSONArray): TJSONObject;
var
  ChildHost: TCorrelationHost;
  ChildOptions: TPraxoAgentOptions;
  ChildResult: TPraxoAgentResult;
  Calls: TJSONArray;
  Call: TJSONObject;
begin
  ModelCorrelation := PraxoExecutionCorrelationCurrent;
  if RunChild then
  begin
    RunChild := False;
    ChildHost := TCorrelationHost.Create;
    try
      ChildHost.FailModel := ChildFails;
      ChildOptions := PraxoAgentOptionsNew;
      ChildOptions.SessionId := 'child-session';
      if ChildFails then
      begin
        try
          ChildResult := PraxoRunAgentSession(ChildHost, nil, 'child', ChildOptions);
          if ChildResult.Messages <> nil then ChildResult.Messages.Free;
        except
          on E: Exception do ;
        end;
        ChildAfterError := PraxoExecutionCorrelationCurrent;
      end
      else
      begin
        ChildResult := PraxoRunAgentSession(ChildHost, nil, 'child', ChildOptions);
        if ChildResult.Messages <> nil then ChildResult.Messages.Free;
        ChildCorrelation := ChildHost.ModelCorrelation;
      end;
      AfterChildCorrelation := PraxoExecutionCorrelationCurrent;
    finally
      ChildHost.Free;
    end;
  end;
  if FailModel then raise Exception.Create('correlation model failure');
  Inc(Step);
  Result := TJSONObject.Create;
  if InjectToolCall and (Step = 1) then
  begin
    Result.Add('content', '');
    Calls := TJSONArray.Create;
    Call := TJSONObject.Create;
    Call.Add('id', 'c1');
    Call.Add('name', 'echo');
    Call.Add('arguments', TJSONObject.Create);
    Calls.Add(Call);
    Result.Add('toolCalls', Calls);
  end
  else
    Result.Add('content', 'done');
end;

function TCorrelationHost.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
begin
  ToolCorrelation := PraxoExecutionCorrelationCurrent;
  Result := Arguments.Clone;
end;

procedure TCorrelationHost.Emit(const EventType: UTF8String);
begin
end;

constructor TCorrelationBarrier.Create;
begin
  inherited Create;
  Lock := TCriticalSection.Create;
  Entered := 0;
end;

destructor TCorrelationBarrier.Destroy;
begin
  Lock.Free;
  inherited Destroy;
end;

procedure TCorrelationBarrier.Arrive;
begin
  Lock.Enter;
  try
    Inc(Entered);
  finally
    Lock.Leave;
  end;
  while True do
  begin
    Lock.Enter;
    try
      if Entered >= 2 then
        Exit;
    finally
      Lock.Leave;
    end;
    Sleep(1);
  end;
end;

function TConcurrentCorrelationHost.Generate(
  Messages: TJSONArray): TJSONObject;
begin
  Seen := PraxoExecutionCorrelationCurrent;
  Barrier.Arrive;
  Sleep(5);
  Result := TJSONObject.Create;
  Result.Add('content', 'done');
end;

function TConcurrentCorrelationHost.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
begin
  Result := Arguments.Clone;
end;

procedure TConcurrentCorrelationHost.Emit(const EventType: UTF8String);
begin
end;

procedure TCorrelationWorker.Execute;
var
  Host: TConcurrentCorrelationHost;
  Options: TPraxoAgentOptions;
  R: TPraxoAgentResult;
begin
  Completed := False;
  Host := TConcurrentCorrelationHost.Create;
  Host.Barrier := Barrier;
  try
    Options := PraxoAgentOptionsNew;
    Options.SessionId := SessionId;
    R := PraxoRunAgentSession(Host, nil, 'go', Options);
    if R.Messages <> nil then R.Messages.Free;
    Seen := Host.Seen;
    Completed := True;
  except
    on E: Exception do
      Completed := False;
  end;
  Host.Free;
end;

procedure TestCorrelationVisibility;
var
  Host: TCorrelationHost;
  Options: TPraxoAgentOptions;
  R: TPraxoAgentResult;
  Seen: TPraxoExecutionCorrelation;
begin
  Check(PraxoExecutionCorrelationCurrent.RunId = '',
    'correlation absent before run');
  PolicyCalls := 0;
  Host := TCorrelationHost.Create;
  try
    Host.InjectToolCall := True;
    Host.Step := 0;
    Options := PraxoAgentOptionsNew;
    Options.SessionId := 'corr-session';
    Options.Policy := @RecordCorrelationPolicy;
    R := PraxoRunAgentSession(Host, nil, 'go', Options);
    try
      Check(R.Output = 'done', 'correlation output ' + R.Output);
    finally
      if R.Messages <> nil then R.Messages.Free;
    end;
    Check(PraxoExecutionCorrelationCurrent.RunId = '',
      'correlation absent after run');
    Seen := Host.ModelCorrelation;
    Check((Seen.RunId <> '') and (Seen.RootRunId = Seen.RunId) and
      (Seen.ParentRunId = '') and (Seen.SessionId = 'corr-session'),
      'correlation model fields');
    Check((PolicyCalls > 0) and CorrelationEquals(PolicyCorrelation, Seen),
      'correlation policy visibility');
    Check(CorrelationEquals(Host.ToolCorrelation, Seen),
      'correlation tool visibility');
  finally
    Host.Free;
  end;
  Writeln('agent correlation visibility passed');
end;

procedure TestCorrelationNestedAndErrors;
var
  Host: TCorrelationHost;
  Options: TPraxoAgentOptions;
  R: TPraxoAgentResult;
  ParentSeen, ChildSeen: TPraxoExecutionCorrelation;
  Failed: Boolean;
begin
  Host := TCorrelationHost.Create;
  try
    Host.RunChild := True;
    Options := PraxoAgentOptionsNew;
    Options.SessionId := 'parent-session';
    R := PraxoRunAgentSession(Host, nil, 'parent', Options);
    if R.Messages <> nil then R.Messages.Free;
    Check(PraxoExecutionCorrelationCurrent.RunId = '',
      'nested correlation absent after run');
    ParentSeen := Host.ModelCorrelation;
    ChildSeen := Host.ChildCorrelation;
    Check((ParentSeen.RunId <> '') and (ParentSeen.ParentRunId = '') and
      (ParentSeen.RootRunId = ParentSeen.RunId) and
      (ParentSeen.SessionId = 'parent-session'),
      'nested parent correlation');
    Check((ChildSeen.RunId <> '') and (ChildSeen.RunId <> ParentSeen.RunId) and
      (ChildSeen.RootRunId = ParentSeen.RunId) and
      (ChildSeen.ParentRunId = ParentSeen.RunId) and
      (ChildSeen.SessionId = 'child-session'),
      'nested child correlation linkage');
    Check(CorrelationEquals(Host.AfterChildCorrelation, ParentSeen),
      'nested parent correlation restored');

    Host.RunChild := True;
    Host.ChildFails := True;
    R := PraxoRunAgentSession(Host, nil, 'parent-error-child', Options);
    if R.Messages <> nil then R.Messages.Free;
    Check(PraxoExecutionCorrelationCurrent.RunId = '',
      'nested error correlation absent after run');
    Check(CorrelationEquals(Host.ChildAfterError, Host.ModelCorrelation) and
      (Host.ModelCorrelation.RunId <> ''),
      'nested child error restores parent correlation');
  finally
    Host.Free;
  end;

  Host := TCorrelationHost.Create;
  try
    Host.FailModel := True;
    Options := PraxoAgentOptionsNew;
    Options.SessionId := 'failure-session';
    Failed := False;
    try
      R := PraxoRunAgentSession(Host, nil, 'go', Options);
      if R.Messages <> nil then R.Messages.Free;
    except
      on E: Exception do
        Failed := True;
    end;
    Check(Failed and (PraxoExecutionCorrelationCurrent.RunId = ''),
      'correlation restored after error');
  finally
    Host.Free;
  end;
  Writeln('agent correlation nested/error passed');
end;

procedure TestCorrelationConcurrency;
var
  Barrier: TCorrelationBarrier;
  First, Second: TCorrelationWorker;
begin
  Barrier := TCorrelationBarrier.Create;
  First := TCorrelationWorker.Create(True);
  Second := TCorrelationWorker.Create(True);
  try
    First.Barrier := Barrier;
    First.SessionId := 'thread-a';
    Second.Barrier := Barrier;
    Second.SessionId := 'thread-b';
    First.Start;
    Second.Start;
    First.WaitFor;
    Second.WaitFor;
    Check(First.Completed and Second.Completed,
      'concurrent correlations completed');
    Check((First.Seen.RunId <> '') and (Second.Seen.RunId <> '') and
      (First.Seen.RunId <> Second.Seen.RunId),
      'concurrent correlation distinct run ids');
    Check((First.Seen.SessionId = 'thread-a') and
      (Second.Seen.SessionId = 'thread-b') and
      (First.Seen.ParentRunId = '') and (Second.Seen.ParentRunId = ''),
      'concurrent correlation sessions isolated');
    Check(PraxoExecutionCorrelationCurrent.RunId = '',
      'concurrent correlation absent on main thread');
  finally
    First.Free;
    Second.Free;
    Barrier.Free;
  end;
  Writeln('agent correlation concurrency passed');
end;

function ReadText(const Path: UTF8String): UTF8String;
var S: TFileStream;
begin
  S := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, S.Size);
    if S.Size > 0 then S.ReadBuffer(Result[1], S.Size);
  finally
    S.Free;
  end;
end;

procedure TestVectors(const Root: UTF8String);
var
  Data: TJSONData;
  Vectors: TJSONArray;
  Vector, Input, Expected: TJSONObject;
  Host: TTestHost;
  R: TPraxoAgentResult;
  I: Integer;
  Code: UTF8String;
begin
  Data := PraxoParseJSON(ReadText(Root + '/vectors/agent-loop.json'));
  try
    Vectors := TJSONArray(TJSONObject(Data).Find('vectors'));
    Check(Vectors.Count > 0, 'empty vectors');
    for I := 0 to Vectors.Count - 1 do
    begin
      Vector := TJSONObject(Vectors.Items[I]);
      Input := TJSONObject(Vector.Find('input'));
      Expected := TJSONObject(Vector.Find('expect'));
      Host := TTestHost.Create;
      try
        Host.Script := TJSONArray(Input.Find('script'));
        Host.Tools := TJSONArray(Input.Find('tools'));
        Code := '';
        try
          R := PraxoRunAgent(Host, Input.Get('prompt', ''), Input.Get('maxSteps', 0), Input.Get('maxTokens', Int64(0)));
          Check(not Expected.Get('error', False), 'unexpected success');
          Check(R.Output = Expected.Get('output', ''), 'output');
          Check(R.Steps = Expected.Get('steps', 0), 'steps');
        except
          on E: EPraxoAgent do Code := E.Code;
        end;
        Check(Code = Expected.Get('errorCode', ''), Vector.Get('id', '') + ': error code ' + Code);
        Check(Host.Invocations = Expected.Get('toolInvocations', 0), 'invocations');
        Check(PraxoJSONEqual(Host.Events, Expected.Find('events')), 'events');
      finally
        Host.Free;
      end;
    end;
  finally
    Data.Free;
  end;
  Writeln('agent loop vectors passed');
end;

procedure TestFailure(const ScriptText, ExpectedMessage, ExpectedEvents: UTF8String; ModelFail, ToolFail, EventFail: Boolean);
var Host: TTestHost; Script, Expected: TJSONData; MessageText: UTF8String;
begin
  Script := PraxoParseJSON(ScriptText);
  Expected := PraxoParseJSON(ExpectedEvents);
  Host := TTestHost.Create;
  try
    Host.Script := TJSONArray(Script);
    Host.FailModel := ModelFail;
    Host.FailTool := ToolFail;
    Host.FailEvent := EventFail;
    MessageText := '';
    try
      PraxoRunAgent(Host, 'test', 2, 0);
    except
      on E: Exception do MessageText := E.Message;
    end;
    Check(MessageText = ExpectedMessage, 'failure propagation: ' + MessageText);
    Check(PraxoJSONEqual(Host.Events, Expected), 'failure events');
    Check(Host.Invocations = 0, 'unexpected invocation');
  finally
    Host.Free;
    Expected.Free;
    Script.Free;
  end;
end;

function AllowAllPolicy(const Kind: UTF8String): Boolean;
begin
  Result := True;
end;

procedure TestSafeDefaults;
var
  Host: TTestHost;
  Script: TJSONData;
  Allowed: TPraxoAgentStringArray;
  Code: UTF8String;
  R: TPraxoAgentResult;
begin
  Script := PraxoParseJSON('[{"content":"ok","inputTokens":0,"outputTokens":0}]');
  try
    Host := TTestHost.Create;
    try
      Host.Script := TJSONArray(Script);

      Host.Next := 0;
      Code := '';
      try
        PraxoRunAgent(Host, 'test', 1, 0, True, nil);
      except
        on E: EPraxoAgent do Code := E.Code;
      end;
      Check(Code = 'AGENT_INVALID_OPTIONS', 'require policy: ' + Code);

      Host.Next := 0;
      R := PraxoRunAgent(Host, 'test', 1, 0, True, @AllowAllPolicy);
      Check(R.Output = 'ok', 'require policy accepted');

      Host.Next := 0;
      Code := '';
      try
        PraxoRunAgent(Host, 'test', 1, 0, False, nil, True, nil);
      except
        on E: EPraxoAgent do Code := E.Code;
      end;
      Check(Code = 'AGENT_INVALID_OPTIONS', 'require tool scope: ' + Code);

      Host.Next := 0;
      SetLength(Allowed, 1);
      Allowed[0] := 'echo';
      R := PraxoRunAgent(Host, 'test', 1, 0, False, nil, True, Allowed);
      Check(R.Output = 'ok', 'require tool scope accepted');

      Host.Next := 0;
      R := PraxoRunAgent(Host, 'test', 1, 0);
      Check(R.Output = 'ok', 'safe defaults preserve behavior');
    finally
      Host.Free;
    end;
  finally
    Script.Free;
  end;
  Writeln('agent safe defaults passed');
end;

procedure TestToolSpec;
var
  Parameters: TJSONData;
  Spec, Plain: TJSONObject;
  Schema, Risk: TJSONData;
begin
  Parameters := PraxoParseJSON('{"type":"object","required":["value"]}');
  try
    Spec := PraxoAgentToolSpec('custom', 'Custom', Parameters, 'read');
    try
      Check(Spec.Get('name', '') = 'custom', 'tool spec name');
      Check(Spec.Get('description', '') = 'Custom', 'tool spec description');
      Check(Spec.Get('risk', '') = 'read', 'tool spec risk');
      Schema := Spec.Find('parameters');
      Check((Schema <> nil) and (Schema.JSONType = jtObject) and
        (TJSONObject(Schema).Find('required') <> nil), 'tool spec parameters');
    finally
      Spec.Free;
    end;
    Plain := PraxoAgentToolSpec('plain', 'Plain');
    try
      Schema := Plain.Find('parameters');
      Risk := Plain.Find('risk');
      Check((Schema <> nil) and (Schema.JSONType = jtObject) and
        (TJSONObject(Schema).Get('type', '') = 'object'), 'tool spec defaults');
      Check(Risk = nil, 'tool spec default risk');
    finally
      Plain.Free;
    end;
  finally
    Parameters.Free;
  end;
end;

begin
  TestVectors(ParamStr(1));
  TestFailure('[]', 'model failure', '["run.started","run.failed"]', True, False, False);
  TestFailure('[]', 'script exhausted', '["run.started","run.failed"]', False, False, False);
  TestFailure('[{"content":"","toolCalls":[{"id":"1","name":"x","arguments":{}}]}]', 'tool failure', '["run.started","tool.call","run.failed"]', False, True, False);
  TestFailure('[{"content":"","toolCalls":[{"id":"1","name":"x","arguments":{}}]}]', 'unknown tool', '["run.started","tool.call","run.failed"]', False, False, False);
  TestFailure('[{"content":"","toolCalls":[{"id":"1","name":"x","arguments":{}}]}]', 'event failure', '["run.started","tool.call","run.failed"]', False, False, True);
  TestFailure('[{"content":"x","outputTokens":-1}]', 'Invalid token count: outputTokens', '["run.started","run.failed"]', False, False, False);
  TestFailure('[{"content":"","toolCalls":{}}]', 'toolCalls must be an array', '["run.started","run.failed"]', False, False, False);
  TestSafeDefaults;
  TestToolSpec;
  TestCorrelationVisibility;
  TestCorrelationNestedAndErrors;
  TestCorrelationConcurrency;
  Writeln('agent error tests passed');
end.
