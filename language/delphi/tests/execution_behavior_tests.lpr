program execution_behavior_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo, praxo_agent, praxo_execution, praxo_candidate,
  praxo_candidate_types, praxo_candidate_errors, execution_test_support;

type
  TCorrelationMiddleware = class
  public
    BeforeSeen, ToolSeen, AfterSeen: TPraxoExecutionCorrelation;
    procedure BeforeRun(const RunId, SessionId: UTF8String);
    procedure BeforeTool(Call: TPraxoEffectiveCall);
    function AfterRun(const RunId: UTF8String; Failed: Boolean;
      const FailureCode: UTF8String): UTF8String;
  end;

var
  CandidatePolicySeen: TPraxoExecutionCorrelation;

function CandidateRecordPolicy(const Kind: UTF8String): Boolean;
begin
  CandidatePolicySeen := PraxoExecutionCorrelationCurrent;
  Result := True;
end;

function CandidateCorrelationEquals(const Left,
  Right: TPraxoExecutionCorrelation): Boolean;
begin
  Result := (Left.RunId = Right.RunId) and
    (Left.RootRunId = Right.RootRunId) and
    (Left.ParentRunId = Right.ParentRunId) and
    (Left.SessionId = Right.SessionId);
end;

procedure TCorrelationMiddleware.BeforeRun(const RunId, SessionId: UTF8String);
begin
  BeforeSeen := PraxoExecutionCorrelationCurrent;
end;

procedure TCorrelationMiddleware.BeforeTool(Call: TPraxoEffectiveCall);
begin
  ToolSeen := PraxoExecutionCorrelationCurrent;
end;

function TCorrelationMiddleware.AfterRun(const RunId: UTF8String;
  Failed: Boolean; const FailureCode: UTF8String): UTF8String;
begin
  AfterSeen := PraxoExecutionCorrelationCurrent;
  Result := '';
end;

procedure TestCorrelationMiddleware;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  Middleware: TCorrelationMiddleware;
  Seen: TPraxoExecutionCorrelation;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"c1","name":"echo","arguments":{}}]},{"content":"final"}]');
  Middleware := TCorrelationMiddleware.Create;
  try
    BaseOptions(Options, ['echo']);
    Options.AllowWithoutPolicy := False;
    Options.Policy := @CandidateRecordPolicy;
    Options.SessionId := 'candidate-correlation';
    SetLength(Options.Middleware, 1);
    Options.Middleware[0].BeforeRun := @Middleware.BeforeRun;
    Options.Middleware[0].AfterRun := @Middleware.AfterRun;
    Options.Middleware[0].BeforeTool := @Middleware.BeforeTool;
    Check(RunOptions(Host, Options, Info, R), 'correlation candidate run');
    Check((Info.Code = '') and (R.Output = 'final'),
      'correlation candidate result ' + Info.Code + ' ' + R.Output);
    FreeResult(R);
    Check(PraxoExecutionCorrelationCurrent.RunId = '',
      'candidate correlation absent after run');
    Seen := Host.ModelCorrelation;
    Check((Seen.RunId <> '') and (Seen.RootRunId = Seen.RunId) and
      (Seen.ParentRunId = '') and (Seen.SessionId = 'candidate-correlation'),
      'candidate correlation model fields');
    Check(CandidateCorrelationEquals(CandidatePolicySeen, Seen),
      'candidate correlation policy visibility');
    Check(CandidateCorrelationEquals(Middleware.BeforeSeen, Seen) and
      CandidateCorrelationEquals(Middleware.ToolSeen, Seen) and
      CandidateCorrelationEquals(Middleware.AfterSeen, Seen),
      'candidate correlation middleware visibility');
    Check(CandidateCorrelationEquals(Host.ToolCorrelation, Seen),
      'candidate correlation tool visibility');
    Check(CandidateCorrelationEquals(Host.EventCorrelation, Seen),
      'candidate correlation event visibility');
  finally
    Middleware.Free;
    Host.Free;
  end;

  Host := NewHost('[]');
  try
    BaseOptions(Options, []);
    Check(not RunOptions(Host, Options, Info, R),
      'correlation candidate failure expected');
    FreeResult(R);
    Check(PraxoExecutionCorrelationCurrent.RunId = '',
      'candidate correlation restored after error');
  finally
    Host.Free;
  end;
  Writeln('candidate correlation middleware passed');
end;

