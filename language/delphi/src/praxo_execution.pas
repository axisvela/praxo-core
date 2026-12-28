unit praxo_execution;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson;

const
  PraxoExecutionSpecVersion = '0.3.0';
  PraxoEffectCommitted = 'committed';
  PraxoEffectNoEffect = 'no-effect';
  PraxoEffectUnknown = 'unknown';

type
  TPraxoExecutionOutcome = record
    State: UTF8String;
    Reason: UTF8String;
    EffectCertainty: UTF8String;
    RetryAuthorized: Boolean;
  end;

  TPraxoExecutionDeadlineScope = record
    PreviousActive: Boolean;
    PreviousOwned: Boolean;
    PreviousDeadlineAt: QWord;
  end;

  TPraxoExecutionCorrelation = record
    RunId: UTF8String;
    RootRunId: UTF8String;
    ParentRunId: UTF8String;
    SessionId: UTF8String;
  end;

  TPraxoExecutionCorrelationScope = record
    Previous: TPraxoExecutionCorrelation;
    PreviousActive: Boolean;
  end;

  TPraxoOutcomeRecord = record
    RunId: UTF8String;
    SessionId: UTF8String;
    State: UTF8String;
    Reason: UTF8String;
    EffectCertainty: UTF8String;
    RetryAuthorized: Boolean;
  end;
  TPraxoOutcomeRecordArray = array of TPraxoOutcomeRecord;

  EPraxoExecutionError = class(Exception)
  private
    FCode: UTF8String;
    FSecondaryErrors: array of Exception;
  public
    constructor CreateCode(const ACode, AMessage: UTF8String);
    destructor Destroy; override;
    procedure AddSecondary(E: Exception);
    function SecondaryCount: Integer;
    function SecondaryError(Index: Integer): Exception;
    property Code: UTF8String read FCode;
  end;

  TPraxoOutcomeLedger = class
  public
    procedure RecordOutcome(const Item: TPraxoOutcomeRecord); virtual; abstract;
  end;

  TPraxoMemoryOutcomeLedger = class(TPraxoOutcomeLedger)
  private
    FRecords: TPraxoOutcomeRecordArray;
  public
    procedure RecordOutcome(const Item: TPraxoOutcomeRecord); override;
    function LoadOutcome(const RunId: UTF8String;
      out Item: TPraxoOutcomeRecord): Boolean;
    function AllRecords: TPraxoOutcomeRecordArray;
  end;

procedure PraxoExecutionOutcomeInit(out Outcome: TPraxoExecutionOutcome);
function PraxoExecutionOutcomeSet(out Outcome: TPraxoExecutionOutcome;
  const State, Reason, EffectCertainty: UTF8String;
  EffectVerified, RetrySafe: Boolean): Boolean;
function PraxoMetricLabelAllowed(const LabelName: UTF8String): Boolean;
function PraxoMetricLabels(const Code, Category, Operation: UTF8String;
  Extra: TJSONObject; out Ok: Boolean): TJSONObject;

function PraxoExecutionDeadlineEnter(TimeoutMs: Int64):
  TPraxoExecutionDeadlineScope;
procedure PraxoExecutionDeadlineLeave(
  const Scope: TPraxoExecutionDeadlineScope);
function PraxoExecutionDeadlineActive: Boolean;
function PraxoExecutionDeadlineExpired: Boolean;
function PraxoExecutionDeadlineOwned: Boolean;
function PraxoExecutionDeadlineRemainingMs: Int64;

function PraxoExecutionNewRunId: UTF8String;
function PraxoExecutionCorrelationEnter(const RunId, SessionId: UTF8String):
  TPraxoExecutionCorrelationScope;
procedure PraxoExecutionCorrelationLeave(
  const Scope: TPraxoExecutionCorrelationScope);
function PraxoExecutionCorrelationCurrent: TPraxoExecutionCorrelation;

function PraxoExecutionOutcomeRecordInit(const RunId, SessionId, State, Reason,
  EffectCertainty: UTF8String; RetryAuthorized: Boolean): TPraxoOutcomeRecord;
