unit praxo_candidate_types;
{$mode objfpc}{$H+}

interface

uses fpjson, praxo_agent, praxo_execution, praxo_lifecycle;

const
  PraxoCandidateTargetSpecVersion = '0.3.0';

type
  TPraxoEffectiveCall = class;

  TPraxoModelInvoke = function(const Messages: TJSONArray;
    OnDelta: TPraxoAgentDeltaHook): TJSONObject of object;
  TPraxoModelMiddlewareHook = function(const Messages: TJSONArray;
    OnDelta: TPraxoAgentDeltaHook; const Next: TPraxoModelInvoke): TJSONObject of object;
  TPraxoBeforeRunHook = procedure(const RunId, SessionId: UTF8String) of object;
  TPraxoAfterRunHook = function(const RunId: UTF8String; Failed: Boolean;
    const PrimaryCode: UTF8String): UTF8String of object;
  TPraxoBeforeToolHook = procedure(Call: TPraxoEffectiveCall) of object;
  TPraxoCancelledHook = function: Boolean of object;
  TPraxoToolResultHook = procedure(const CallId, Name, ResultText: UTF8String;
    Failed: Boolean; const ErrorCode: UTF8String) of object;
  TPraxoDeliveryFailureHook = procedure(const EventType: UTF8String;
    Projection: TJSONObject) of object;

  TPraxoEffectiveCall = class
  private
    FArguments: TJSONObject;
    procedure SetArguments(Value: TJSONObject);
  public
    Id: UTF8String;
    Name: UTF8String;
    Skip: Boolean;
    SkipContent: UTF8String;
    constructor Create(const AId, AName: UTF8String; AArguments: TJSONObject);
    destructor Destroy; override;
    property Arguments: TJSONObject read FArguments write SetArguments;
  end;

  TPraxoMiddleware = record
    BeforeRun: TPraxoBeforeRunHook;
    AfterRun: TPraxoAfterRunHook;
    BeforeTool: TPraxoBeforeToolHook;
  end;

  TPraxoMiddlewareArray = array of TPraxoMiddleware;
  TPraxoModelMiddlewareArray = array of TPraxoModelMiddlewareHook;

  TPraxoCandidateOptions = record
    MaxSteps: Integer;
    MaxTokens: Int64;
    RequirePolicy: Boolean;
    Policy: TPraxoAgentPolicyHook;
    Authorize: TPraxoAgentAuthorizeHook;
    RequireToolScope: Boolean;
    HasToolScope: Boolean;
    AllowedTools: TPraxoAgentStringArray;
    AllowWithoutPolicy: Boolean;
    AllowAllRegisteredTools: Boolean;
    RegisteredTools: TPraxoAgentStringArray;
    StreamingSupported: Boolean;
    SessionId: UTF8String;
    InterruptOn: TPraxoAgentStringArray;
    OnInterruptDecision: TPraxoAgentDecisionHook;
    OnInterrupt: TPraxoAgentApprovalHook;
    OnDelta: TPraxoAgentDeltaHook;
    OnStream: TPraxoAgentStreamHook;
    Middleware: TPraxoMiddlewareArray;
    ModelMiddleware: TPraxoModelMiddlewareArray;
    Cancelled: TPraxoCancelledHook;
    OnToolResult: TPraxoToolResultHook;
    OnDeliveryFailure: TPraxoDeliveryFailureHook;
    HasDeadline: Boolean;
    DeadlineMs: Int64;
    OutcomeLedger: TPraxoOutcomeLedger;
    LifecycleObserver: TPraxoLifecycleObserver;
  end;

function PraxoCandidateOptionsNew: TPraxoCandidateOptions;
procedure PraxoCandidateAllRegisteredTools(const Registered: TPraxoAgentStringArray;
  out Scope: TPraxoAgentStringArray);
function PraxoCandidateEffectiveOptions(const Source: TPraxoCandidateOptions;
  out Effective: TPraxoCandidateOptions): UTF8String;

implementation

uses SysUtils;

function CopyNames(const Source: TPraxoAgentStringArray): TPraxoAgentStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Source));
  for I := Low(Source) to High(Source) do
    Result[I] := Source[I];
end;

