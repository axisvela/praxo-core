unit praxo_candidate_context;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo_agent, praxo_candidate_types, praxo_candidate_errors, praxo_candidate_model, praxo_lifecycle;

type
  EPraxoBatchAbort = class(Exception);

  TRunContext = class
  public
    Host: TPraxoAgentHost;
    Options: TPraxoCandidateOptions;
    Messages: TJSONArray;
    RunId: UTF8String;
    SessionId: UTF8String;
    CurrentOperation: UTF8String;
    HasPrimary: Boolean;
    PrimaryCode: UTF8String;
    PrimaryCategory: UTF8String;
    PrimaryOperation: UTF8String;
    PrimaryMessage: UTF8String;
    PrimaryHeld: Exception;
    CleanupCode: UTF8String;
    CleanupDone: Boolean;
    TerminalAttempted: Boolean;
    TerminalCommitted: Boolean;
    CompletionDeliveryFailed: Boolean;
    Finalized: Boolean;
    OutcomeRecorded: Boolean;
    SecondaryHeld: array of Exception;
    Chain: TModelChain;
    RunScope: TPraxoLifecycleScope;
    BoundToolNames: TPraxoAgentStringArray;
    BoundToolInstances: array of TObject;
    constructor Create(AHost: TPraxoAgentHost;
      const AOptions: TPraxoCandidateOptions; AMessages: TJSONArray;
      const ARunId, ASessionId: UTF8String);
    destructor Destroy; override;
    procedure Captured(E: Exception; const Operation: UTF8String);
    procedure RecordCode(const Code, Category, Operation: UTF8String);
    procedure OverrideCode(const Code, Category, Operation: UTF8String);
    procedure AddSecondary(E: Exception);
    procedure AddOwnedSecondary(E: Exception);
    procedure CheckDeadline(const Operation: UTF8String);
    procedure CheckCancelled(const Operation: UTF8String);
    procedure RecordOutcome(const State, Reason: UTF8String; KeepFailure: Boolean);
    procedure Emit(const EventType: UTF8String; Data: TJSONObject);
    procedure RunBeforeRun;
    procedure RunAfterRun(Failed: Boolean; const AFailureCode: UTF8String);
    procedure FinalizeFailure;
    function BuildFailure: EPraxoCandidateFailure;
    function Projection: TJSONObject;
    function InvokeTool(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
  end;

implementation

uses praxo, praxo_execution, praxo_candidate_controls;

function CategoryForCode(const Code: UTF8String): UTF8String;
begin
  if (Code = 'AGENT_MAX_STEPS') or (Code = 'AGENT_MAX_TOKENS') then
    Exit('resource');
  if (Code = 'AGENT_CANCELLED') or (Code = 'AGENT_DEADLINE_EXCEEDED') or
    (Code = 'EXECUTION_CLEANUP_FAILED') then
    Exit('lifecycle');
  Result := 'internal';
end;

constructor TRunContext.Create(AHost: TPraxoAgentHost;
  const AOptions: TPraxoCandidateOptions; AMessages: TJSONArray;
  const ARunId, ASessionId: UTF8String);
var
  I: Integer;
begin
  Host := AHost;
  Options := AOptions;
  Messages := AMessages;
  RunId := ARunId;
  RunScope := TPraxoLifecycleScope.CreateRun(ARunId, AOptions.LifecycleObserver);
  SessionId := ASessionId;
  CurrentOperation := 'run.execute';
  HasPrimary := False;
  PrimaryMessage := '';
  PrimaryHeld := nil;
  CleanupDone := False;
  TerminalAttempted := False;
  TerminalCommitted := False;
  CompletionDeliveryFailed := False;
  Finalized := False;
  OutcomeRecorded := False;
  SetLength(SecondaryHeld, 0);
  Chain := TModelChain.Create(AHost, AOptions);
  BoundToolNames := Copy(AOptions.AllowedTools);
  SetLength(BoundToolInstances, Length(BoundToolNames));
  for I := 0 to High(BoundToolNames) do
    BoundToolInstances[I] := AHost.ResolveTool(BoundToolNames[I]);
end;

function TRunContext.InvokeTool(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
var
  Index: Integer;
  Instance: TObject;
  Scope: TPraxoLifecycleScope;
begin
  Instance := nil;
  for Index := 0 to High(BoundToolNames) do
    if BoundToolNames[Index] = Name then
    begin
      Instance := BoundToolInstances[Index];
      Break;
    end;
  Scope := TPraxoLifecycleScope.Create('tool.attempt');
  try
    try
      Result := Host.InvokeTool(Instance, Name, Arguments);
      if Result = nil then Scope.Finish('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke');
    except on E: Exception do begin Scope.Fail(E, 'tool.invoke'); raise end end;
  finally Scope.Free end;
end;

destructor TRunContext.Destroy;
var
  I: Integer;
begin
  RunScope.Finish(PrimaryCode, PrimaryCategory, PrimaryOperation);
  RunScope.Free;
  PrimaryHeld.Free;
  for I := 0 to High(SecondaryHeld) do
    if SecondaryHeld[I] <> nil then
      SecondaryHeld[I].Free;
  SetLength(SecondaryHeld, 0);
  Chain.Free;
  inherited Destroy;
end;

procedure TRunContext.Captured(E: Exception; const Operation: UTF8String);
var
  Held: Exception;
  Info: TPraxoCandidateClass;
begin
  if HasPrimary then
    Exit;
  Held := Exception(AcquireExceptionObject);
  PrimaryHeld := Held;
  PrimaryMessage := Held.Message;
  if Held is EPraxoCandidateFailure then
  begin
    PrimaryCode := EPraxoCandidateFailure(Held).Code;
    PrimaryCategory := EPraxoCandidateFailure(Held).Category;
    PrimaryOperation := EPraxoCandidateFailure(Held).Operation;
  end
  else
  begin
    Info := PraxoCandidateClassify(Held, Operation);
    PrimaryCode := Info.Code;
    PrimaryCategory := Info.Category;
    PrimaryOperation := Info.Operation;
  end;
  HasPrimary := True;
end;

procedure TRunContext.RecordCode(const Code, Category, Operation: UTF8String);
begin
  if HasPrimary then
    Exit;
  PrimaryHeld := nil;
  PrimaryCode := Code;
  PrimaryCategory := Category;
  PrimaryOperation := Operation;
  PrimaryMessage := Code;
  HasPrimary := True;
end;

procedure TRunContext.OverrideCode(const Code, Category, Operation: UTF8String);
begin
  if PrimaryHeld <> nil then
  begin
    SetLength(SecondaryHeld, Length(SecondaryHeld) + 1);
    SecondaryHeld[High(SecondaryHeld)] := PrimaryHeld;
    PrimaryHeld := nil;
  end;
  PrimaryCode := Code;
  PrimaryCategory := Category;
  PrimaryOperation := Operation;
  PrimaryMessage := Code;
  HasPrimary := True;
end;

procedure TRunContext.AddSecondary(E: Exception);
var
  I: Integer;
  Held: Exception;
begin
  if E = nil then
    Exit;
  if E = PrimaryHeld then
    Exit;
  for I := 0 to High(SecondaryHeld) do
    if SecondaryHeld[I] = E then
      Exit;
  Held := Exception(AcquireExceptionObject);
  SetLength(SecondaryHeld, Length(SecondaryHeld) + 1);
  SecondaryHeld[High(SecondaryHeld)] := Held;
end;

procedure TRunContext.AddOwnedSecondary(E: Exception);
var
  I: Integer;
begin
  if E = nil then
    Exit;
  if E = PrimaryHeld then
    Exit;
  for I := 0 to High(SecondaryHeld) do
    if SecondaryHeld[I] = E then
      Exit;
  SetLength(SecondaryHeld, Length(SecondaryHeld) + 1);
  SecondaryHeld[High(SecondaryHeld)] := E;
end;

procedure TRunContext.CheckDeadline(const Operation: UTF8String);
begin
  if PraxoExecutionDeadlineExpired then
  begin
    RecordCode('AGENT_DEADLINE_EXCEEDED', 'lifecycle', Operation);
    raise EPraxoBatchAbort.Create('deadline');
  end;
end;

procedure TRunContext.CheckCancelled(const Operation: UTF8String);
begin
  CheckDeadline(Operation);
  if Assigned(Options.Cancelled) and Options.Cancelled() then
  begin
    RecordCode('AGENT_CANCELLED', 'lifecycle', Operation);
    raise EPraxoBatchAbort.Create('cancelled');
  end;
end;

procedure TRunContext.RecordOutcome(const State, Reason: UTF8String;
  KeepFailure: Boolean);
var
  Item: TPraxoOutcomeRecord;
begin
  if OutcomeRecorded then
    Exit;
  OutcomeRecorded := True;
  if Options.OutcomeLedger = nil then
    Exit;
  Item := PraxoExecutionOutcomeRecordInit(RunId, SessionId, State, Reason,
    PraxoEffectUnknown, False);
  try
    Options.OutcomeLedger.RecordOutcome(Item);
  except
    on E: Exception do
      if KeepFailure then
        AddSecondary(E);
  end;
end;

procedure TRunContext.Emit(const EventType: UTF8String; Data: TJSONObject);
begin
  PraxoCandidateEmitSink(Host, EventType, Data);
end;

procedure TRunContext.RunBeforeRun;
var
  I: Integer;
begin
  for I := Low(Options.Middleware) to High(Options.Middleware) do
    if Assigned(Options.Middleware[I].BeforeRun) then
    begin
      CurrentOperation := 'middleware.invoke';
      Options.Middleware[I].BeforeRun(RunId, SessionId);
    end;
end;

procedure TRunContext.RunAfterRun(Failed: Boolean; const AFailureCode: UTF8String);
var
  I: Integer;
  Code: UTF8String;
begin
  if CleanupDone then
    Exit;
  CleanupDone := True;
  for I := Low(Options.Middleware) to High(Options.Middleware) do
    if Assigned(Options.Middleware[I].AfterRun) then
    begin
      CurrentOperation := 'middleware.invoke';
      try
        Code := Options.Middleware[I].AfterRun(RunId, Failed, AFailureCode);
        if Code <> '' then
        begin
          if CleanupCode = '' then
            CleanupCode := Code;
          if not HasPrimary then
            RecordCode(Code, CategoryForCode(Code), 'middleware.invoke')
          else
            AddOwnedSecondary(EPraxoCandidateFailure.CreateAt(Code,
              CategoryForCode(Code), 'middleware.invoke', Code));
        end;
      except
        on E: Exception do
          if HasPrimary then
            AddSecondary(E)
          else
            Captured(E, 'middleware.invoke');
      end;
    end;
end;

function TRunContext.Projection: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('code', PrimaryCode);
  Result.Add('category', PrimaryCategory);
  Result.Add('operation', PrimaryOperation);
end;

procedure TRunContext.FinalizeFailure;
var
  Data: TJSONObject;
  Delivery: TJSONObject;
  StreamData: TJSONObject;
  State, Reason: UTF8String;
begin
  if Finalized then
    Exit;
  if not CleanupDone then
    RunAfterRun(True, PrimaryCode);
  if PraxoExecutionDeadlineExpired and
    ((PrimaryCode = 'AGENT_CANCELLED') or (PrimaryCode = 'AGENT_ABORTED')) then
    OverrideCode('AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute');
  if CompletionDeliveryFailed then
  begin
    if Assigned(Options.OnDeliveryFailure) then
    begin
      Delivery := Projection;
      try
        try
          Options.OnDeliveryFailure('delivery.failed', Delivery);
        except
          on E: Exception do
            AddSecondary(E);
        end;
      finally
        Delivery.Free;
      end;
    end;
  end
  else if not TerminalCommitted then
  begin
    if PrimaryCode = 'AGENT_CANCELLED' then
    begin
      StreamData := TJSONObject.Create;
      try
        try
          StreamData.Add('status', 'cancelled');
          StreamData.Add('reason', 'AGENT_CANCELLED');
          PraxoCandidateEmitStream(Options, RunId, SessionId,
            PraxoStreamKindValues, 0, StreamData);
        except
        end;
      finally
        StreamData.Free;
      end;
    end;
    Data := Projection;
    try
      try
        Host.EmitEvent('run.failed', Data);
      except
        on E: Exception do
          AddSecondary(E);
      end;
    finally
      Data.Free;
    end;
  end;
  if not HasPrimary then
    RecordCode('EXECUTION_INTERNAL', 'internal', 'run.execute');
  Reason := PrimaryCode;
  if Reason = '' then
    Reason := 'EXECUTION_INTERNAL';
  if Reason = 'AGENT_CANCELLED' then
    State := 'cancelled'
  else
    State := 'failed';
  RecordOutcome(State, Reason, True);
  Finalized := True;
end;

function TRunContext.BuildFailure: EPraxoCandidateFailure;
var
  Native: Exception;
  Held: EPraxoCandidateFailure;
  I: Integer;
begin
  if not HasPrimary then
    RecordCode('EXECUTION_INTERNAL', 'internal', 'run.execute');
  Native := nil;
  if PrimaryHeld <> nil then
  begin
    if PrimaryHeld is EPraxoCandidateFailure then
    begin
      Held := EPraxoCandidateFailure(PrimaryHeld);
      Native := Held.DetachNativeCause;
      Held.Free;
    end
    else
      Native := PrimaryHeld;
    PrimaryHeld := nil;
  end;
  if PrimaryMessage = '' then
    PrimaryMessage := PrimaryCode;
  Result := EPraxoCandidateFailure.CreateAt(PrimaryCode, PrimaryCategory,
    PrimaryOperation, PrimaryMessage, Native);
  for I := 0 to High(SecondaryHeld) do
    if (SecondaryHeld[I] <> nil) and (SecondaryHeld[I] <> Native) then
      Result.AddSecondary(SecondaryHeld[I]);
  SetLength(SecondaryHeld, 0);
end;

end.