procedure TestExec01;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  Calls: TJSONArray;
  Call, Assistant, ToolMessage, Content: TJSONObject;
  Middleware: TPraxoMiddleware;
  Editor: TEditMiddleware;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"id-1","name":"echo","arguments":{"text":"original"}}]},{"content":"final"}]');
  Editor := TEditMiddleware.Create;
  try
    BaseOptions(Options, ['echo', 'edited']);
    Middleware.BeforeRun := nil;
    Middleware.AfterRun := nil;
    Middleware.BeforeTool := @Editor.Edit;
    SetLength(Options.Middleware, 1);
    Options.Middleware[0] := Middleware;
    Check(RunOptions(Host, Options, Info, R), 'exec-01 run');
    Check(Info.Code = '', 'exec-01 code ' + Info.Code);
    Check(R.Output = 'final', 'exec-01 output');
    Check(Host.Captured <> nil, 'exec-01 captured history');
    Assistant := TJSONObject(Host.Captured.Items[1]);
    Calls := TJSONArray(Assistant.Find('toolCalls'));
    Check(Calls <> nil, 'exec-01 assistant calls');
    Call := TJSONObject(Calls.Items[0]);
    Check(Call.Get('id', '') = 'effective-id', 'exec-01 history id');
    Check(Call.Get('name', '') = 'edited', 'exec-01 history name');
    Check(TJSONObject(Call.Find('arguments')).Get('text', '') = 'edited',
      'exec-01 history arguments');
    ToolMessage := TJSONObject(Host.Captured.Items[2]);
    Check(ToolMessage.Get('role', '') = 'tool', 'exec-01 tool role');
    Check(ToolMessage.Get('toolId', '') = 'effective-id', 'exec-01 result id');
    Content := TJSONObject(PraxoParseJSON(ToolMessage.Get('content', '')));
    try
      Check(Content.Get('text', '') = 'edited', 'exec-01 result content');
    finally
      Content.Free;
    end;
    Call := TJSONObject(TJSONArray(TJSONObject(Host.Script.Items[0]).Find('toolCalls')).Items[0]);
    Check(Call.Get('id', '') = 'id-1', 'exec-01 proposal id unmodified');
    Check(Call.Get('name', '') = 'echo', 'exec-01 proposal name unmodified');
    Check(TJSONObject(Call.Find('arguments')).Get('text', '') = 'original',
      'exec-01 proposal arguments unmodified');
    FreeResult(R);
  finally
    Editor.Free;
    Host.Free;
  end;
  Writeln('exec-01 passed');
end;

procedure TestExec02;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  M1, M2: TOrderMiddleware;
  Consumer: TOrderConsumer;
begin
  Host := NewHost('[{"content":"ok"}]');
  M1 := TOrderMiddleware.Create;
  M2 := TOrderMiddleware.Create;
  Consumer := TOrderConsumer.Create;
  try
    M1.Host := Host;
    M1.Tag := '1';
    M2.Host := Host;
    M2.Tag := '2';
    BaseOptions(Options, []);
    SetLength(Options.ModelMiddleware, 2);
    Options.ModelMiddleware[0] := @M1.Invoke;
    Options.ModelMiddleware[1] := @M2.Invoke;
    Check(RunOptions(Host, Options, Info, R), 'exec-02 plain run');
    Check(Info.Code = '', 'exec-02 plain code ' + Info.Code);
    Check(Host.Order = '12G', 'exec-02 plain order ' + Host.Order);
    FreeResult(R);
    Host.Order := '';
    Host.Next := 0;
    Options.OnDelta := @Consumer.Deliver;
    Check(RunOptions(Host, Options, Info, R), 'exec-02 stream run');
    Check(Info.Code = '', 'exec-02 stream code ' + Info.Code);
    Check(Host.Order = '12S', 'exec-02 stream order ' + Host.Order);
    FreeResult(R);
  finally
    Consumer.Free;
    M1.Free;
    M2.Free;
    Host.Free;
  end;
  Writeln('exec-02 passed');
end;