function PraxoExecutionValidateOutcome(const Item: TPraxoOutcomeRecord;
  out ErrorMessage: UTF8String): Boolean;
function PraxoExecutionAttachSecondary(Primary, Secondary: Exception): Exception;
function PraxoExecutionSecondaryCount(Primary: Exception): Integer;
function PraxoExecutionSecondaryError(Primary: Exception;
  Index: Integer): Exception;

implementation

uses
  SyncObjs;

var
  PraxoRunIdLock: TCriticalSection;
  PraxoRunIdSequence: QWord;

threadvar
  PraxoDeadlineActiveFlag: Boolean;
  PraxoDeadlineOwnedFlag: Boolean;
  PraxoDeadlineAt: QWord;
  PraxoCorrelationActiveFlag: Boolean;
  PraxoCorrelation: TPraxoExecutionCorrelation;

function ValidState(const State: UTF8String): Boolean;
begin
  Result := (State = 'succeeded') or (State = 'failed') or (State = 'cancelled');
end;

function ValidCertainty(const Certainty: UTF8String): Boolean;
begin
  Result := (Certainty = 'committed') or (Certainty = 'no-effect') or
    (Certainty = 'unknown');
end;

procedure PraxoExecutionOutcomeInit(out Outcome: TPraxoExecutionOutcome);
begin
  Outcome.State := 'failed';
  Outcome.Reason := '';
  Outcome.EffectCertainty := 'unknown';
  Outcome.RetryAuthorized := False;
end;

function PraxoExecutionOutcomeSet(out Outcome: TPraxoExecutionOutcome;
  const State, Reason, EffectCertainty: UTF8String;
  EffectVerified, RetrySafe: Boolean): Boolean;
var
  Certainty: UTF8String;
begin
  if (not ValidState(State)) or
    ((EffectCertainty <> '') and (not ValidCertainty(EffectCertainty))) then
    Exit(False);
  if EffectCertainty = '' then
    Certainty := 'unknown'
  else
    Certainty := EffectCertainty;
  Outcome.State := State;
  Outcome.Reason := Reason;
  Outcome.EffectCertainty := Certainty;
  Outcome.RetryAuthorized := EffectVerified and RetrySafe and
    (Certainty <> 'unknown');
  Result := True;
end;

function PraxoMetricLabelAllowed(const LabelName: UTF8String): Boolean;
begin
  Result := (LabelName = 'code') or (LabelName = 'category') or (LabelName = 'operation');
end;

function PraxoMetricLabels(const Code, Category, Operation: UTF8String;
  Extra: TJSONObject; out Ok: Boolean): TJSONObject;
var
  I: Integer;
  Key: UTF8String;
begin
  Ok := False;
  Result := nil;
  if Extra <> nil then
    for I := 0 to Extra.Count - 1 do
    begin
      Key := Extra.Names[I];
      if not PraxoMetricLabelAllowed(Key) then
        Exit;
    end;
  Result := TJSONObject.Create;
  Result.Add('code', Code);
  Result.Add('category', Category);
  Result.Add('operation', Operation);
  if Extra <> nil then
    for I := 0 to Extra.Count - 1 do
    begin
      Key := Extra.Names[I];
      if Result.Find(Key) = nil then
        Result.Add(Key, Extra.Items[I].Clone)
      else
        Result.Strings[Key] := Extra.Items[I].AsString;
    end;
  Ok := True;
end;

constructor EPraxoExecutionError.CreateCode(const ACode, AMessage: UTF8String);
begin
  inherited Create(AMessage);
  FCode := ACode;
end;

destructor EPraxoExecutionError.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(FSecondaryErrors) do
    if (FSecondaryErrors[I] <> nil) and (FSecondaryErrors[I] <> Self) then
      FSecondaryErrors[I].Free;
  SetLength(FSecondaryErrors, 0);
  inherited Destroy;
end;

procedure EPraxoExecutionError.AddSecondary(E: Exception);
var
  I: Integer;
