unit correlation_scenarios_model;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson;

function RunModelScenario(const Scenario: UTF8String;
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

function ScenarioCrossLanguageModel(Input: TJSONObject): TJSONObject;
var
  First, Second, ValidatedFirst, ValidatedSecond: TJSONObject;
  SnapFirst, SnapSecond: TPraxoCorrelationSnapshot;
  ProjFirst, ProjSecond: TJSONObject;
  CanonicalSame, ProjectionSame: Boolean;
begin
  First := TJSONObject.Create;
  PraxoCorrelationAddString(First, 'runId', 'run-1');
  PraxoCorrelationAddString(First, 'rootRunId', 'run-1');
  PraxoCorrelationAddString(First, 'sessionId', 's-1');
  Second := TJSONObject.Create;
  PraxoCorrelationAddString(Second, 'sessionId', 's-1');
  PraxoCorrelationAddString(Second, 'rootRunId', 'run-1');
  PraxoCorrelationAddString(Second, 'runId', 'run-1');
  try
    ValidatedFirst := PraxoCorrelationValidateSnapshotJSON(First, False);
    ValidatedSecond := PraxoCorrelationValidateSnapshotJSON(Second, False);
    try
      CanonicalSame := CorrelationCanonicalEqual(ValidatedFirst,
        ValidatedSecond);
    finally
      ValidatedFirst.Free;
      ValidatedSecond.Free;
    end;
    SnapFirst := PraxoCorrelationSnapshotFromJSON(First, False);
    SnapSecond := PraxoCorrelationSnapshotFromJSON(Second, False);
    ProjFirst := PraxoCorrelationProject(SnapFirst);
    ProjSecond := PraxoCorrelationProject(SnapSecond);
    try
      ProjectionSame := CorrelationCanonicalEqual(ProjFirst, ProjSecond);
    finally
      ProjFirst.Free;
      ProjSecond.Free;
    end;
  finally
    First.Free;
    Second.Free;
  end;
  Result := TJSONObject.Create;
  PraxoCorrelationAddBool(Result, 'canonicalStable', CanonicalSame);
  PraxoCorrelationAddBool(Result, 'projectionStable', ProjectionSame);
  PraxoCorrelationAddBool(Result, 'nativeParityClaimed', False);
end;

function ScenarioSamplingUnknown(Input: TJSONObject): TJSONObject;
var
  Headers: TJSONObject;
  Unsampled, Sampled: TJSONObject;
  Inp: TPraxoCorrelationRetryInput;
  Decision: TPraxoCorrelationRetryDecision;
  SampledArr: TJSONArray;
begin
  Headers := TJSONObject.Create;
  PraxoCorrelationAddString(Headers, 'traceparent',
    '00-0123456789abcdef0123456789abcdef-0123456789abcdef-00');
  try
    Unsampled := PraxoCorrelationDecodeObservation(Headers);
  finally
    Headers.Free;
  end;
  Headers := TJSONObject.Create;
  PraxoCorrelationAddString(Headers, 'traceparent',
    '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01');
  try
    Sampled := PraxoCorrelationDecodeObservation(Headers);
  finally
    Headers.Free;
  end;
  try
    Inp := Default(TPraxoCorrelationRetryInput);
    Inp.EffectCertainty := 'unknown';
    Decision := PraxoCorrelationAuthorizeRetry(Inp);
    Result := TJSONObject.Create;
    PraxoCorrelationAddBool(Result, 'unsampledTraceValid',
      JsonFieldString(Unsampled, 'traceId') =
      '0123456789abcdef0123456789abcdef');
    SampledArr := TJSONArray.Create;
    SampledArr.Add(TJSONBoolean.Create(
      TJSONBoolean(PraxoCorrelationField(Unsampled, 'sampled')).AsBoolean));
    SampledArr.Add(TJSONBoolean.Create(
      TJSONBoolean(PraxoCorrelationField(Sampled, 'sampled')).AsBoolean));
    Result.Add('sampled', SampledArr);
    PraxoCorrelationAddBool(Result, 'unknownRetryAllow', Decision.AllowRetry);
  finally
    Unsampled.Free;
    Sampled.Free;
  end;
end;

function ScenarioOtlpPayload(Input: TJSONObject): TJSONObject;
begin
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'status', 'not-run-in-core-model');
  PraxoCorrelationAddString(Result, 'requires',
    'adapter lifecycle OTLP collector harness');
end;

function ScenarioMissingContext(Input: TJSONObject): TJSONObject;
var
  Obj: TJSONObject;
  Snap: TPraxoCorrelationSnapshot;
  ObsCode, WorkerCode: UTF8String;
