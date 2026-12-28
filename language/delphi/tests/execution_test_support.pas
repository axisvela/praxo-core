unit execution_test_support;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo, praxo_execution, praxo_agent, praxo_candidate,
  praxo_candidate_types, praxo_candidate_errors;

type
  TCancelState = class
  public
    Cancelled: Boolean;
    constructor Create;
    function IsCancelled: Boolean;
    function AfterRun(const RunId: UTF8String; Failed: Boolean;
      const FailureCode: UTF8String): UTF8String;
  end;

  TExecHost = class(TPraxoAgentHost)
  public
    Script: TJSONArray;
    Events: TJSONArray;
    Captured: TJSONArray;
    FailedData: TJSONObject;
    Order: UTF8String;
    Next, InvokeCalls: Integer;
    FailInvokeName: UTF8String;
    FailCompleted: Boolean;
    CancelState: TCancelState;
    DelayMs: Integer;
    ObservedRemaining: Int64;
    ObservedOwned: Boolean;
    ModelCorrelation, ToolCorrelation, EventCorrelation: TPraxoExecutionCorrelation;
    constructor Create;
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function GenerateStream(Messages: TJSONArray;
      OnDelta: TPraxoAgentDeltaHook): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
    procedure EmitEvent(const EventType: UTF8String; Data: TJSONObject); override;
  end;

  TOrderMiddleware = class
  public
    Host: TExecHost;
    Tag: UTF8String;
    function Invoke(const Messages: TJSONArray; OnDelta: TPraxoAgentDeltaHook;
      const Next: TPraxoModelInvoke): TJSONObject;
  end;

  TEditMiddleware = class
  public
    procedure Edit(Call: TPraxoEffectiveCall);
  end;

  TFailingCleanup = class
  public
    Calls: Integer;
    function AfterRun(const RunId: UTF8String; Failed: Boolean;
      const FailureCode: UTF8String): UTF8String;
  end;

  TOrderConsumer = class
  public
    procedure Deliver(const Delta: UTF8String);
  end;

  TObserver = class
  public
    Names: UTF8String;
    FailedCodes: UTF8String;
    Count: Integer;
    procedure Observe(const CallId, Name, ResultText: UTF8String;
      Failed: Boolean; const ErrorCode: UTF8String);
  end;

  TDeliveryObserver = class
  public
    Count: Integer;
    Code: UTF8String;
    procedure Observe(const EventType: UTF8String; Projection: TJSONObject);
  end;

  TStreamRecorder = class
  public
    CancelledCount: Integer;
    CancelledStatus: UTF8String;
    CancelledReason: UTF8String;
    CancelledStep: Integer;
    FailOnCancelled: Boolean;
    procedure Capture(const Part: TPraxoStreamPart);
  end;

procedure Check(Condition: Boolean; const Detail: UTF8String);
function NewHost(const ScriptText: UTF8String): TExecHost;
procedure BaseOptions(out Options: TPraxoCandidateOptions;
  const Tools: array of UTF8String);
function RunOptions(Host: TExecHost; const Options: TPraxoCandidateOptions;
  out Info: TPraxoCandidateClass; out R: TPraxoAgentResult): Boolean;
function CountEvent(Host: TExecHost; const Name: UTF8String): Integer;
function TerminalCount(Host: TExecHost): Integer;
procedure FreeResult(var R: TPraxoAgentResult);

implementation

constructor TCancelState.Create;
begin
  Cancelled := False;
end;

function TCancelState.IsCancelled: Boolean;
begin
  Result := Cancelled;
end;

function TCancelState.AfterRun(const RunId: UTF8String; Failed: Boolean;
  const FailureCode: UTF8String): UTF8String;
begin
  Cancelled := True;
  Result := '';
end;

constructor TExecHost.Create;
begin
  inherited Create;
  Events := TJSONArray.Create;
end;

destructor TExecHost.Destroy;
begin
  if FailedData <> nil then FailedData.Free;
  if Captured <> nil then Captured.Free;
  if Script <> nil then Script.Free;
  Events.Free;
  inherited Destroy;
end;

function TExecHost.Generate(Messages: TJSONArray): TJSONObject;
begin
  ModelCorrelation := PraxoExecutionCorrelationCurrent;
  Order := Order + 'G';
  if PraxoExecutionDeadlineActive then
  begin
    ObservedRemaining := PraxoExecutionDeadlineRemainingMs;
    ObservedOwned := PraxoExecutionDeadlineOwned;
  end;
  if DelayMs > 0 then
    Sleep(DelayMs);
  if Next = 1 then
  begin
    if Captured <> nil then Captured.Free;
    Captured := TJSONArray(Messages.Clone);
  end;
  if Next >= Script.Count then
    raise Exception.Create('script exhausted');
  Result := TJSONObject(Script.Items[Next].Clone);
  Inc(Next);
end;

function TExecHost.GenerateStream(Messages: TJSONArray;
  OnDelta: TPraxoAgentDeltaHook): TJSONObject;
begin
  ModelCorrelation := PraxoExecutionCorrelationCurrent;
  Order := Order + 'S';
  if PraxoExecutionDeadlineActive then
  begin
    ObservedRemaining := PraxoExecutionDeadlineRemainingMs;
    ObservedOwned := PraxoExecutionDeadlineOwned;
  end;
  if DelayMs > 0 then
    Sleep(DelayMs);
  if Next = 1 then
  begin
    if Captured <> nil then Captured.Free;
    Captured := TJSONArray(Messages.Clone);
  end;
  if Assigned(OnDelta) then
    OnDelta('chunk');
  if Next >= Script.Count then
    raise Exception.Create('script exhausted');
  Result := TJSONObject(Script.Items[Next].Clone);
  Inc(Next);
