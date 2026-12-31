unit praxo_lifecycle;
{$mode objfpc}{$H+}

interface

uses SysUtils;

type
  TPraxoLifecycleRecord = record
    Phase, Name, Id, ParentId, RunId, Outcome: UTF8String;
    Code, Category, Operation: UTF8String;
    StartedNs, EndedNs, DurationNs: Int64;
  end;
  TPraxoLifecycleObserver = procedure(const Item: TPraxoLifecycleRecord) of object;
  TPraxoLifecycleScope = class
  private
    FPrevious: TPraxoLifecycleScope;
    FObserver: TPraxoLifecycleObserver;
    FItem: TPraxoLifecycleRecord;
    FTick: QWord;
    procedure Notify;
  public
    constructor Create(const Name: UTF8String);
    constructor CreateRun(const RunId: UTF8String; Observer: TPraxoLifecycleObserver);
    destructor Destroy; override;
    procedure Fail(E: Exception; const Operation: UTF8String);
    procedure Finish(const Code, Category, Operation: UTF8String);
  end;

function PraxoLifecycleNowNs: Int64;
function PraxoLifecycleNewId: UTF8String;

implementation

uses DateUtils, praxo_candidate_errors;

threadvar Current: TPraxoLifecycleScope;

function PraxoLifecycleNowNs: Int64;
begin
  Result := DateTimeToUnix(LocalTimeToUniversal(Now), True) * Int64(1000000000)
    + MilliSecondOf(Now) * Int64(1000000);
end;

function PraxoLifecycleNewId: UTF8String;
var G: TGUID;
begin
  CreateGUID(G);
  Result := LowerCase(Copy(GUIDToString(G), 2, 36));
end;

procedure TPraxoLifecycleScope.Notify;
begin
  if Assigned(FObserver) then
    try FObserver(FItem); except end;
end;

constructor TPraxoLifecycleScope.Create(const Name: UTF8String);
begin
  inherited Create;
  FPrevious := Current;
  if FPrevious <> nil then
  begin
    FObserver := FPrevious.FObserver;
    FItem.ParentId := FPrevious.FItem.Id;
    FItem.RunId := FPrevious.FItem.RunId;
  end;
  FItem.Name := Name;
  FItem.Id := PraxoLifecycleNewId;
  FItem.StartedNs := PraxoLifecycleNowNs;
  FTick := GetTickCount64;
  FItem.Phase := 'start';
  Current := Self;
  Notify;
end;

constructor TPraxoLifecycleScope.CreateRun(const RunId: UTF8String;
  Observer: TPraxoLifecycleObserver);
begin
  inherited Create;
  FPrevious := Current;
  FObserver := Observer;
  FItem.Name := 'agent.run';
  FItem.Id := PraxoLifecycleNewId;
  FItem.RunId := RunId;
  FItem.StartedNs := PraxoLifecycleNowNs;
  FTick := GetTickCount64;
  FItem.Phase := 'start';
  Current := Self;
  Notify;
end;

procedure TPraxoLifecycleScope.Finish(const Code, Category, Operation: UTF8String);
begin
  FItem.Code := Code;
  FItem.Category := Category;
  FItem.Operation := Operation;
  FItem.Outcome := 'completed';
  if Code = '' then Exit;
  FItem.Outcome := 'failed';
  if (Code = 'AGENT_POLICY_DENIED') or (Code = 'AGENT_TOOL_NOT_ALLOWED') then
    FItem.Outcome := 'policy-denied'
  else if (Code = 'AGENT_CANCELLED') or (Code = 'AGENT_ABORTED') then
    FItem.Outcome := 'cancelled'
  else if Code = 'AGENT_DEADLINE_EXCEEDED' then FItem.Outcome := 'timeout';
end;

procedure TPraxoLifecycleScope.Fail(E: Exception; const Operation: UTF8String);
var Info: TPraxoCandidateClass;
begin
  Info := PraxoCandidateClassify(E, Operation);
  Finish(Info.Code, Info.Category, Info.Operation);
end;

destructor TPraxoLifecycleScope.Destroy;
begin
  FItem.Phase := 'end';
  if FItem.Outcome = '' then FItem.Outcome := 'completed';
  FItem.DurationNs := Int64(GetTickCount64 - FTick) * 1000000;
  FItem.EndedNs := FItem.StartedNs + FItem.DurationNs;
  Notify;
  Current := FPrevious;
  inherited Destroy;
end;

end.