begin
  Obj := TJSONObject.Create;
  try
    try
      PraxoCorrelationDecodeObservation(Obj).Free;
      ObsCode := 'ok';
    except
      on E: EPraxoCorrelationError do ObsCode := E.Code;
    end;
  finally
    Obj.Free;
  end;
  try
    try
      Snap := PraxoCorrelationDecodeWorker(
        '{"kind":"praxo/correlation","version":"0.5.0","runId":"run-1"}');
      if Snap.HasRunId then
        WorkerCode := 'ok';
    except
      on E: EPraxoCorrelationError do WorkerCode := E.Code;
    end;
  except
    WorkerCode := 'invalid';
  end;
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'observation', ObsCode);
  PraxoCorrelationAddString(Result, 'worker', WorkerCode);
end;

function ScenarioIdentitySeparation(Input: TJSONObject): TJSONObject;
var
  FirstRec, SecondRec: TJSONObject;
  FirstSub, SecondSub: TJSONObject;
  First, Second: TJSONObject;
  FirstRef, SecondRef: TJSONObject;
  Issuers: TJSONArray;
begin
  FirstRec := TJSONObject.Create;
  PraxoCorrelationAddString(FirstRec, 'issuer', 'https://idp-a.example');
  PraxoCorrelationAddString(FirstRec, 'namespace', 'ns-a');
  FirstSub := TJSONObject.Create;
  PraxoCorrelationAddString(FirstSub, 'id', 'agent-1');
  FirstRec.Add('subjectRef', FirstSub);
  SecondRec := TJSONObject.Create;
  PraxoCorrelationAddString(SecondRec, 'issuer', 'https://idp-b.example');
  PraxoCorrelationAddString(SecondRec, 'namespace', 'ns-b');
  SecondSub := TJSONObject.Create;
  PraxoCorrelationAddString(SecondSub, 'id', 'agent-1');
  SecondRec.Add('subjectRef', SecondSub);
  try
    First := PraxoCorrelationMapEidovelaContext(FirstRec, 'v3');
    Second := PraxoCorrelationMapEidovelaContext(SecondRec, 'v3');
  finally
    FirstRec.Free;
    SecondRec.Free;
  end;
  try
    FirstRef := JsonFieldObj(First, 'principalRef');
    SecondRef := JsonFieldObj(Second, 'principalRef');
    Issuers := TJSONArray.Create;
    Issuers.Add(TJSONString.Create(JsonFieldString(First, 'issuer')));
    Issuers.Add(TJSONString.Create(JsonFieldString(Second, 'issuer')));
    Result := TJSONObject.Create;
    PraxoCorrelationAddBool(Result, 'distinct',
      JsonFieldString(FirstRef, 'id') <> JsonFieldString(SecondRef, 'id'));
    Result.Add('issuers', Issuers);
  finally
    First.Free;
    Second.Free;
  end;
end;

function ScenarioEpochChange(Input: TJSONObject): TJSONObject;
var
  First, Second, Snap, Action, FirstAttempt, Again, SecondAttempt:
    TPraxoCorrelationSnapshot;
  FirstRef, SecondRef: TPraxoCorrelationRef;
  Distinct: Integer;
  Attempts: TJSONArray;
begin
  FirstRef := MapRefRecord('nomivela', 'registryAgent', 'agent-1', 'epoch-1');
  SecondRef := MapRefRecord('nomivela', 'registryAgent', 'agent-1', 'epoch-2');
  if PraxoCorrelationRefKeyEqual(FirstRef, SecondRef) then
    Distinct := 0
  else
    Distinct := 1;
  Snap := NewRun('run-1');
  Action := PraxoCorrelationStartAction(Snap, 'action-1');
  FirstAttempt := PraxoCorrelationStartAttempt(Action, 'att-1');
  Again := PraxoCorrelationStartAttempt(Action, 'att-1');
  SecondAttempt := PraxoCorrelationStartAttempt(Again, 'att-2');
  Attempts := TJSONArray.Create;
  Attempts.Add(TJSONString.Create(FirstAttempt.AttemptId));
  Attempts.Add(TJSONString.Create(SecondAttempt.AttemptId));
  Result := TJSONObject.Create;
  AddInt(Result, 'distinctEpochRefs', Distinct);
  Result.Add('attempts', Attempts);
end;

function ScenarioNomivelaEvidence(Input: TJSONObject): TJSONObject;
var
  Snap: TPraxoCorrelationSnapshot;
  OneRec, TwoRec: TJSONObject;
  One, Two: TPraxoCorrelationRef;
  Distinct: Integer;
