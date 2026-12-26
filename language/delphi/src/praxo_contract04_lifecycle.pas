unit praxo_contract04_lifecycle;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, SyncObjs, praxo, praxo_contract04_schema,
  praxo_contract04_types;

const
  PraxoContract04CleanupFailed = 'CONFIG_CLEANUP_FAILED';
  PraxoContract04CleanupIncomplete = 'CONFIG_CLEANUP_INCOMPLETE';
  PraxoContract04CleanupMessage =
    'candidate resource cleanup did not complete successfully';

type
  TPraxoContract04OpenOperation = class
  public
    function Open: TObject; virtual; abstract;
    procedure Close(Resource: TObject); virtual;
  end;

  TPraxoContract04Closer = class
  public
    procedure Run; virtual; abstract;
  end;

  EPraxoContract04CleanupTimeout = class(Exception)
  end;

  EPraxoContract04CloseFailed = class(Exception)
  end;

  TPraxoContract04ResourceLifetime = class(TPraxoContract04LifetimeBase)
  private
    FCleanupTimeoutMs: Integer;
    FPaths: TPraxoStringArray;
    FClosers: array of TPraxoContract04Closer;
    FAttempted: array of Boolean;
    FLock: TCriticalSection;
    FReleasing: Boolean;
    FReleased: Boolean;
    FReleaseCache: TPraxoContract04Diagnostics;
    procedure Own(const Path: UTF8String; Closer: TPraxoContract04Closer);
  public
    constructor Create(ACleanupTimeoutMs: Integer = 1000);
    function OpenOwned(const Path: UTF8String; OpenTimeoutMs: Integer;
      Operation: TPraxoContract04OpenOperation;
      const FailureStage, FailureCode: UTF8String): TObject;
    function Release: TPraxoContract04Diagnostics; override;
  end;

implementation

type
  TPraxoContract04Lease = class;

  TLeaseCloseWorker = class(TThread)
  private
    FLease: TPraxoContract04Lease;
  protected
    procedure Execute; override;
  public
    constructor Create(ALease: TPraxoContract04Lease);
  end;

  TPraxoContract04Lease = class(TPraxoContract04Closer)
  public
    CleanupTimeoutMs: Integer;
    Operation: TPraxoContract04OpenOperation;
    Resource: TObject;
    OpenFailed: Boolean;
    OpenFinished: Boolean;
    ReleaseRequested: Boolean;
    CloseStarted: Boolean;
    CloseFinished: Boolean;
    CloseFailed: Boolean;
    Lock: TCriticalSection;
    CloseWorker: TLeaseCloseWorker;
    constructor Create(ATimeoutMs: Integer;
      AOperation: TPraxoContract04OpenOperation);
    procedure FinishOpen(Value: TObject; Failed: Boolean);
    procedure RequestRelease;
    procedure StartCloseIfReadyLocked;
    procedure PerformClose;
    procedure ReleaseBounded;
    procedure Run; override;
  end;

  TLeaseOpenWorker = class(TThread)
  private
    FLease: TPraxoContract04Lease;
    FOperation: TPraxoContract04OpenOperation;
  protected
    procedure Execute; override;
  public
    constructor Create(ALease: TPraxoContract04Lease;
      AOperation: TPraxoContract04OpenOperation);
  end;

  TPraxoContract04ReleaseState = class
  public
    Lock: TCriticalSection;
    Done: Boolean;
    TimedOut: Boolean;
    HasError: Boolean;
    constructor Create;
    procedure RecordResult(IsTimeout, IsError: Boolean);
    function IsDone: Boolean;
    function IsTimeout: Boolean;
    function HasErr: Boolean;
  end;

  TReleaseEntryWorker = class(TThread)
  private
    FCloser: TPraxoContract04Closer;
    FState: TPraxoContract04ReleaseState;
  protected
    procedure Execute; override;
  public
    constructor Create(ACloser: TPraxoContract04Closer;
      AState: TPraxoContract04ReleaseState);
  end;

