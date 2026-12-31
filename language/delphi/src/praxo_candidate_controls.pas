unit praxo_candidate_controls;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo_agent, praxo_candidate_types;

type
  TDeltaForward = class
  public
    Target: TPraxoAgentDeltaHook;
    procedure Deliver(const Delta: UTF8String);
  end;

procedure PraxoCandidateEmitSink(Host: TPraxoAgentHost; const EventType: UTF8String;
  Data: TJSONObject);
procedure PraxoCandidateEmitStream(const Options: TPraxoCandidateOptions;
  const RunId, SessionId, Kind: UTF8String; Step: Integer; Data: TJSONData);
procedure PraxoCandidateEmitToolData(Host: TPraxoAgentHost; const EventType, Name: UTF8String;
  Arguments: TJSONObject);
procedure PraxoCandidateAuthorize(const Options: TPraxoCandidateOptions;
  const Kind, ToolName: UTF8String; Arguments: TJSONObject);
function PraxoCandidateInterruptEnabled(const Name: UTF8String;
  const Names: TPraxoAgentStringArray): Boolean;
function PraxoCandidateApplyInterrupt(Host: TPraxoAgentHost;
  const Options: TPraxoCandidateOptions; const RunId, SessionId: UTF8String;
  Call: TPraxoEffectiveCall): Boolean;
function PraxoCandidateModelString(Obj: TJSONObject; const Name, Operation: UTF8String): UTF8String;
function PraxoCandidateModelTokens(Obj: TJSONObject; const Name, Operation: UTF8String): Int64;

implementation

uses praxo, praxo_candidate_errors, praxo_lifecycle;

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

procedure PraxoCandidateEmitStream(const Options: TPraxoCandidateOptions;
  const RunId, SessionId, Kind: UTF8String; Step: Integer; Data: TJSONData);
var
  Part: TPraxoStreamPart;
begin
  if not Assigned(Options.OnStream) then
    Exit;
  Part := PraxoStreamPartNew(RunId, SessionId, Kind, Step, Data, '');
  try
    Options.OnStream(Part);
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

procedure AuthorizeInner(const Options: TPraxoCandidateOptions;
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

procedure PraxoCandidateAuthorize(const Options: TPraxoCandidateOptions;
  const Kind, ToolName: UTF8String; Arguments: TJSONObject);
var Scope: TPraxoLifecycleScope;
begin
  Scope := TPraxoLifecycleScope.Create('policy.evaluate');
  try
    try AuthorizeInner(Options, Kind, ToolName, Arguments);
    except on E: Exception do begin Scope.Fail(E, 'policy.authorize'); raise end end;
  finally Scope.Free end;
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
  const Options: TPraxoCandidateOptions; const RunId, SessionId: UTF8String;
  Call: TPraxoEffectiveCall): Boolean;
var
  Interrupt: TPraxoAgentInterrupt;
  Decision: TPraxoAgentDecision;
  StrData: TJSONString;
  SnapshotJSON: UTF8String;
  InterruptArgs: TJSONObject;

  procedure EnsureUnchanged;
  begin
    if (PraxoEncodeJSON(Call.Arguments) <> SnapshotJSON) or
      (PraxoEncodeJSON(InterruptArgs) <> SnapshotJSON) then
      PraxoCandidateFailCode('AGENT_APPROVAL_DENIED', 'governance',
        'approval.decide', 'agent: tool call denied by approval: ' +
        Call.Name + ': arguments changed after approval');
  end;

begin
  Result := False;
  if not PraxoCandidateInterruptEnabled(Call.Name, Options.InterruptOn) then
    Exit;
  if (not Assigned(Options.OnInterruptDecision)) and (not Assigned(Options.OnInterrupt)) then
    PraxoCandidateFailCode('AGENT_INTERRUPT_UNHANDLED', 'configuration', 'approval.decide',
      'agent: approval handler not configured: ' + Call.Name);
  PraxoCandidateEmitToolData(Host, 'tool.interrupt', Call.Name, Call.Arguments);
  SnapshotJSON := PraxoEncodeJSON(Call.Arguments);
  InterruptArgs := TJSONObject(Call.Arguments.Clone);
  try
    Interrupt.RunId := RunId;
    Interrupt.SessionId := SessionId;
    Interrupt.CallId := Call.Id;
    Interrupt.Name := Call.Name;
    Interrupt.Arguments := InterruptArgs;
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
      EnsureUnchanged;
      if Decision.Action = PraxoInterruptApprove then
        Exit;
      if Decision.Action = PraxoInterruptEdit then
      begin
        if (not Decision.HasArguments) or (Decision.Arguments = nil) or
          (Decision.Arguments.JSONType <> jtObject) then
          PraxoCandidateFailCode('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide',
            'agent: edit requires arguments');
        Call.Arguments := TJSONObject(Decision.Arguments.Clone);
        Result := True;
        Exit;
      end;
      if Decision.Action = PraxoInterruptReject then
        PraxoCandidateFailCode('AGENT_APPROVAL_DENIED', 'governance', 'approval.decide',
          'agent: tool call denied by approval: ' + Call.Name);
      if Decision.Action = PraxoInterruptRespond then
      begin
        StrData := TJSONString.Create(Decision.Response);
        try
          Call.SkipContent := PraxoEncodeJSON(StrData);
        finally
          StrData.Free;
        end;
        Call.Skip := True;
        Exit;
      end;
      PraxoCandidateFailCode('AGENT_INTERRUPT_DECISION_INVALID', 'governance', 'approval.decide',
        'agent: invalid interrupt decision: ' + Decision.Action);
    end;
    try
      if not Options.OnInterrupt(Interrupt) then
        PraxoCandidateFailCode('AGENT_APPROVAL_DENIED', 'governance', 'approval.decide',
          'agent: tool call denied by approval: ' + Call.Name);
      EnsureUnchanged;
    except
      on E: EPraxoCandidateFailure do
        raise;
      on E: Exception do
        PraxoCandidateFailAt(E, 'approval.decide');
    end;
  finally
    InterruptArgs.Free;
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
