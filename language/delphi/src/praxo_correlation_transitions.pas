unit praxo_correlation_transitions;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation;

function PraxoCorrelationValidateSnapshot(
  const Snapshot: TPraxoCorrelationSnapshot): TPraxoCorrelationSnapshot;
function PraxoCorrelationStartRun(HasParent: Boolean;
  const Parent: TPraxoCorrelationSnapshot; const RunId: UTF8String;
  const SessionId: UTF8String; HasSessionId: Boolean;
  const Host: TPraxoCorrelationHostContext): TPraxoCorrelationSnapshot;
function PraxoCorrelationStartAction(const Snapshot: TPraxoCorrelationSnapshot;
  const ActionId: UTF8String): TPraxoCorrelationSnapshot;
function PraxoCorrelationStartAttempt(const Snapshot: TPraxoCorrelationSnapshot;
  const AttemptId: UTF8String): TPraxoCorrelationSnapshot;
function PraxoCorrelationAuthorizeRetry(
  const Input: TPraxoCorrelationRetryInput): TPraxoCorrelationRetryDecision;
function PraxoCorrelationResumeRun(const Previous: TPraxoCorrelationSnapshot;
  const NewRunId: UTF8String; HasCheckpointRef: Boolean;
  const CheckpointRef: TPraxoCorrelationRef; const Relation: UTF8String;
  HasHostScopeRef: Boolean;
  const HostScopeRef: TPraxoCorrelationRef): TPraxoCorrelationSnapshot;
function PraxoCorrelationAddCausalLink(const Snapshot: TPraxoCorrelationSnapshot;
  const Link: TPraxoCorrelationLink;
  Untrusted: Boolean = False): TPraxoCorrelationSnapshot;
function PraxoCorrelationAddDomainRef(const Snapshot: TPraxoCorrelationSnapshot;
  const Ref: TPraxoCorrelationRef;
  Untrusted: Boolean = False): TPraxoCorrelationSnapshot;

implementation

function ValidateTyped(const Snapshot: TPraxoCorrelationSnapshot;
  Untrusted: Boolean = False): TPraxoCorrelationSnapshot;
var
  Obj: TJSONObject;
begin
  Obj := PraxoCorrelationSnapshotToJSON(Snapshot);
  try
    Result := PraxoCorrelationSnapshotFromJSON(Obj, Untrusted);
  finally
    Obj.Free;
  end;
end;

function PraxoCorrelationValidateSnapshot(
  const Snapshot: TPraxoCorrelationSnapshot): TPraxoCorrelationSnapshot;
begin
  Result := ValidateTyped(Snapshot, False);
end;

function ValidateHostRef(HasRef: Boolean; const Ref: TPraxoCorrelationRef;
  const AllowedType: UTF8String; out Validated: TPraxoCorrelationRef): Boolean;
var
  Obj: TJSONObject;
begin
  Result := HasRef;
  if not HasRef then
  begin
    Validated := PraxoCorrelationMakeRef('', '', '', '');
    Exit;
  end;
  Obj := PraxoCorrelationRefToJSON(Ref);
  try
    Validated := PraxoCorrelationValidateRef(Obj, AllowedType, False);
  finally
    Obj.Free;
  end;
end;

function PraxoCorrelationStartRun(HasParent: Boolean;
  const Parent: TPraxoCorrelationSnapshot; const RunId: UTF8String;
  const SessionId: UTF8String; HasSessionId: Boolean;
  const Host: TPraxoCorrelationHostContext): TPraxoCorrelationSnapshot;
var
  ValidatedRunId: UTF8String;
  ScopeRef, CorrelationRef, SessionRef, ProcessRef: TPraxoCorrelationRef;
  HasScope, HasCorrelation, HasSessionRef, HasProcess: Boolean;
  P: TPraxoCorrelationSnapshot;
  RootId: UTF8String;