function CopyMiddleware(const Source: TPraxoMiddlewareArray): TPraxoMiddlewareArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Source));
  for I := Low(Source) to High(Source) do
    Result[I] := Source[I];
end;

function CopyModelMiddleware(const Source: TPraxoModelMiddlewareArray):
  TPraxoModelMiddlewareArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Source));
  for I := Low(Source) to High(Source) do
    Result[I] := Source[I];
end;

constructor TPraxoEffectiveCall.Create(const AId, AName: UTF8String;
  AArguments: TJSONObject);
begin
  Id := AId;
  Name := AName;
  Skip := False;
  SkipContent := '';
  FArguments := AArguments;
end;

destructor TPraxoEffectiveCall.Destroy;
begin
  FArguments.Free;
  inherited Destroy;
end;

procedure TPraxoEffectiveCall.SetArguments(Value: TJSONObject);
begin
  if FArguments <> Value then
  begin
    FArguments.Free;
    FArguments := Value;
  end;
end;

function ValidateOptions(const Source: TPraxoCandidateOptions;
  out Effective: TPraxoCandidateOptions): UTF8String;
var
  I: Integer;
  HasPolicy: Boolean;
  Scope: TPraxoAgentStringArray;
begin
  HasPolicy := Assigned(Source.Policy) or Assigned(Source.Authorize);
  if (not HasPolicy) and ((not Source.AllowWithoutPolicy) or Source.RequirePolicy) then
    Exit('AGENT_POLICY_REQUIRED');
  if Source.AllowAllRegisteredTools and Source.HasToolScope then
    Exit('AGENT_INVALID_OPTIONS');
  if Source.HasToolScope then
  begin
    for I := Low(Source.AllowedTools) to High(Source.AllowedTools) do
      if Source.AllowedTools[I] = '' then
        Exit('AGENT_INVALID_OPTIONS');
    Scope := CopyNames(Source.AllowedTools);
  end
  else if Source.AllowAllRegisteredTools and (not Source.RequireToolScope) then
    Scope := CopyNames(Source.RegisteredTools)
  else
    Exit('AGENT_TOOL_SCOPE_REQUIRED');
  Effective := Source;
  Effective.HasToolScope := True;
  Effective.AllowedTools := Scope;
  Effective.AllowAllRegisteredTools := False;
  Effective.RegisteredTools := CopyNames(Source.RegisteredTools);
  Effective.InterruptOn := CopyNames(Source.InterruptOn);
  Effective.Middleware := CopyMiddleware(Source.Middleware);
  Effective.ModelMiddleware := CopyModelMiddleware(Source.ModelMiddleware);
  Result := '';
end;

function PraxoCandidateOptionsNew: TPraxoCandidateOptions;
begin
  Result.MaxSteps := 8;
  Result.MaxTokens := 0;
  Result.RequirePolicy := False;
  Result.Policy := nil;
  Result.Authorize := nil;
  Result.RequireToolScope := False;
  Result.HasToolScope := False;
  SetLength(Result.AllowedTools, 0);
  Result.AllowWithoutPolicy := False;
  Result.AllowAllRegisteredTools := False;
  SetLength(Result.RegisteredTools, 0);
  Result.StreamingSupported := True;
  Result.SessionId := 's1';
  SetLength(Result.InterruptOn, 0);
  Result.OnInterruptDecision := nil;
  Result.OnInterrupt := nil;
  Result.OnDelta := nil;
  Result.OnStream := nil;
  SetLength(Result.Middleware, 0);
  SetLength(Result.ModelMiddleware, 0);
  Result.Cancelled := nil;
  Result.OnToolResult := nil;
  Result.OnDeliveryFailure := nil;
  Result.HasDeadline := False;
  Result.DeadlineMs := 0;
  Result.OutcomeLedger := nil;
  Result.LifecycleObserver := nil;
end;

procedure PraxoCandidateAllRegisteredTools(const Registered: TPraxoAgentStringArray;
  out Scope: TPraxoAgentStringArray);
begin
  Scope := CopyNames(Registered);
end;

function PraxoCandidateEffectiveOptions(const Source: TPraxoCandidateOptions;
  out Effective: TPraxoCandidateOptions): UTF8String;
begin
  Result := ValidateOptions(Source, Effective);
end;

end.
