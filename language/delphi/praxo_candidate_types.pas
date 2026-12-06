unit praxo_candidate_types;
{$mode objfpc}{$H+}

interface

uses praxo_agent;

const
  PraxoCandidateTargetSpecVersion = '0.3.0';

type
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
  end;

function PraxoCandidateOptionsNew: TPraxoCandidateOptions;
procedure PraxoCandidateAllRegisteredTools(const Registered: TPraxoAgentStringArray;
  out Scope: TPraxoAgentStringArray);
function PraxoCandidateEffectiveOptions(const Source: TPraxoCandidateOptions;
  out Effective: TPraxoCandidateOptions): UTF8String;

implementation

function CopyNames(const Source: TPraxoAgentStringArray): TPraxoAgentStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(Source));
  for I := Low(Source) to High(Source) do
    Result[I] := Source[I];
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