begin
  ValidatedRunId := PraxoCorrelationValidID(RunId);
  HasScope := ValidateHostRef(Host.HasScopeRef, Host.ScopeRef, 'scope',
    ScopeRef);
  HasCorrelation := ValidateHostRef(Host.HasCorrelationRef, Host.CorrelationRef,
    'correlation', CorrelationRef);
  HasSessionRef := ValidateHostRef(Host.HasSessionRef, Host.SessionRef,
    'session', SessionRef);
  HasProcess := ValidateHostRef(Host.HasProcessRef, Host.ProcessRef,
    'process', ProcessRef);
  Result := Default(TPraxoCorrelationSnapshot);
  Result.HasRunId := True;
  Result.RunId := ValidatedRunId;
  Result.HasRootRunId := True;
  Result.RootRunId := ValidatedRunId;
  if HasSessionId then
  begin
    Result.HasSessionId := True;
    Result.SessionId := SessionId;
  end;
  if HasParent then
  begin
    P := ValidateTyped(Parent, False);
    if not P.HasRunId then
      PraxoCorrelationRaiseInvalid('parent run has no runId');
    if P.RunId = ValidatedRunId then
      PraxoCorrelationRaiseInvalid('spawn runId must differ from parent runId');
    if P.HasRootRunId and (P.RootRunId <> '') then
      RootId := P.RootRunId
    else
      RootId := P.RunId;
    Result := Default(TPraxoCorrelationSnapshot);
    Result.HasRunId := True;
    Result.RunId := ValidatedRunId;
    Result.HasRootRunId := True;
    Result.RootRunId := RootId;
    Result.HasParentRunId := True;
    Result.ParentRunId := P.RunId;
    Result.HasScopeRef := P.HasScopeRef;
    Result.ScopeRef := P.ScopeRef;
    Result.HasCorrelationRef := P.HasCorrelationRef;
    Result.CorrelationRef := P.CorrelationRef;
    Result.HasProcessRef := P.HasProcessRef;
    Result.ProcessRef := P.ProcessRef;
    Result.HasSessionRef := P.HasSessionRef;
    Result.SessionRef := P.SessionRef;
    if HasSessionId then
    begin
      Result.HasSessionId := True;
      Result.SessionId := SessionId;
    end
    else if P.HasSessionId then
    begin
      Result.HasSessionId := True;
      Result.SessionId := P.SessionId;
    end;
  end;
  if HasScope then
  begin
    Result.HasScopeRef := True;
    Result.ScopeRef := ScopeRef;
  end;
  if HasCorrelation then
  begin
    Result.HasCorrelationRef := True;
    Result.CorrelationRef := CorrelationRef;
  end;
  if HasSessionRef then
  begin
    Result.HasSessionRef := True;
    Result.SessionRef := SessionRef;
  end;
  if HasProcess then
  begin
    Result.HasProcessRef := True;
    Result.ProcessRef := ProcessRef;
  end;
  Result := ValidateTyped(Result, False);
end;

function PraxoCorrelationStartAction(const Snapshot: TPraxoCorrelationSnapshot;
  const ActionId: UTF8String): TPraxoCorrelationSnapshot;
begin
  Result := ValidateTyped(Snapshot, False);
  Result.HasActionId := True;
  Result.ActionId := PraxoCorrelationValidID(ActionId);
  Result.HasAttemptId := False;
  Result.AttemptId := '';
  Result := ValidateTyped(Result, False);
end;

function PraxoCorrelationStartAttempt(const Snapshot: TPraxoCorrelationSnapshot;
  const AttemptId: UTF8String): TPraxoCorrelationSnapshot;
var
  ValidatedAttempt: UTF8String;
begin
  Result := ValidateTyped(Snapshot, False);
  if (not Result.HasActionId) or (Result.ActionId = '') then
    PraxoCorrelationRaiseInvalid('attempt requires actionId');
  ValidatedAttempt := PraxoCorrelationValidID(AttemptId);
  if Result.HasAttemptId and (ValidatedAttempt = Result.AttemptId) then
    PraxoCorrelationRaiseInvalid('attemptId must be fresh per dispatch');
  Result.HasAttemptId := True;
  Result.AttemptId := ValidatedAttempt;
  Result := ValidateTyped(Result, False);
end;

function PraxoCorrelationAuthorizeRetry(
  const Input: TPraxoCorrelationRetryInput): TPraxoCorrelationRetryDecision;
begin
  if not PraxoCorrelationIsEffectCertainty(Input.EffectCertainty) then
    PraxoCorrelationRaiseInvalid('unknown effectCertainty');
  if Input.EffectCertainty = 'committed' then
  begin
    Result.AllowRetry := False;
    Result.Reason := 'committed-effect';
  end
  else if (Input.EffectCertainty = 'not-started') or
    (Input.EffectCertainty = 'proven-no-effect') then
  begin
    Result.AllowRetry := True;
    Result.Reason := 'no-effect-evidence';
  end
  else if Input.Reconciled and Input.EffectConfirmedAbsent then
  begin
    Result.AllowRetry := True;
    Result.Reason := 'reconciled-absent';
  end
  else if Input.Idempotent and Input.HasIdempotencyKey then
  begin
    Result.AllowRetry := True;
    Result.Reason := 'idempotency-key';
  end
  else
  begin
    Result.AllowRetry := False;
    Result.Reason := 'unknown-effect-no-idempotency';
  end;
end;

function ValidatedRefFromInput(const Ref: TPraxoCorrelationRef;
  const AllowedType: UTF8String): TPraxoCorrelationRef;
var
  Obj: TJSONObject;
begin
  Obj := PraxoCorrelationRefToJSON(Ref);
  try
    Result := PraxoCorrelationValidateRef(Obj, AllowedType, False);
  finally
    Obj.Free;
  end;
end;

function PraxoCorrelationResumeRun(const Previous: TPraxoCorrelationSnapshot;
  const NewRunId: UTF8String; HasCheckpointRef: Boolean;
  const CheckpointRef: TPraxoCorrelationRef; const Relation: UTF8String;
  HasHostScopeRef: Boolean;
  const HostScopeRef: TPraxoCorrelationRef): TPraxoCorrelationSnapshot;