procedure TestExec03;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  Observer: TObserver;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"one","name":"fail","arguments":{}},{"id":"two","name":"ok","arguments":{}}]},{"content":"done"}]');
  Observer := TObserver.Create;
  try
    BaseOptions(Options, ['fail', 'ok']);
    Options.OnToolResult := @Observer.Observe;
    Host.FailInvokeName := 'fail';
    Check(not RunOptions(Host, Options, Info, R), 'exec-03 should fail');
    Check(Info.Code = 'TOOL_INVOCATION_FAILED', 'exec-03 code ' + Info.Code);
    Check(Info.Operation = 'tool.invoke', 'exec-03 operation ' + Info.Operation);
    Check(Host.InvokeCalls = 2, 'exec-03 both tools invoked');
    Check(Observer.Count = 2, 'exec-03 both outcomes observed');
    Check(Observer.Names = 'fail,ok', 'exec-03 observed order ' + Observer.Names);
    Check(Observer.FailedCodes = 'TOOL_INVOCATION_FAILED',
      'exec-03 failed observation ' + Observer.FailedCodes);
    FreeResult(R);
  finally
    Observer.Free;
    Host.Free;
  end;
  Writeln('exec-03 passed');
end;

procedure TestExec04PreCommit;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  State: TCancelState;
  Middleware: TPraxoMiddleware;
begin
  Host := NewHost('[{"content":"done"}]');
  State := TCancelState.Create;
  try
    BaseOptions(Options, []);
    Options.Cancelled := @State.IsCancelled;
    Middleware.BeforeRun := nil;
    Middleware.BeforeTool := nil;
    Middleware.AfterRun := @State.AfterRun;
    SetLength(Options.Middleware, 1);
    Options.Middleware[0] := Middleware;
    Check(not RunOptions(Host, Options, Info, R), 'exec-04 precommit should fail');
    Check(Info.Code = 'AGENT_CANCELLED', 'exec-04 precommit code ' + Info.Code);
    Check(CountEvent(Host, 'run.started') = 1, 'exec-04 precommit started');
    Check(CountEvent(Host, 'run.completed') = 0, 'exec-04 precommit no completed');
    Check(CountEvent(Host, 'run.failed') = 1, 'exec-04 precommit failed event');
    Check(TerminalCount(Host) = 1, 'exec-04 precommit single terminal');
    FreeResult(R);
  finally
    State.Free;
    Host.Free;
  end;
  Writeln('exec-04-precommit passed');
end;

procedure TestExec04CancellationProjection;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  State: TCancelState;
  Middleware: TPraxoMiddleware;
  Recorder: TStreamRecorder;
begin
  Host := NewHost('[{"content":"done"}]');
  State := TCancelState.Create;
  Recorder := TStreamRecorder.Create;
  try
    BaseOptions(Options, []);
    Options.Cancelled := @State.IsCancelled;
    Options.OnStream := @Recorder.Capture;
    Middleware.BeforeRun := nil;
    Middleware.BeforeTool := nil;
    Middleware.AfterRun := @State.AfterRun;
    SetLength(Options.Middleware, 1);
    Options.Middleware[0] := Middleware;
    Check(not RunOptions(Host, Options, Info, R),
      'exec-04 projection should fail');
    Check(Info.Code = 'AGENT_CANCELLED',
      'exec-04 projection code ' + Info.Code);
    Check(Recorder.CancelledCount = 1,
      'exec-04 cancellation projection count');
    Check(Recorder.CancelledStatus = 'cancelled',
      'exec-04 cancellation projection status');
    Check(Recorder.CancelledReason = 'AGENT_CANCELLED',
      'exec-04 cancellation projection reason');
    Check(Recorder.CancelledStep = 0, 'exec-04 cancellation projection step');
    Check(CountEvent(Host, 'run.started') = 1,
      'exec-04 projection started');
    Check(CountEvent(Host, 'run.completed') = 0,
      'exec-04 projection no completed');
    Check(CountEvent(Host, 'run.failed') = 1,
      'exec-04 projection failed event');
    Check(TerminalCount(Host) = 1, 'exec-04 projection single terminal');
    FreeResult(R);
  finally
    Recorder.Free;
    State.Free;
    Host.Free;
  end;
  Writeln('exec-04-projection passed');
end;

procedure TestExec04CancellationProjectionFailure;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  State: TCancelState;
  Middleware: TPraxoMiddleware;
  Recorder: TStreamRecorder;