begin
  if (E = nil) or (E = Self) then
    Exit;
  for I := 0 to High(FSecondaryErrors) do
    if FSecondaryErrors[I] = E then
      Exit;
  SetLength(FSecondaryErrors, Length(FSecondaryErrors) + 1);
  FSecondaryErrors[High(FSecondaryErrors)] := E;
end;

function EPraxoExecutionError.SecondaryCount: Integer;
begin
  Result := Length(FSecondaryErrors);
end;

function EPraxoExecutionError.SecondaryError(Index: Integer): Exception;
begin
  if (Index < 0) or (Index > High(FSecondaryErrors)) then
    Exit(nil);
  Result := FSecondaryErrors[Index];
end;

procedure TPraxoMemoryOutcomeLedger.RecordOutcome(
  const Item: TPraxoOutcomeRecord);
var
  I: Integer;
  MessageText: UTF8String;
begin
  if not PraxoExecutionValidateOutcome(Item, MessageText) then
    raise EPraxoExecutionError.CreateCode('AGENT_INVALID_OPTIONS', MessageText);
  for I := 0 to High(FRecords) do
    if FRecords[I].RunId = Item.RunId then
    begin
      FRecords[I] := Item;
      Exit;
    end;
  SetLength(FRecords, Length(FRecords) + 1);
  FRecords[High(FRecords)] := Item;
end;

function TPraxoMemoryOutcomeLedger.LoadOutcome(const RunId: UTF8String;
  out Item: TPraxoOutcomeRecord): Boolean;
var
  I: Integer;
begin
  for I := 0 to High(FRecords) do
    if FRecords[I].RunId = RunId then
    begin
      Item := FRecords[I];
      Exit(True);
    end;
  Item := PraxoExecutionOutcomeRecordInit('', '', 'failed', '', 'unknown', False);
  Result := False;
end;

function TPraxoMemoryOutcomeLedger.AllRecords: TPraxoOutcomeRecordArray;
var
  I: Integer;
begin
  SetLength(Result, Length(FRecords));
  for I := 0 to High(FRecords) do
    Result[I] := FRecords[I];
end;

function PraxoExecutionDeadlineEnter(TimeoutMs: Int64):
  TPraxoExecutionDeadlineScope;
begin
  Result.PreviousActive := PraxoDeadlineActiveFlag;
  Result.PreviousOwned := PraxoDeadlineOwnedFlag;
  Result.PreviousDeadlineAt := PraxoDeadlineAt;
  PraxoDeadlineActiveFlag := True;
  PraxoDeadlineOwnedFlag := True;
  if TimeoutMs <= 0 then
    PraxoDeadlineAt := GetTickCount64
  else
    PraxoDeadlineAt := GetTickCount64 + QWord(TimeoutMs);
end;

procedure PraxoExecutionDeadlineLeave(
  const Scope: TPraxoExecutionDeadlineScope);
begin
  PraxoDeadlineActiveFlag := Scope.PreviousActive;
  PraxoDeadlineOwnedFlag := Scope.PreviousOwned;
  PraxoDeadlineAt := Scope.PreviousDeadlineAt;
end;

function PraxoExecutionDeadlineActive: Boolean;
begin
  Result := PraxoDeadlineActiveFlag;
end;

function PraxoExecutionDeadlineExpired: Boolean;
begin
  Result := PraxoDeadlineActiveFlag and
    (GetTickCount64 >= PraxoDeadlineAt);
end;

function PraxoExecutionDeadlineOwned: Boolean;
begin
  Result := PraxoDeadlineActiveFlag and PraxoDeadlineOwnedFlag;
end;

function PraxoExecutionDeadlineRemainingMs: Int64;
var
  NowTick: QWord;
begin
  if not PraxoDeadlineActiveFlag then
    Exit(-1);
  NowTick := GetTickCount64;
  if NowTick >= PraxoDeadlineAt then
    Exit(0);
  Result := Int64(PraxoDeadlineAt - NowTick);
end;

