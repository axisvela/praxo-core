unit correlation_scenarios_world;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson;

function RunWorldScenario(const Scenario: UTF8String;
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

function ScenarioOntovelaTwinAgent(Input: TJSONObject): TJSONObject;
var
  Twin, Agent: TPraxoCorrelationRef;
  Rec, Sub: TJSONObject;
  Observed: UTF8String;
begin
  Twin := MapRefRecord('ontovela', 'twin', 'agent-1', '');
  Agent := MapRefRecord('nomivela', 'registryAgent', 'agent-1', '');
  Rec := TJSONObject.Create;
  PraxoCorrelationAddString(Rec, 'id', 'assert-1');
  PraxoCorrelationAddString(Rec, 'source', 'unverified');
  PraxoCorrelationAddString(Rec, 'stateKind', 'observed');
  PraxoCorrelationAddBool(Rec, 'sourceVerified', False);
  PraxoCorrelationAddString(Rec, 'sourceClass', 'independent-observer');
  Sub := TJSONObject.Create;
  PraxoCorrelationAddString(Sub, 'source', 'kelivela');
  PraxoCorrelationAddString(Sub, 'type', 'receipt');
  PraxoCorrelationAddString(Sub, 'id', 'r-1');
  Rec.Add('evidenceRef', Sub);
  try
    try
      PraxoCorrelationMapOntovelaAssertion(Rec).Free;
      Observed := 'ok';
    except
      on E: EPraxoCorrelationError do Observed := E.Code;
    end;
  finally
    Rec.Free;
  end;
  Result := TJSONObject.Create;
  PraxoCorrelationAddBool(Result, 'refsDistinct',
    (Twin.Source <> Agent.Source) or (Twin.RefType <> Agent.RefType) or
    (Twin.Id <> Agent.Id));
  PraxoCorrelationAddString(Result, 'unauthorizedObserved', Observed);
end;

function ScenarioBitemporalVersions(Input: TJSONObject): TJSONObject;
var
  Snap: TPraxoCorrelationSnapshot;
  Versions: TJSONArray;
  i: Integer;
begin
  Snap := NewRun('run-1');
  Snap := PraxoCorrelationAddDomainRef(Snap,
    PraxoCorrelationMakeRef('aegivela', 'policyDecision', 'dec-1', '1'));
  Snap := PraxoCorrelationAddDomainRef(Snap,
    PraxoCorrelationMakeRef('aegivela', 'policyDecision', 'dec-1', '2'));
  Versions := TJSONArray.Create;
  for i := 0 to High(Snap.DomainRefs) do
    Versions.Add(TJSONString.Create(Snap.DomainRefs[i].Version));
  Result := TJSONObject.Create;
  AddInt(Result, 'distinctVersions', Length(Snap.DomainRefs));
  Result.Add('versions', Versions);
end;

function ScenarioApprovalStateChange(Input: TJSONObject): TJSONObject;
var
  Snap: TPraxoCorrelationSnapshot;
  Link: TPraxoCorrelationLink;
  Rec, Sub, Mapped: TJSONObject;
  LinkTypes: TJSONArray;
  i: Integer;
begin
  Snap := NewRun('run-1');
  Link.EdgeType := 'approved-by';
  Link.Target := PraxoCorrelationMakeRef('symbivela', 'approval', 'appr-1', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  Rec := TJSONObject.Create;
  PraxoCorrelationAddString(Rec, 'id', 'assert-1');
  PraxoCorrelationAddString(Rec, 'source', 'sensor');
  PraxoCorrelationAddString(Rec, 'stateKind', 'observed');
  PraxoCorrelationAddString(Rec, 'basisStatus', 'stale');
  PraxoCorrelationAddBool(Rec, 'sourceVerified', True);
  PraxoCorrelationAddString(Rec, 'sourceClass', 'independent-observer');
  Sub := TJSONObject.Create;
  PraxoCorrelationAddString(Sub, 'source', 'kelivela');
  PraxoCorrelationAddString(Sub, 'type', 'receipt');
  PraxoCorrelationAddString(Sub, 'id', 'r-1');
  Rec.Add('evidenceRef', Sub);
  try
    Mapped := PraxoCorrelationMapOntovelaAssertion(Rec);
  finally
    Rec.Free;
  end;
  try
    Result := TJSONObject.Create;
    PraxoCorrelationAddString(Result, 'basisStatus',
      JsonFieldString(Mapped, 'basisStatus'));
  finally
    Mapped.Free;
  end;
  Link.EdgeType := 'evaluated-by';
  Link.Target := PraxoCorrelationMakeRef('aegivela', 'policyEvaluation',
    'eval-2', '');
  Snap := PraxoCorrelationAddCausalLink(Snap, Link);
  LinkTypes := TJSONArray.Create;
  for i := 0 to High(Snap.CausalLinks) do
    LinkTypes.Add(TJSONString.Create(Snap.CausalLinks[i].EdgeType));
  Result.Add('linkTypes', LinkTypes);
end;

function ScenarioStateKindEffect(Input: TJSONObject): TJSONObject;
var
  Rec, Sub, Mapped, EffectRef: TJSONObject;
  Inp: TPraxoCorrelationRetryInput;
  Decision: TPraxoCorrelationRetryDecision;
begin
  Rec := TJSONObject.Create;
  PraxoCorrelationAddString(Rec, 'effectId', 'effect-1');
  PraxoCorrelationAddString(Rec, 'stateKind', 'simulated');
  Sub := TJSONObject.Create;
  PraxoCorrelationAddString(Sub, 'source', 'kelivela');
  PraxoCorrelationAddString(Sub, 'type', 'receipt');
  PraxoCorrelationAddString(Sub, 'id', 'r-1');
  Rec.Add('evidenceRef', Sub);
  try
    Mapped := PraxoCorrelationMapOntovelaEffect(Rec);
  finally
    Rec.Free;
  end;
  try
    EffectRef := JsonFieldObj(Mapped, 'effectRef');
    Inp := Default(TPraxoCorrelationRetryInput);
    Inp.EffectCertainty := 'unknown';
    Decision := PraxoCorrelationAuthorizeRetry(Inp);
    Result := TJSONObject.Create;
    PraxoCorrelationAddString(Result, 'stateKind',
      JsonFieldString(Mapped, 'stateKind'));
    PraxoCorrelationAddString(Result, 'effectType',
      JsonFieldString(EffectRef, 'type'));
    PraxoCorrelationAddBool(Result, 'unknownRetryAllow', Decision.AllowRetry);
  finally
    Mapped.Free;
  end;
end;

function ScenarioWorldIngest(Input: TJSONObject): TJSONObject;
var
  Rec, Sub, Mapped: TJSONObject;
  EffectRef: TPraxoCorrelationRef;
  Snap: TPraxoCorrelationSnapshot;
  Effects: Integer;
begin
  Rec := TJSONObject.Create;
  PraxoCorrelationAddString(Rec, 'effectId', 'effect-1');
  PraxoCorrelationAddString(Rec, 'stateKind', 'reported');
  Sub := TJSONObject.Create;
  PraxoCorrelationAddString(Sub, 'source', 'kelivela');
  PraxoCorrelationAddString(Sub, 'type', 'receipt');
  PraxoCorrelationAddString(Sub, 'id', 'r-1');
  Rec.Add('evidenceRef', Sub);
  try
    Mapped := PraxoCorrelationMapOntovelaEffect(Rec);
  finally
    Rec.Free;
  end;
  try
    EffectRef := PraxoCorrelationValidateRef(
      PraxoCorrelationField(Mapped, 'effectRef'));
  finally
    Mapped.Free;
  end;
  Snap := NewRun('run-1');
  Snap := PraxoCorrelationAddDomainRef(Snap, EffectRef);
  Snap := PraxoCorrelationAddDomainRef(Snap, EffectRef);
  Effects := Length(Snap.DomainRefs);
  Snap := PraxoCorrelationAddDomainRef(Snap,
    PraxoCorrelationMakeRef('ontovela', 'assertion', 'effect:effect-1', ''));
  Snap := PraxoCorrelationAddDomainRef(Snap,
    PraxoCorrelationMakeRef('ontovela', 'assertion', 'effect:effect-1:alt', ''));
  Result := TJSONObject.Create;
  AddInt(Result, 'sameEffectCount', Effects);
  AddInt(Result, 'assertionCount', Length(Snap.DomainRefs) - Effects);
end;

function ScenarioTraceVsWorld(Input: TJSONObject): TJSONObject;
var
  Headers: TJSONObject;
  Rec, Sub, Mapped: TJSONObject;
  Links: TJSONArray;
  FirstLink: TJSONObject;
begin
  Headers := TJSONObject.Create;
  PraxoCorrelationAddString(Headers, 'traceparent',
    '00-0123456789abcdef0123456789abcdef-0123456789abcdef-01');
  try
    PraxoCorrelationDecodeObservation(Headers).Free;
  finally
    Headers.Free;
  end;
  Rec := TJSONObject.Create;
  PraxoCorrelationAddString(Rec, 'id', 'env-1');
  PraxoCorrelationAddString(Rec, 'source', 'symbivela');
  PraxoCorrelationAddString(Rec, 'causation_id', 'env-0');
  PraxoCorrelationAddString(Rec, 'correlation_id', 'corr-1');
  try
    Mapped := PraxoCorrelationMapHarmovelaEnvelope(Rec);
  finally
    Rec.Free;
  end;
  try
    Links := JsonFieldArr(Mapped, 'causalLinks');
    FirstLink := TJSONObject(Links.Items[0]);
    Result := TJSONObject.Create;
    AddInt(Result, 'traceLinks', 0);
    AddInt(Result, 'causationLinks', Links.Count);
    PraxoCorrelationAddString(Result, 'causationType',
      JsonFieldString(FirstLink, 'type'));
  finally
    Mapped.Free;
  end;
end;

function RunWorldScenario(const Scenario: UTF8String;
  Input: TJSONObject): TJSONObject;
begin
  if Scenario = 'ontovela_twin_agent' then
    Exit(ScenarioOntovelaTwinAgent(Input));
  if Scenario = 'bitemporal_versions' then
    Exit(ScenarioBitemporalVersions(Input));
  if Scenario = 'approval_state_change' then
    Exit(ScenarioApprovalStateChange(Input));
  if Scenario = 'state_kind_effect' then Exit(ScenarioStateKindEffect(Input));
  if Scenario = 'world_ingest' then Exit(ScenarioWorldIngest(Input));
  if Scenario = 'trace_vs_world' then Exit(ScenarioTraceVsWorld(Input));
  Result := nil;
end;

end.