begin
  Host := NewHost('[{"content":"done"}]');
  State := TCancelState.Create;
  Recorder := TStreamRecorder.Create;
  try
    Recorder.FailOnCancelled := True;
    BaseOptions(Options, []);
    Options.Cancelled := @State.IsCancelled;
    Options.OnStream := @Recorder.Capture;
    Middleware.BeforeRun := nil;
    Middleware.BeforeTool := nil;
    Middleware.AfterRun := @State.AfterRun;
    SetLength(Options.Middleware, 1);
    Options.Middleware[0] := Middleware;
    Check(not RunOptions(Host, Options, Info, R),
      'exec-04 failing projection should fail');
    Check(Info.Code = 'AGENT_CANCELLED',
      'exec-04 failing projection code ' + Info.Code);
    Check(Recorder.CancelledCount = 1,
      'exec-04 failing projection attempted');
    Check(CountEvent(Host, 'run.completed') = 0,
      'exec-04 failing projection no completed');
    Check(CountEvent(Host, 'run.failed') = 1,
      'exec-04 failing projection failed event');
    Check(TerminalCount(Host) = 1,
      'exec-04 failing projection single terminal');
    FreeResult(R);
  finally
    Recorder.Free;
    State.Free;
    Host.Free;
  end;
  Writeln('exec-04-projection-failure passed');
end;

procedure TestExec04Committed;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  State: TCancelState;
begin
  State := TCancelState.Create;
  Host := NewHost('[{"content":"done"}]');
  try
    Host.CancelState := State;
    BaseOptions(Options, []);
    Options.Cancelled := @State.IsCancelled;
    Check(not RunOptions(Host, Options, Info, R), 'exec-04 committed should report');
    Check(Info.Code = 'AGENT_CANCELLED', 'exec-04 committed code ' + Info.Code);
    Check(CountEvent(Host, 'run.completed') = 1, 'exec-04 committed completed event');
    Check(CountEvent(Host, 'run.failed') = 0, 'exec-04 committed no failed event');
    Check(TerminalCount(Host) = 1, 'exec-04 committed single terminal');
    FreeResult(R);
  finally
    Host.Free;
    State.Free;
  end;
  Writeln('exec-04-committed passed');
end;

procedure TestExec05;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  Cleanup: TFailingCleanup;
  Middleware: TPraxoMiddleware;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"call-1","name":"fail","arguments":{}}]}]');
  Cleanup := TFailingCleanup.Create;
  try
    BaseOptions(Options, ['fail']);
    Host.FailInvokeName := 'fail';
    Middleware.BeforeRun := nil;
    Middleware.BeforeTool := nil;
    Middleware.AfterRun := @Cleanup.AfterRun;
    SetLength(Options.Middleware, 1);
    Options.Middleware[0] := Middleware;
    Check(not RunOptions(Host, Options, Info, R), 'exec-05 should fail');
    Check(Info.Code = 'TOOL_INVOCATION_FAILED', 'exec-05 primary code ' + Info.Code);
    Check(Cleanup.Calls = 1, 'exec-05 cleanup ran');
    Check(Host.FailedData <> nil, 'exec-05 failed projection');
    Check(Host.FailedData.Get('code', '') = 'TOOL_INVOCATION_FAILED',
      'exec-05 projection code');
    FreeResult(R);
  finally
    Cleanup.Free;
    Host.Free;
  end;
  Writeln('exec-05 passed');
end;

procedure TestExec06;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  Observer: TDeliveryObserver;
begin
  Host := NewHost('[{"content":"final"}]');
  Observer := TDeliveryObserver.Create;
  try
    BaseOptions(Options, []);
    Options.OnDeliveryFailure := @Observer.Observe;
    Host.FailCompleted := True;
    Check(not RunOptions(Host, Options, Info, R), 'exec-06 should fail');
    Check(Info.Code = 'SINK_DELIVERY_FAILED', 'exec-06 code ' + Info.Code);
    Check(Info.Category = 'transport', 'exec-06 category ' + Info.Category);
    Check(Info.Operation = 'sink.emit', 'exec-06 operation ' + Info.Operation);
    Check(Observer.Count = 1, 'exec-06 delivery failure reported');
    Check(Observer.Code = 'SINK_DELIVERY_FAILED', 'exec-06 delivery code ' + Observer.Code);
    Check(CountEvent(Host, 'run.completed') = 1, 'exec-06 completion attempted');
    Check(CountEvent(Host, 'run.failed') = 0, 'exec-06 no opposite failed event');
    Check(TerminalCount(Host) = 1, 'exec-06 single terminal');
    FreeResult(R);
  finally
    Observer.Free;
    Host.Free;
  end;
  Writeln('exec-06 passed');
end;

begin
  TestExec01;
  TestExec02;
  TestExec03;
  TestExec04PreCommit;
  TestExec04CancellationProjection;
  TestExec04CancellationProjectionFailure;
  TestExec04Committed;
  TestExec05;
  TestExec06;
  TestCorrelationMiddleware;
  Writeln('Delphi execution behavior tests passed');
end.
