unit praxo_candidate_controls;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo_agent, praxo_candidate_types;

type
  TPraxoCandidateInterruptOutcome = record
    Skip: Boolean;
    Edited: Boolean;
    Content: UTF8String;
  end;
  TDeltaForward = class
  public
    Target: TPraxoAgentDeltaHook;
    procedure Deliver(const Delta: UTF8String);
  end;

procedure PraxoCandidateEmitSink(Host: TPraxoAgentHost; const EventType: UTF8String;
  Data: TJSONObject);
procedure PraxoCandidateEmitFailure(Host: TPraxoAgentHost; E: Exception);
procedure PraxoCandidateEmitToolData(Host: TPraxoAgentHost; const EventType, Name: UTF8String;
  Arguments: TJSONObject);
procedure PraxoCandidateAuthorize(const Options: TPraxoCandidateOptions;
  const Kind, ToolName: UTF8String; Arguments: TJSONObject);
function PraxoCandidateInterruptEnabled(const Name: UTF8String;
  const Names: TPraxoAgentStringArray): Boolean;
function PraxoCandidateApplyInterrupt(Host: TPraxoAgentHost; const Options: TPraxoCandidateOptions;
  const RunId, SessionId, CallId, Name: UTF8String; CurrentArgs: TJSONObject;
  out NewArgs: TJSONObject): TPraxoCandidateInterruptOutcome;
function PraxoCandidateModelString(Obj: TJSONObject; const Name, Operation: UTF8String): UTF8String;
function PraxoCandidateModelTokens(Obj: TJSONObject; const Name, Operation: UTF8String): Int64;

implementation

uses praxo, praxo_candidate_errors;

procedure TDeltaForward.Deliver(const Delta: UTF8String);
begin
  if Assigned(Target) then
    try
      Target(Delta);
    except
      on E: Exception do
        if E is EPraxoCandidateFailure then
          raise
        else
          PraxoCandidateFailAt(E, 'stream.deliver');
    end;
end;

procedure PraxoCandidateEmitSink(Host: TPraxoAgentHost; const EventType: UTF8String;
  Data: TJSONObject);
begin
  try
    Host.EmitEvent(EventType, Data);
  except
    on E: Exception do
      if E is EPraxoCandidateFailure then
        raise
      else
        PraxoCandidateFailAt(E, 'sink.emit');
  end;
end;

procedure PraxoCandidateEmitFailure(Host: TPraxoAgentHost; E: Exception);
var
  Data: TJSONObject;
begin
  Data := PraxoCandidateProject(E);
  try
    try
      Host.EmitEvent('run.failed', Data);
    except
    end;
  finally
    Data.Free;
  end;
end;

procedure PraxoCandidateEmitToolData(Host: TPraxoAgentHost; const EventType, Name: UTF8String;
  Arguments: TJSONObject);
var
  Data: TJSONObject;
begin
  Data := TJSONObject.Create;
  try
    Data.Add('name', Name);
    Data.Add('arguments', Arguments.Clone);
    PraxoCandidateEmitSink(Host, EventType, Data);
  finally
    Data.Free;
  end;
end;

procedure PraxoCandidateAuthorize(const Options: TPraxoCandidateOptions;
  const Kind, ToolName: UTF8String; Arguments: TJSONObject);
var
  Allowed: Boolean;
begin
  if Assigned(Options.Authorize) then
  begin
    try
      Allowed := Options.Authorize(Kind, ToolName, Arguments);
    except
      on E: Exception do
        if E is EPraxoCandidateFailure then
          raise
        else
          PraxoCandidateFailAt(E, 'policy.authorize');
    end;
    if not Allowed then
      PraxoCandidateFailCode('AGENT_POLICY_DENIED', 'governance', 'policy.authorize',
        'agent: ' + Kind + ' denied');
  end
  else if Assigned(Options.Policy) then
  begin
    try
      Allowed := Options.Policy(Kind);
    except
      on E: Exception do
        if E is EPraxoCandidateFailure then
          raise
        else
          PraxoCandidateFailAt(E, 'policy.authorize');
    end;
    if not Allowed then
      PraxoCandidateFailCode('AGENT_POLICY_DENIED', 'governance', 'policy.authorize',
        'agent: ' + Kind + ' denied');
  end;