procedure TPraxoContract04OpenOperation.Close(Resource: TObject);
begin
end;

constructor TPraxoContract04Lease.Create(ATimeoutMs: Integer;
  AOperation: TPraxoContract04OpenOperation);
begin
  inherited Create;
  CleanupTimeoutMs := ATimeoutMs;
  Operation := AOperation;
  Resource := nil;
  OpenFailed := False;
  OpenFinished := False;
  ReleaseRequested := False;
  CloseStarted := False;
  CloseFinished := False;
  CloseFailed := False;
  Lock := TCriticalSection.Create;
  CloseWorker := nil;
end;

procedure TPraxoContract04Lease.StartCloseIfReadyLocked;
begin
  if (not ReleaseRequested) or (not OpenFinished) or CloseStarted then
    Exit;
  CloseStarted := True;
  if Resource = nil then
  begin
    CloseFinished := True;
    Exit;
  end;
  CloseWorker := TLeaseCloseWorker.Create(Self);
  CloseWorker.Start;
end;

procedure TPraxoContract04Lease.FinishOpen(Value: TObject; Failed: Boolean);
begin
  Lock.Enter;
  try
    if (not Failed) and (Value = nil) then
      Failed := True;
    Resource := Value;
    OpenFailed := Failed;
    OpenFinished := True;
    if Failed then
      ReleaseRequested := True;
    StartCloseIfReadyLocked;
  finally
    Lock.Leave;
  end;
end;

procedure TPraxoContract04Lease.RequestRelease;
begin
  Lock.Enter;
  try
    ReleaseRequested := True;
    StartCloseIfReadyLocked;
  finally
    Lock.Leave;
  end;
end;

procedure TPraxoContract04Lease.PerformClose;
var
  Failed: Boolean;
begin
  Failed := False;
  try
    if Resource <> nil then
      Operation.Close(Resource);
  except
    on E: Exception do
      Failed := True;
  end;
  Lock.Enter;
  try
    CloseFailed := Failed;
    CloseFinished := True;
  finally
    Lock.Leave;
  end;
end;

procedure TPraxoContract04Lease.ReleaseBounded;
var
  Deadline: QWord;
begin
  RequestRelease;
  Deadline := GetTickCount64 + QWord(CleanupTimeoutMs);
  while True do
  begin
    Lock.Enter;
    try
      if CloseFinished then
      begin
        if CloseFailed then
          raise EPraxoContract04CloseFailed.Create('candidate resource cleanup failed');
        Exit;
      end;
    finally
      Lock.Leave;
    end;
    if GetTickCount64 >= Deadline then
      raise EPraxoContract04CleanupTimeout.Create('cleanup timed out');
    Sleep(2);
  end;
end;

procedure TPraxoContract04Lease.Run;
begin
  ReleaseBounded;
end;

constructor TLeaseCloseWorker.Create(ALease: TPraxoContract04Lease);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FLease := ALease;
end;

procedure TLeaseCloseWorker.Execute;
begin
  FLease.PerformClose;
end;

constructor TLeaseOpenWorker.Create(ALease: TPraxoContract04Lease;
  AOperation: TPraxoContract04OpenOperation);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FLease := ALease;
  FOperation := AOperation;
end;

procedure TLeaseOpenWorker.Execute;
var
  Value: TObject;
  Failed: Boolean;
begin
  Value := nil;
  Failed := False;
  try
    Value := FOperation.Open;
    if Value = nil then
      Failed := True;
  except
    on E: EPraxoContract04PartialResource do
    begin
      Value := E.Resource;
      Failed := True;
    end;
    on E: Exception do
    begin
      Value := nil;
      Failed := True;
    end;
  end;
  FLease.FinishOpen(Value, Failed);
end;

constructor TPraxoContract04ReleaseState.Create;
begin
  inherited Create;
  Lock := TCriticalSection.Create;
  Done := False;
  TimedOut := False;
  HasError := False;
end;