function PraxoExecutionNewRunId: UTF8String;
begin
  PraxoRunIdLock.Enter;
  try
    Inc(PraxoRunIdSequence);
    Result := 'run-' + IntToStr(GetTickCount64) + '-' +
      IntToStr(PraxoRunIdSequence);
  finally
    PraxoRunIdLock.Leave;
  end;
end;

function PraxoExecutionCorrelationEnter(const RunId, SessionId: UTF8String):
  TPraxoExecutionCorrelationScope;
var
  RootRunId: UTF8String;
begin
  Result.PreviousActive := PraxoCorrelationActiveFlag;
  Result.Previous := PraxoCorrelation;
  if Result.PreviousActive and (Result.Previous.RootRunId <> '') then
    RootRunId := Result.Previous.RootRunId
  else
    RootRunId := RunId;
  if Result.PreviousActive then
    PraxoCorrelation.ParentRunId := Result.Previous.RunId
  else
    PraxoCorrelation.ParentRunId := '';
  PraxoCorrelation.RunId := RunId;
  PraxoCorrelation.RootRunId := RootRunId;
  PraxoCorrelation.SessionId := SessionId;
  PraxoCorrelationActiveFlag := True;
end;

procedure PraxoExecutionCorrelationLeave(
  const Scope: TPraxoExecutionCorrelationScope);
begin
  PraxoCorrelationActiveFlag := Scope.PreviousActive;
  PraxoCorrelation := Scope.Previous;
end;

function PraxoExecutionCorrelationCurrent: TPraxoExecutionCorrelation;
begin
  if PraxoCorrelationActiveFlag then
    Result := PraxoCorrelation
  else
  begin
    Result.RunId := '';
    Result.RootRunId := '';
    Result.ParentRunId := '';
    Result.SessionId := '';
  end;
end;

function PraxoExecutionOutcomeRecordInit(const RunId, SessionId, State, Reason,
  EffectCertainty: UTF8String; RetryAuthorized: Boolean): TPraxoOutcomeRecord;
begin
  Result.RunId := RunId;
  Result.SessionId := SessionId;
  Result.State := State;
  Result.Reason := Reason;
  Result.EffectCertainty := EffectCertainty;
  Result.RetryAuthorized := RetryAuthorized;
end;

function PraxoExecutionValidateOutcome(const Item: TPraxoOutcomeRecord;
  out ErrorMessage: UTF8String): Boolean;
begin
  ErrorMessage := '';
  if Trim(Item.RunId) = '' then
  begin
    ErrorMessage := 'execution: outcome run id required';
    Exit(False);
  end;
  if not ValidState(Item.State) then
  begin
    ErrorMessage := 'execution: invalid state: ' + Item.State;
    Exit(False);
  end;
  if Trim(Item.Reason) = '' then
  begin
    ErrorMessage := 'execution: reason code required';
    Exit(False);
  end;
  if not ValidCertainty(Item.EffectCertainty) then
  begin
    ErrorMessage := 'execution: invalid effect certainty';
    Exit(False);
  end;
  if Item.RetryAuthorized and (Item.EffectCertainty = 'unknown') then
  begin
    ErrorMessage := 'execution: retry requires known effect certainty';
    Exit(False);
  end;
  Result := True;
end;

function PraxoExecutionAttachSecondary(Primary, Secondary: Exception): Exception;
begin
  Result := Primary;
  if (Primary = nil) or (Secondary = nil) or (Primary = Secondary) then
    Exit;
  if Primary is EPraxoExecutionError then
    EPraxoExecutionError(Primary).AddSecondary(Secondary);
end;

function PraxoExecutionSecondaryCount(Primary: Exception): Integer;
begin
  if Primary is EPraxoExecutionError then
    Result := EPraxoExecutionError(Primary).SecondaryCount
  else
    Result := 0;
end;

function PraxoExecutionSecondaryError(Primary: Exception;
  Index: Integer): Exception;
begin
  if Primary is EPraxoExecutionError then
    Result := EPraxoExecutionError(Primary).SecondaryError(Index)
  else
    Result := nil;
end;

initialization
  PraxoRunIdLock := TCriticalSection.Create;
finalization
  PraxoRunIdLock.Free;
end.
