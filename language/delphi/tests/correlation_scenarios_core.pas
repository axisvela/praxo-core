unit correlation_scenarios_core;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson;

function RunCoreScenario(const Scenario: UTF8String;
  Input: TJSONObject): TJSONObject;

implementation

uses
  praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation,
  praxo_correlation_transitions, praxo_correlation_context,
  praxo_correlation_observation, praxo_correlation_envelope,
  praxo_correlation_adopt, praxo_correlation_mapping,
  praxo_correlation_mapping_products, correlation_test_support,
  correlation_scenarios_helpers;

function ScenarioConcurrentRuns(Input: TJSONObject): TJSONObject;
var
  Rows: TJSONArray;
  Row: TJSONObject;
  Snapshot, Action, Attempt: TPraxoCorrelationSnapshot;
  RunIds, ActionIds, AttemptIds, Sessions: TJSONArray;
  i: Integer;
  Distinct: Boolean;
  function Duplicate(Arr: TJSONArray): Boolean;
  var
    a, b: Integer;
  begin
    for a := 0 to Arr.Count - 1 do
      for b := a + 1 to Arr.Count - 1 do
        if Arr.Items[a].AsString = Arr.Items[b].AsString then
          Exit(True);
    Result := False;
  end;
begin
  Rows := JsonFieldArr(Input, 'runs');
  RunIds := TJSONArray.Create;
  ActionIds := TJSONArray.Create;
  AttemptIds := TJSONArray.Create;
  Sessions := TJSONArray.Create;
  for i := 0 to Rows.Count - 1 do
  begin
    Row := TJSONObject(Rows.Items[i]);
    Snapshot := PraxoCorrelationStartRun(False,
      Default(TPraxoCorrelationSnapshot),
      CorrelationRequiredString(Row, 'id'),
      CorrelationRequiredString(Row, 'session'), True,
      Default(TPraxoCorrelationHostContext));
    Action := PraxoCorrelationStartAction(Snapshot,
      CorrelationRequiredString(Row, 'action'));
    Attempt := PraxoCorrelationStartAttempt(Action,
      CorrelationRequiredString(Row, 'attempt'));
    RunIds.Add(TJSONString.Create(Attempt.RunId));
    ActionIds.Add(TJSONString.Create(Attempt.ActionId));
    AttemptIds.Add(TJSONString.Create(Attempt.AttemptId));
    Sessions.Add(TJSONString.Create(Attempt.SessionId));
  end;
  Distinct := not Duplicate(RunIds) and not Duplicate(AttemptIds);
  Result := TJSONObject.Create;
  Result.Add('runIds', RunIds);
  Result.Add('actionIds', ActionIds);
  Result.Add('attemptIds', AttemptIds);
  Result.Add('sessions', Sessions);
  PraxoCorrelationAddBool(Result, 'distinct', Distinct);
end;

function ScenarioSameAction(Input: TJSONObject): TJSONObject;
var
  Snap, Action, First, Second: TPraxoCorrelationSnapshot;
  Link: TPraxoCorrelationLink;
  Attempts, Evaluations: TJSONArray;
  i: Integer;
begin
  Snap := NewRun('run-1');
  Action := PraxoCorrelationStartAction(Snap, 'action-1');
  First := PraxoCorrelationStartAttempt(Action, 'att-1');
  Link.EdgeType := 'evaluated-by';
  Link.Target := PraxoCorrelationMakeRef('aegivela', 'policyEvaluation', 'eval-1', '');
  First := PraxoCorrelationAddCausalLink(First, Link);
  Second := PraxoCorrelationStartAttempt(First, 'att-2');
  Link.EdgeType := 'evaluated-by';
  Link.Target := PraxoCorrelationMakeRef('aegivela', 'policyEvaluation', 'eval-2', '');
  Second := PraxoCorrelationAddCausalLink(Second, Link);
  Attempts := TJSONArray.Create;
  Attempts.Add(TJSONString.Create(First.AttemptId));
  Attempts.Add(TJSONString.Create(Second.AttemptId));
  Evaluations := TJSONArray.Create;
  for i := 0 to High(Second.CausalLinks) do
    Evaluations.Add(TJSONString.Create(Second.CausalLinks[i].Target.Id));
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'actionId', Second.ActionId);
  Result.Add('attemptIds', Attempts);
  Result.Add('evaluationIds', Evaluations);
end;