procedure TPraxoContract04ReleaseState.RecordResult(IsTimeout, IsError: Boolean);
begin
  Lock.Enter;
  try
    TimedOut := IsTimeout;
    HasError := IsError;
    Done := True;
  finally
    Lock.Leave;
  end;
end;

function TPraxoContract04ReleaseState.IsDone: Boolean;
begin
  Lock.Enter;
  try
    Result := Done;
  finally
    Lock.Leave;
  end;
end;

function TPraxoContract04ReleaseState.IsTimeout: Boolean;
begin
  Lock.Enter;
  try
    Result := TimedOut;
  finally
    Lock.Leave;
  end;
end;

function TPraxoContract04ReleaseState.HasErr: Boolean;
begin
  Lock.Enter;
  try
    Result := HasError;
  finally
    Lock.Leave;
  end;
end;

constructor TReleaseEntryWorker.Create(ACloser: TPraxoContract04Closer;
  AState: TPraxoContract04ReleaseState);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FCloser := ACloser;
  FState := AState;
end;

procedure TReleaseEntryWorker.Execute;
begin
  try
    FCloser.Run;
  except
    on E: EPraxoContract04CleanupTimeout do
    begin
      FState.RecordResult(True, False);
      Exit;
    end;
    on E: Exception do
    begin
      FState.RecordResult(False, True);
      Exit;
    end;
  end;
  FState.RecordResult(False, False);
end;

constructor TPraxoContract04ResourceLifetime.Create(ACleanupTimeoutMs: Integer);
begin
  inherited Create;
  if ACleanupTimeoutMs <= 0 then
    raise Exception.Create('cleanupTimeout must be positive');
  FCleanupTimeoutMs := ACleanupTimeoutMs;
  FLock := TCriticalSection.Create;
  FReleasing := False;
  FReleased := False;
  FReleaseCache := nil;
end;

procedure TPraxoContract04ResourceLifetime.Own(const Path: UTF8String;
  Closer: TPraxoContract04Closer);
var
  Index: Integer;
begin
  FLock.Enter;
  try
    if FReleasing then
      raise Exception.Create('candidate cleanup has already started');
    Index := Length(FPaths);
    SetLength(FPaths, Index + 1);
    SetLength(FClosers, Index + 1);
    SetLength(FAttempted, Index + 1);
    FPaths[Index] := Path;
    FClosers[Index] := Closer;
    FAttempted[Index] := False;
  finally
    FLock.Leave;
  end;
end;

function TPraxoContract04ResourceLifetime.OpenOwned(const Path: UTF8String;
  OpenTimeoutMs: Integer; Operation: TPraxoContract04OpenOperation;
  const FailureStage, FailureCode: UTF8String): TObject;
var
  Lease: TPraxoContract04Lease;
  Worker: TLeaseOpenWorker;
  Deadline: QWord;
  Finished, OpenFailed, TimedOut: Boolean;
  Diagnostic: TPraxoContract04Diagnostics;
  Resource: TObject;