end;

function PraxoCandidateInterruptEnabled(const Name: UTF8String;
  const Names: TPraxoAgentStringArray): Boolean;
var
  I: Integer;
begin
  for I := Low(Names) to High(Names) do
    if Names[I] = Name then
      Exit(True);
  Result := False;
end;

function PraxoCandidateApplyInterrupt(Host: TPraxoAgentHost;
  const Options: TPraxoCandidateOptions; const RunId, SessionId, CallId, Name: UTF8String;
  CurrentArgs: TJSONObject; out NewArgs: TJSONObject): TPraxoCandidateInterruptOutcome;
var
  Interrupt: TPraxoAgentInterrupt;
  Decision: TPraxoAgentDecision;
  StrData: TJSONString;
begin
  Result.Skip := False;
  Result.Edited := False;
  Result.Content := '';
  NewArgs := nil;
  if not PraxoCandidateInterruptEnabled(Name, Options.InterruptOn) then
    Exit;
  if (not Assigned(Options.OnInterruptDecision)) and (not Assigned(Options.OnInterrupt)) then
    PraxoCandidateFailCode('AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide',
      'agent: approval handler not configured: ' + Name);
  PraxoCandidateEmitToolData(Host, 'tool.interrupt', Name, CurrentArgs);
  Interrupt.RunId := RunId;
  Interrupt.SessionId := SessionId;
  Interrupt.CallId := CallId;
  Interrupt.Name := Name;
  Interrupt.Arguments := CurrentArgs;
  if Assigned(Options.OnInterruptDecision) then
  begin
    try
      Decision := Options.OnInterruptDecision(Interrupt);
    except
      on E: Exception do
        if E is EPraxoCandidateFailure then
          raise
        else
          PraxoCandidateFailAt(E, 'approval.decide');
    end;
    if Decision.Action = PraxoInterruptApprove then
      Exit;
    if Decision.Action = PraxoInterruptEdit then
    begin
      if (not Decision.HasArguments) or (Decision.Arguments = nil) or
        (Decision.Arguments.JSONType <> jtObject) then
        PraxoCandidateFailCode('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide',
          'agent: edit requires arguments');
      NewArgs := TJSONObject(Decision.Arguments.Clone);
      Result.Edited := True;
      Exit;
    end;
    if Decision.Action = PraxoInterruptReject then
      PraxoCandidateFailCode('AGENT_APPROVAL_DENIED', 'governance', 'approval.decide',
        'agent: tool call denied by approval: ' + Name);
    if Decision.Action = PraxoInterruptRespond then
    begin
      StrData := TJSONString.Create(Decision.Response);
      try
        Result.Content := PraxoEncodeJSON(StrData);
      finally
        StrData.Free;
      end;
      Result.Skip := True;
      Exit;
    end;
    PraxoCandidateFailCode('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide',
      'agent: invalid interrupt decision: ' + Decision.Action);
  end;
  try
    if not Options.OnInterrupt(Interrupt) then
      PraxoCandidateFailCode('AGENT_APPROVAL_DENIED', 'governance', 'approval.decide',
        'agent: tool call denied by approval: ' + Name);
  except
    on E: EPraxoCandidateFailure do
      raise;
    on E: Exception do
      PraxoCandidateFailAt(E, 'approval.decide');
  end;
end;

function PraxoCandidateModelString(Obj: TJSONObject; const Name, Operation: UTF8String): UTF8String;
var
  V: TJSONData;
begin
  V := Obj.Find(Name);
  if (V = nil) or (V.JSONType <> jtString) then
    PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation, 'invalid model response');
  Result := V.AsString;
end;

function PraxoCandidateModelTokens(Obj: TJSONObject; const Name, Operation: UTF8String): Int64;
var
  V: TJSONData;
begin
  V := Obj.Find(Name);
  if V = nil then
    Exit(0);
  if (V.JSONType <> jtNumber) or (V.AsFloat < 0) or
    (V.AsFloat >= 9223372036854775808.0) or (Frac(V.AsFloat) <> 0) then
    PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation, 'invalid token count');
  Result := V.AsInt64;
end;

end.