function ScenarioDelegationFanIn(Input: TJSONObject): TJSONObject;
var
  Root, Child, Joined: TPraxoCorrelationSnapshot;
  Children: TJSONArray;
  ParentIds, RootIds, JoinTargets: TJSONArray;
  i: Integer;
  Link: TPraxoCorrelationLink;
begin
  Root := NewRun(CorrelationRequiredString(Input, 'root'));
  Children := JsonFieldArr(Input, 'children');
  ParentIds := TJSONArray.Create;
  RootIds := TJSONArray.Create;
  JoinTargets := TJSONArray.Create;
  Joined := Root;
  for i := 0 to Children.Count - 1 do
  begin
    Child := PraxoCorrelationStartRun(True, Root,
      TJSONString(Children.Items[i]).AsString, '', False,
      Default(TPraxoCorrelationHostContext));
    ParentIds.Add(TJSONString.Create(Child.ParentRunId));
    RootIds.Add(TJSONString.Create(Child.RootRunId));
    Link.EdgeType := 'links-run';
    Link.Target := PraxoCorrelationMakeRef('praxo-core', 'run', Child.RunId, '');
    Joined := PraxoCorrelationAddCausalLink(Joined, Link);
  end;
  for i := 0 to High(Joined.CausalLinks) do
    JoinTargets.Add(TJSONString.Create(Joined.CausalLinks[i].Target.Id));
  Result := TJSONObject.Create;
  Result.Add('parentRunIds', ParentIds);
  Result.Add('rootRunIds', RootIds);
  Result.Add('joinTargets', JoinTargets);
end;

function ScenarioWorkerRetryResume(Input: TJSONObject): TJSONObject;
var
  Parent, Adopted, Action, Attempt, Resumed: TPraxoCorrelationSnapshot;
  Encoded: UTF8String;
  Options: TPraxoCorrelationAdoptOptions;
  LinkTypes, ResumedTypes: TJSONArray;
  i: Integer;
begin
  Parent := Default(TPraxoCorrelationSnapshot);
  Parent.HasRunId := True; Parent.RunId := 'run-parent';
  Parent.HasRootRunId := True; Parent.RootRunId := 'run-parent';
  Parent.HasSessionId := True; Parent.SessionId := 'sess-1';
  Parent.HasScopeRef := True;
  Parent.ScopeRef := PraxoCorrelationMakeRef('host', 'scope', 'scope-1', '', True);
  Parent.HasAttemptId := True; Parent.AttemptId := 'attempt-old';
  Encoded := PraxoCorrelationEncodeWorker(Parent);
  Options := PraxoCorrelationAdoptOptionsNew;
  Adopted := PraxoCorrelationAdoptWorkerContext(Encoded, 'run-worker', Options);
  Action := PraxoCorrelationStartAction(Adopted, 'action-worker');
  Attempt := PraxoCorrelationStartAttempt(Action, 'att-worker');
  Resumed := PraxoCorrelationResumeRun(Attempt, 'run-worker-resumed', True,
    PraxoCorrelationMakeRef('store', 'checkpoint', 'ckpt-w', ''),
    'resume-of', False, PraxoCorrelationMakeRef('', '', '', ''));
  LinkTypes := TJSONArray.Create;
  for i := 0 to High(Adopted.CausalLinks) do
    LinkTypes.Add(TJSONString.Create(Adopted.CausalLinks[i].EdgeType));
  ResumedTypes := TJSONArray.Create;
  for i := 0 to High(Resumed.CausalLinks) do
    ResumedTypes.Add(TJSONString.Create(Resumed.CausalLinks[i].EdgeType));
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'localRun', Adopted.RunId);
  PraxoCorrelationAddString(Result, 'localRoot', Adopted.RootRunId);
  PraxoCorrelationAddBool(Result, 'attemptIdPreserved', Adopted.HasAttemptId);
  Result.Add('linkTypes', LinkTypes);
  PraxoCorrelationAddString(Result, 'resumedRun', Resumed.RunId);
  Result.Add('resumedTypes', ResumedTypes);
  PraxoCorrelationAddBool(Result, 'oldAttemptVisible', Resumed.HasAttemptId);
end;

function ScenarioHumanVsPolicy(Input: TJSONObject): TJSONObject;
var
  Snap: TPraxoCorrelationSnapshot;
  Link: TPraxoCorrelationLink;
  LinkTypes, TargetTypes: TJSONArray;
  i: Integer;