begin
  if OpenTimeoutMs <= 0 then
  begin
    SetLength(Diagnostic, 1);
    Diagnostic[0].Stage := FailureStage;
    Diagnostic[0].Code := FailureCode;
    Diagnostic[0].Path := Path;
    Diagnostic[0].Message := 'candidate preparation bounds are unavailable';
    raise EPraxoContract04Config.CreateConfig(Diagnostic);
  end;
  Lease := TPraxoContract04Lease.Create(FCleanupTimeoutMs, Operation);
  Own(Path, Lease);
  Worker := TLeaseOpenWorker.Create(Lease, Operation);
  Worker.Start;
  Deadline := GetTickCount64 + QWord(OpenTimeoutMs);
  Finished := False;
  while GetTickCount64 < Deadline do
  begin
    Lease.Lock.Enter;
    try
      if Lease.OpenFinished then
      begin
        Finished := True;
      end;
    finally
      Lease.Lock.Leave;
    end;
    if Finished then
      Break;
    Sleep(2);
  end;
  if not Finished then
  begin
    Lease.Lock.Enter;
    try
      Finished := Lease.OpenFinished;
    finally
      Lease.Lock.Leave;
    end;
  end;
  if not Finished then
  begin
    Lease.RequestRelease;
    SetLength(Diagnostic, 1);
    Diagnostic[0].Stage := FailureStage;
    Diagnostic[0].Code := FailureCode;
    Diagnostic[0].Path := Path;
    Diagnostic[0].Message := 'candidate resource preparation timed out';
    raise EPraxoContract04Config.CreateConfig(Diagnostic);
  end;
  Worker.WaitFor;
  Worker.Free;
  Lease.Lock.Enter;
  try
    Resource := Lease.Resource;
    OpenFailed := Lease.OpenFailed;
  finally
    Lease.Lock.Leave;
  end;
  if OpenFailed or (Resource = nil) then
  begin
    Lease.RequestRelease;
    SetLength(Diagnostic, 1);
    Diagnostic[0].Stage := FailureStage;
    Diagnostic[0].Code := FailureCode;
    Diagnostic[0].Path := Path;
    Diagnostic[0].Message := 'candidate resource preparation failed';
    raise EPraxoContract04Config.CreateConfig(Diagnostic);
  end;
  Result := Resource;
end;

function TPraxoContract04ResourceLifetime.Release: TPraxoContract04Diagnostics;
var
  Index, DiagnosticCount: Integer;
  Already, Done: Boolean;
  State: TPraxoContract04ReleaseState;
  Worker: TReleaseEntryWorker;
  Deadline: QWord;
  Closer: TPraxoContract04Closer;
  Path: UTF8String;
  Diagnostic: TPraxoContract04Diagnostic;

  procedure AddCleanupDiagnostic(const Code: UTF8String; const PathText: UTF8String);
  begin
    SetLength(FReleaseCache, Length(FReleaseCache) + 1);
    FReleaseCache[High(FReleaseCache)].Stage := 'binding';
    FReleaseCache[High(FReleaseCache)].Code := Code;
    FReleaseCache[High(FReleaseCache)].Path := PathText;
    FReleaseCache[High(FReleaseCache)].Message := PraxoContract04CleanupMessage;
  end;

begin
  FLock.Enter;
  try
    if FReleased then
    begin
      SetLength(Result, Length(FReleaseCache));
      for Index := 0 to High(FReleaseCache) do
        Result[Index] := FReleaseCache[Index];
      Exit;
    end;
    FReleasing := True;
    FReleased := True;
  finally
    FLock.Leave;
  end;
  FReleaseCache := nil;
  for Index := High(FPaths) downto 0 do
  begin
    FLock.Enter;
    try
      Already := FAttempted[Index];
      FAttempted[Index] := True;
      Closer := FClosers[Index];
      Path := FPaths[Index];
    finally
      FLock.Leave;
    end;
    if Already then
      Continue;
    State := TPraxoContract04ReleaseState.Create;
    Worker := TReleaseEntryWorker.Create(Closer, State);
    Worker.Start;
    Deadline := GetTickCount64 + QWord(FCleanupTimeoutMs);
    while GetTickCount64 < Deadline do
    begin
      if State.IsDone then
        Break;
      Sleep(2);
    end;
    Done := State.IsDone;
    if not Done then
      AddCleanupDiagnostic(PraxoContract04CleanupIncomplete, Path)
    else if State.IsTimeout then
      AddCleanupDiagnostic(PraxoContract04CleanupIncomplete, Path)
    else if State.HasErr then
      AddCleanupDiagnostic(PraxoContract04CleanupFailed, Path);
    if Done then
    begin
      Worker.WaitFor;
      Worker.Free;
    end;
  end;
  DiagnosticCount := Length(FReleaseCache);
  SetLength(Result, DiagnosticCount);
  for Index := 0 to DiagnosticCount - 1 do
    Result[Index] := FReleaseCache[Index];
  Diagnostic.Stage := '';
  if Diagnostic.Stage = '' then ;
end;

initialization
  IsMultiThread := True;
end.