begin
  Snap := NewRun('run-1');
  OneRec := TJSONObject.Create;
  PraxoCorrelationAddString(OneRec, 'source', 'registry-a');
  PraxoCorrelationAddString(OneRec, 'correlationId', 'c-1');
  TwoRec := TJSONObject.Create;
  PraxoCorrelationAddString(TwoRec, 'source', 'registry-b');
  PraxoCorrelationAddString(TwoRec, 'correlationId', 'c-1');
  try
    One := PraxoCorrelationMapNomivelaEvidence(OneRec);
    Two := PraxoCorrelationMapNomivelaEvidence(TwoRec);
  finally
    OneRec.Free;
    TwoRec.Free;
  end;
  Snap := PraxoCorrelationAddDomainRef(Snap, One);
  Snap := PraxoCorrelationAddDomainRef(Snap, Two);
  Distinct := Length(Snap.DomainRefs);
  Snap := PraxoCorrelationAddDomainRef(Snap, One);
  Result := TJSONObject.Create;
  AddInt(Result, 'distinctFacts', Distinct);
  AddInt(Result, 'redeliveryCount', Length(Snap.DomainRefs) - 1);
end;

function ScenarioEidovelaProfiles(Input: TJSONObject): TJSONObject;
var
  V3Rec, V2Rec, RejRec, V3Sub, V2Sub, RejSub: TJSONObject;
  V3Map, V2Map: TJSONObject;
  Rejected: UTF8String;
begin
  V3Rec := TJSONObject.Create;
  PraxoCorrelationAddString(V3Rec, 'issuer', 'idp');
  PraxoCorrelationAddString(V3Rec, 'namespace', 'ns-1');
  V3Sub := TJSONObject.Create;
  PraxoCorrelationAddString(V3Sub, 'id', 'user-1');
  V3Rec.Add('subjectRef', V3Sub);
  V2Rec := TJSONObject.Create;
  PraxoCorrelationAddString(V2Rec, 'issuer', 'idp');
  PraxoCorrelationAddString(V2Rec, 'tenant_id', 'legacy');
  V2Sub := TJSONObject.Create;
  PraxoCorrelationAddString(V2Sub, 'id', 'user-1');
  V2Rec.Add('subjectRef', V2Sub);
  RejRec := TJSONObject.Create;
  PraxoCorrelationAddString(RejRec, 'issuer', 'idp');
  PraxoCorrelationAddString(RejRec, 'namespace', 'ns-1');
  PraxoCorrelationAddString(RejRec, 'tenant_id', 'legacy');
  RejSub := TJSONObject.Create;
  PraxoCorrelationAddString(RejSub, 'id', 'user-1');
  RejRec.Add('subjectRef', RejSub);
  V3Map := nil;
  V2Map := nil;
  try
    V3Map := PraxoCorrelationMapEidovelaContext(V3Rec, 'v3');
    V2Map := PraxoCorrelationMapEidovelaContext(V2Rec, 'v2');
    Rejected := 'ok';
    try
      PraxoCorrelationMapEidovelaContext(RejRec, 'v3').Free;
    except
      on E: EPraxoCorrelationError do Rejected := E.Code;
    end;
    Result := TJSONObject.Create;
    PraxoCorrelationAddString(Result, 'v3Namespace',
      JsonFieldString(V3Map, 'namespace'));
    Result.Add('v2Namespace',
      PraxoCorrelationField(V2Map, 'namespace').Clone);
    PraxoCorrelationAddString(Result, 'v2RawTenant',
      JsonFieldString(V2Map, 'rawTenantClaim'));
    PraxoCorrelationAddString(Result, 'v3LegacyRejected', Rejected);
  finally
    V3Map.Free;
    V2Map.Free;
    V3Rec.Free;
    V2Rec.Free;
    RejRec.Free;
  end;
end;

function RunModelScenario(const Scenario: UTF8String;
  Input: TJSONObject): TJSONObject;
begin
  if Scenario = 'cross_language_model' then
    Exit(ScenarioCrossLanguageModel(Input));
  if Scenario = 'sampling_unknown' then
    Exit(ScenarioSamplingUnknown(Input));
  if Scenario = 'otlp_payload' then Exit(ScenarioOtlpPayload(Input));
  if Scenario = 'missing_context' then Exit(ScenarioMissingContext(Input));
  if Scenario = 'identity_separation' then
    Exit(ScenarioIdentitySeparation(Input));
  if Scenario = 'epoch_change' then Exit(ScenarioEpochChange(Input));
  if Scenario = 'nomivela_evidence' then Exit(ScenarioNomivelaEvidence(Input));
  if Scenario = 'eidovela_profiles' then Exit(ScenarioEidovelaProfiles(Input));
  Result := nil;
end;

end.