end;

function TExecHost.Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
begin
  ToolCorrelation := PraxoExecutionCorrelationCurrent;
  Inc(InvokeCalls);
  if Name = FailInvokeName then
    raise Exception.Create('tool failed');
  Result := Arguments.Clone;
end;

procedure TExecHost.Emit(const EventType: UTF8String);
begin
  Events.Add(EventType);
end;

procedure TExecHost.EmitEvent(const EventType: UTF8String; Data: TJSONObject);
begin
  EventCorrelation := PraxoExecutionCorrelationCurrent;
  Events.Add(EventType);
  if (EventType = 'run.completed') and (CancelState <> nil) then
    CancelState.Cancelled := True;
  if EventType = 'run.failed' then
  begin
    if FailedData <> nil then FailedData.Free;
    if Data <> nil then
      FailedData := TJSONObject(Data.Clone)
    else
      FailedData := nil;
  end;
  if (EventType = 'run.completed') and FailCompleted then
    raise Exception.Create('completed sink');
end;

function TOrderMiddleware.Invoke(const Messages: TJSONArray;
  OnDelta: TPraxoAgentDeltaHook; const Next: TPraxoModelInvoke): TJSONObject;
begin
  Host.Order := Host.Order + Tag;
  Result := Next(Messages, OnDelta);
end;

procedure TEditMiddleware.Edit(Call: TPraxoEffectiveCall);
begin
  Call.Id := 'effective-id';
  Call.Name := 'edited';
  Call.Arguments := TJSONObject(PraxoParseJSON('{"text":"edited"}'));
end;

function TFailingCleanup.AfterRun(const RunId: UTF8String; Failed: Boolean;
  const FailureCode: UTF8String): UTF8String;
begin
  Inc(Calls);
  Result := 'EXECUTION_CLEANUP_FAILED';
end;

procedure TOrderConsumer.Deliver(const Delta: UTF8String);
begin
end;

procedure TObserver.Observe(const CallId, Name, ResultText: UTF8String;
  Failed: Boolean; const ErrorCode: UTF8String);
begin
  Inc(Count);
  if Names <> '' then Names := Names + ',';
  Names := Names + Name;
  if Failed then
  begin
    if FailedCodes <> '' then FailedCodes := FailedCodes + ',';
    FailedCodes := FailedCodes + ErrorCode;
  end;
end;

procedure TDeliveryObserver.Observe(const EventType: UTF8String;
  Projection: TJSONObject);
begin
  Inc(Count);
  if Projection <> nil then
    Code := Projection.Get('code', '');
end;

procedure TStreamRecorder.Capture(const Part: TPraxoStreamPart);
var
  Data: TJSONObject;
begin
  if (Part.Kind = 'values') and (Part.Data <> nil) and
    (Part.Data.JSONType = jtObject) then
  begin
    Data := TJSONObject(Part.Data);
    if Data.Get('status', '') = 'cancelled' then
    begin
      Inc(CancelledCount);
      CancelledStatus := Data.Get('status', '');
      CancelledReason := Data.Get('reason', '');
      CancelledStep := Part.Step;
      if FailOnCancelled then
        raise Exception.Create('stream failed');
    end;
  end;
end;

procedure Check(Condition: Boolean; const Detail: UTF8String);
begin
  if not Condition then
    raise Exception.Create(Detail);
end;

function NewHost(const ScriptText: UTF8String): TExecHost;
begin
  Result := TExecHost.Create;
  Result.Script := TJSONArray(PraxoParseJSON(ScriptText));
end;

procedure BaseOptions(out Options: TPraxoCandidateOptions;
  const Tools: array of UTF8String);
var
  I: Integer;
begin
  Options := PraxoCandidateOptionsNew;
  Options.AllowWithoutPolicy := True;
  Options.HasToolScope := True;
  SetLength(Options.AllowedTools, Length(Tools));
  for I := Low(Tools) to High(Tools) do
    Options.AllowedTools[I] := Tools[I];
end;

function RunOptions(Host: TExecHost; const Options: TPraxoCandidateOptions;
  out Info: TPraxoCandidateClass; out R: TPraxoAgentResult): Boolean;
begin
  Result := False;
  Info.Code := '';
  Info.Category := '';
  Info.Operation := '';
  R.Output := '';
  R.Steps := 0;
  R.InputTokens := 0;
  R.OutputTokens := 0;
  R.Messages := nil;
  try
    R := PraxoCandidateRun(Host, 'go', Options);
    Result := True;
  except
    on E: EPraxoCandidateFailure do
    begin
      Info.Code := E.Code;
      Info.Category := E.Category;
      Info.Operation := E.Operation;
    end;
    on E: Exception do
      Info.Code := 'UNCAUGHT:' + E.ClassName;
  end;
end;

function CountEvent(Host: TExecHost; const Name: UTF8String): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to Host.Events.Count - 1 do
    if Host.Events.Items[I].AsString = Name then
      Inc(Result);
end;

function TerminalCount(Host: TExecHost): Integer;
begin
  Result := CountEvent(Host, 'run.completed') + CountEvent(Host, 'run.failed');
end;

procedure FreeResult(var R: TPraxoAgentResult);
begin
  if R.Messages <> nil then
    R.Messages.Free;
  R.Messages := nil;
end;

end.