begin
  Snap := NewRun('run-1');
  Link.EdgeType := 'authorized-by';
  Link.Target := PraxoCorrelationMakeRef('aegivela', 'policyDecision', 'dec-1', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Link.EdgeType := 'approved-by';
  Link.Target := PraxoCorrelationMakeRef('symbivela', 'approval', 'appr-1', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Link.EdgeType := 'human-decided-by';
  Link.Target := PraxoCorrelationMakeRef('symbivela', 'humanDecision', 'hd-1', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  LinkTypes := TJSONArray.Create;
  TargetTypes := TJSONArray.Create;
  for i := 0 to High(Snap.CausalLinks) do
  begin
    LinkTypes.Add(TJSONString.Create(Snap.CausalLinks[i].EdgeType));
    TargetTypes.Add(TJSONString.Create(Snap.CausalLinks[i].Target.RefType));
  end;
  Result := TJSONObject.Create;
  Result.Add('linkTypes', LinkTypes);
  Result.Add('targetTypes', TargetTypes);
end;

function ScenarioEffectUnknown(Input: TJSONObject): TJSONObject;
var
  Inp: TPraxoCorrelationRetryInput;
begin
  Result := TJSONObject.Create;
  Inp := Default(TPraxoCorrelationRetryInput);
  Inp.EffectCertainty := 'unknown';
  Result.Add('unknown', PraxoCorrelationRetryDecisionToJSON(
    PraxoCorrelationAuthorizeRetry(Inp)));
  Inp := Default(TPraxoCorrelationRetryInput);
  Inp.EffectCertainty := 'unknown';
  Inp.Reconciled := True;
  Inp.EffectConfirmedAbsent := True;
  Result.Add('reconciled', PraxoCorrelationRetryDecisionToJSON(
    PraxoCorrelationAuthorizeRetry(Inp)));
  Inp := Default(TPraxoCorrelationRetryInput);
  Inp.EffectCertainty := 'committed';
  Result.Add('committed', PraxoCorrelationRetryDecisionToJSON(
    PraxoCorrelationAuthorizeRetry(Inp)));
end;

function ScenarioOtelOff(Input: TJSONObject): TJSONObject;
var
  Headers: TJSONObject;
  Snap: TPraxoCorrelationSnapshot;
  Link: TPraxoCorrelationLink;
  Code: UTF8String;
begin
  Headers := TJSONObject.Create;
  PraxoCorrelationAddString(Headers, 'baggage', 'tenant=secret');
  try
    try
      PraxoCorrelationDecodeObservation(Headers).Free;
      Code := 'ok';
    except
      on E: EPraxoCorrelationError do Code := E.Code;
    end;
  finally
    Headers.Free;
  end;
  Snap := NewRun('run-1');
  Link.EdgeType := 'observes';
  Link.Target := PraxoCorrelationMakeRef('kelivela', 'receipt', 'r-1', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'missingTrace', Code);
  AddInt(Result, 'linkCount', Length(Snap.CausalLinks));
  PraxoCorrelationAddBool(Result, 'observationRequired', False);
end;

function ScenarioForgedIdentity(Input: TJSONObject): TJSONObject;
var
  Obj, Headers: TJSONObject;
  CodeUnknown, CodeMissing: UTF8String;
  Ref: TPraxoCorrelationRef;
  Decoded: TJSONObject;
  BaggageDropped: Boolean;
begin
  Obj := TJSONObject.Create;
  PraxoCorrelationAddString(Obj, 'runId', 'run-1');
  PraxoCorrelationAddString(Obj, 'tenantId', 'forged');
  try
    try
      PraxoCorrelationValidateSnapshotJSON(Obj, False).Free;
      CodeUnknown := 'ok';
    except
      on E: EPraxoCorrelationError do CodeUnknown := E.Code;
    end;
  finally
    Obj.Free;
  end;
  Headers := TJSONObject.Create;
  PraxoCorrelationAddString(Headers, 'traceparent',
    '00-' + StringOfChar('0', 32) + '-' + StringOfChar('1', 16) + '-01');
  try
    try
      PraxoCorrelationDecodeObservation(Headers).Free;
      CodeMissing := 'ok';
    except
      on E: EPraxoCorrelationError do CodeMissing := E.Code;
    end;
  finally
    Headers.Free;
  end;
  Obj := TJSONObject.Create;
  PraxoCorrelationAddString(Obj, 'source', 'host');
  PraxoCorrelationAddString(Obj, 'type', 'scope');
  PraxoCorrelationAddString(Obj, 'id', 'scope-1');
  PraxoCorrelationAddBool(Obj, 'verified', True);
  try
    Ref := PraxoCorrelationValidateRef(Obj, '', True);
  finally
    Obj.Free;
  end;
  Headers := TJSONObject.Create;
  PraxoCorrelationAddString(Headers, 'traceparent',
    '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01');
  PraxoCorrelationAddString(Headers, 'baggage', 'tenant=forged');
  try
    Decoded := PraxoCorrelationDecodeObservation(Headers);
  finally
    Headers.Free;
  end;
  try
    BaggageDropped := not PraxoCorrelationHasField(Decoded, 'baggage');
  finally
    Decoded.Free;
  end;
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'unknownField', CodeUnknown);
  PraxoCorrelationAddString(Result, 'forgedTrace', CodeMissing);
  PraxoCorrelationAddBool(Result, 'verified', Ref.Verified);
  PraxoCorrelationAddBool(Result, 'baggageDropped', BaggageDropped);
end;

function ScenarioDuplicateEvents(Input: TJSONObject): TJSONObject;
var
  Snap: TPraxoCorrelationSnapshot;
  Link: TPraxoCorrelationLink;
  Ref: TPraxoCorrelationRef;
  DuplicateLinks, DuplicateRefs: Integer;
begin
  Snap := NewRun('run-1');
  Link.EdgeType := 'observes';
  Link.Target := PraxoCorrelationMakeRef('kelivela', 'receipt', 'r-1', '');
  Ref := PraxoCorrelationMakeRef('ontovela', 'assertion', 'a-1', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Snap := PraxoCorrelationAddDomainRef(Snap, Ref);
  Snap := PraxoCorrelationAddDomainRef(Snap, Ref);
  DuplicateLinks := Length(Snap.CausalLinks);
  DuplicateRefs := Length(Snap.DomainRefs);
  Link.EdgeType := 'observes';
  Link.Target := PraxoCorrelationMakeRef('ontovela', 'assertion', 'a-late', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Result := TJSONObject.Create;
  AddInt(Result, 'duplicateLinks', DuplicateLinks);
  AddInt(Result, 'duplicateRefs', DuplicateRefs);
  AddInt(Result, 'afterLateLink', Length(Snap.CausalLinks));
end;

function ScenarioKelivelaCancel(Input: TJSONObject): TJSONObject;
var
  RecordObj, Mapped, EffectRef: TJSONObject;
begin
  RecordObj := MapOntovelaEffectRecord;
  try
    Mapped := PraxoCorrelationMapOntovelaEffect(RecordObj);
  finally
    RecordObj.Free;
  end;
  try
    EffectRef := JsonFieldObj(Mapped, 'effectRef');
    Result := TJSONObject.Create;
    PraxoCorrelationAddString(Result, 'stateKind',
      JsonFieldString(Mapped, 'stateKind'));
    PraxoCorrelationAddString(Result, 'effectType',
      JsonFieldString(EffectRef, 'type'));
    PraxoCorrelationAddBool(Result, 'reportedStopped', False);
  finally
    Mapped.Free;
  end;
end;

function RunCoreScenario(const Scenario: UTF8String;
  Input: TJSONObject): TJSONObject;
begin
  if Scenario = 'concurrent_runs' then Exit(ScenarioConcurrentRuns(Input));
  if Scenario = 'same_action' then Exit(ScenarioSameAction(Input));
  if Scenario = 'delegation_fan_in' then Exit(ScenarioDelegationFanIn(Input));
  if Scenario = 'worker_retry_resume' then
    Exit(ScenarioWorkerRetryResume(Input));
  if Scenario = 'human_vs_policy' then Exit(ScenarioHumanVsPolicy(Input));
  if Scenario = 'effect_unknown' then Exit(ScenarioEffectUnknown(Input));
  if Scenario = 'otel_off' then Exit(ScenarioOtelOff(Input));
  if Scenario = 'forged_identity' then Exit(ScenarioForgedIdentity(Input));
  if Scenario = 'duplicate_events' then Exit(ScenarioDuplicateEvents(Input));
  if Scenario = 'kelivela_cancel' then Exit(ScenarioKelivelaCancel(Input));
  Result := nil;
end;

end.