var
  Prior: TPraxoCorrelationSnapshot;
  ValidatedRunId: UTF8String;
  PriorTarget: TPraxoCorrelationRef;
  CRef, SRef: TPraxoCorrelationRef;
  Link: TPraxoCorrelationLink;
begin
  Prior := ValidateTyped(Previous, False);
  if not Prior.HasRunId then
    PraxoCorrelationRaiseInvalid('previous run has no runId');
  ValidatedRunId := PraxoCorrelationValidID(NewRunId);
  if ValidatedRunId = Prior.RunId then
    PraxoCorrelationRaiseInvalid('resume must mint a new runId');
  if (Relation <> 'resume-of') and (Relation <> 'retry-of') then
    PraxoCorrelationRaiseInvalid('resume relation must be resume-of or retry-of');
  Result := Default(TPraxoCorrelationSnapshot);
  Result.HasRunId := True;
  Result.RunId := ValidatedRunId;
  Result.HasRootRunId := True;
  Result.RootRunId := ValidatedRunId;
  if Prior.HasSessionId then
  begin
    Result.HasSessionId := True;
    Result.SessionId := Prior.SessionId;
  end;
  if Prior.HasCorrelationRef then
  begin
    Result.HasCorrelationRef := True;
    Result.CorrelationRef := Prior.CorrelationRef;
  end;
  if Prior.HasProcessRef then
  begin
    Result.HasProcessRef := True;
    Result.ProcessRef := Prior.ProcessRef;
  end;
  PriorTarget := PraxoCorrelationMakeRef('praxo-core', 'run', Prior.RunId, '', True);
  Link.EdgeType := Relation;
  Link.Target := PriorTarget;
  SetLength(Result.CausalLinks, 1);
  Result.CausalLinks[0] := Link;
  if HasCheckpointRef then
  begin
    CRef := ValidatedRefFromInput(CheckpointRef, 'checkpoint');
    Result.HasCheckpointRef := True;
    Result.CheckpointRef := CRef;
    Link.EdgeType := Relation;
    Link.Target := CRef;
    SetLength(Result.CausalLinks, Length(Result.CausalLinks) + 1);
    Result.CausalLinks[High(Result.CausalLinks)] := Link;
  end;
  if HasHostScopeRef then
  begin
    SRef := ValidatedRefFromInput(HostScopeRef, 'scope');
    Result.HasScopeRef := True;
    Result.ScopeRef := SRef;
  end;
  Result := ValidateTyped(Result, False);
end;

function PraxoCorrelationAddCausalLink(const Snapshot: TPraxoCorrelationSnapshot;
  const Link: TPraxoCorrelationLink; Untrusted: Boolean): TPraxoCorrelationSnapshot;
var
  i: Integer;
  LinkData: TJSONObject;
  Item: TPraxoCorrelationLink;
begin
  Result := ValidateTyped(Snapshot, False);
  LinkData := PraxoCorrelationLinkToJSON(Link);
  try
    Item := PraxoCorrelationValidateLink(LinkData, Untrusted);
  finally
    LinkData.Free;
  end;
  for i := 0 to High(Result.CausalLinks) do
    if PraxoCorrelationLinkKeyEqual(Result.CausalLinks[i], Item) then
      Exit(ValidateTyped(Result, False));
  if Length(Result.CausalLinks) >= PraxoCorrelationMaxCausalLinks then
    PraxoCorrelationRaiseInvalid('causalLinks limit reached');
  SetLength(Result.CausalLinks, Length(Result.CausalLinks) + 1);
  Result.CausalLinks[High(Result.CausalLinks)] := Item;
  Result := ValidateTyped(Result, False);
end;

function PraxoCorrelationAddDomainRef(const Snapshot: TPraxoCorrelationSnapshot;
  const Ref: TPraxoCorrelationRef; Untrusted: Boolean): TPraxoCorrelationSnapshot;
var
  i: Integer;
  Obj: TJSONObject;
  Item: TPraxoCorrelationRef;
begin
  Result := ValidateTyped(Snapshot, False);
  Obj := PraxoCorrelationRefToJSON(Ref);
  try
    Item := PraxoCorrelationValidateRef(Obj, '', Untrusted);
  finally
    Obj.Free;
  end;
  for i := 0 to High(Result.DomainRefs) do
    if PraxoCorrelationRefKeyEqual(Result.DomainRefs[i], Item) then
    begin
      Result.DomainRefs[i].Verified :=
        Result.DomainRefs[i].Verified and Item.Verified;
      Exit(ValidateTyped(Result, False));
    end;
  if Length(Result.DomainRefs) >= PraxoCorrelationMaxDomainRefs then
    PraxoCorrelationRaiseInvalid('domainRefs limit reached');
  SetLength(Result.DomainRefs, Length(Result.DomainRefs) + 1);
  Result.DomainRefs[High(Result.DomainRefs)] := Item;
  Result := ValidateTyped(Result, False);
end;

end.
