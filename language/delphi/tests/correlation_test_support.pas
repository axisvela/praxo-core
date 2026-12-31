unit correlation_test_support;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, fpjson, praxo, praxo_correlation_json,
  praxo_correlation_types, praxo_correlation_codec,
  praxo_correlation_validation, praxo_correlation_transitions,
  praxo_correlation_context, praxo_correlation_observation,
  praxo_correlation_envelope, praxo_correlation_adopt,
  praxo_correlation_mapping, praxo_correlation_mapping_products;

function CorrelationSpecRoot: UTF8String;
function CorrelationFixture(const Name: UTF8String): TJSONObject;
function CorrelationCanonicalEqual(A, B: TJSONData): Boolean;
function CorrelationJsonString(const Value: UTF8String): TJSONString;
function CorrelationRequiredString(Obj: TJSONObject; const Name: UTF8String): UTF8String;
function RunCorrelationVectors(const SpecRoot: UTF8String): Integer;

implementation
function ReadTextFile(const Path: UTF8String): UTF8String;
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, Stream.Size);
    if Stream.Size > 0 then
      Stream.ReadBuffer(Result[1], Stream.Size);
  finally
    Stream.Free;
  end;
end;
function CorrelationSpecRoot: UTF8String;
var
  Configured, Directory, Parent, Candidate: UTF8String;
  Depth: Integer;
begin
  Configured := GetEnvironmentVariable('PRAXO_SPEC_ROOT');
  if Configured <> '' then
  begin
    if FileExists(Configured + '/contract-0.5.0/profile.json') then
      Exit(Configured);
    raise Exception.Create('configured spec root missing: ' + Configured);
  end;
  Directory := GetCurrentDir;
  for Depth := 0 to 12 do
  begin
    Candidate := Directory + '/spec';
    if FileExists(Candidate + '/contract-0.5.0/profile.json') then
      Exit(Candidate);
    Parent := ExtractFileDir(Directory);
    if (Parent = '') or (Parent = Directory) then
      Break;
    Directory := Parent;
  end;
  raise Exception.Create('contract-0.5.0 fixtures missing');
end;
function CorrelationFixture(const Name: UTF8String): TJSONObject;
var
  Data: TJSONData;
begin
  Data := PraxoParseJSON(ReadTextFile(CorrelationSpecRoot + '/contract-0.5.0/' + Name));
  if Data.JSONType <> jtObject then
  begin
    Data.Free;
    raise Exception.Create('fixture is not an object: ' + Name);
  end;
  Result := TJSONObject(Data);
end;
function CorrelationCanonicalEqual(A, B: TJSONData): Boolean;
begin
  Result := PraxoCorrelationCanonicalJSON(A) = PraxoCorrelationCanonicalJSON(B);
end;
function CorrelationJsonString(const Value: UTF8String): TJSONString;
begin
  Result := TJSONString.Create(Value);
end;
function CorrelationRequiredString(Obj: TJSONObject;
  const Name: UTF8String): UTF8String;
var
  Field: TJSONData;
begin
  Field := PraxoCorrelationField(Obj, Name);
  if (Field = nil) or (Field.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid('missing string field ' + Name);
  Result := TJSONString(Field).AsString;
end;
function InputObject(Input: TJSONData): TJSONObject;
begin
  if not PraxoCorrelationTryObject(Input, Result) then
    PraxoCorrelationRaiseInvalid('vector input must be an object');
end;
function FlagField(Obj: TJSONObject; const Name: UTF8String;
  Default: Boolean = False): Boolean;
var
  Field: TJSONData;
begin
  if not PraxoCorrelationHasField(Obj, Name) then
    Exit(Default);
  Field := PraxoCorrelationField(Obj, Name);
  if not PraxoCorrelationStrictBool(Field, Result) then
    PraxoCorrelationRaiseInvalid(Name + ' must be boolean');
end;
function OptionalStringField(Obj: TJSONObject; const Name: UTF8String;
  out Value: UTF8String): Boolean;
var
  Field: TJSONData;
begin
  Value := '';
  if not PraxoCorrelationHasField(Obj, Name) then
    Exit(False);
  Field := PraxoCorrelationField(Obj, Name);
  if Field.JSONType = jtNull then
    Exit(False);
  if Field.JSONType <> jtString then
    PraxoCorrelationRaiseInvalid(Name + ' must be a string');
  Value := TJSONString(Field).AsString;
  Result := True;
end;
function OptionalRefField(Obj: TJSONObject; const Name: UTF8String;
  const AllowedType: UTF8String; out Ref: TPraxoCorrelationRef): Boolean;
var
  Field: TJSONData;
begin
  Ref := PraxoCorrelationMakeRef('', '', '', '');
  if not PraxoCorrelationHasField(Obj, Name) then
    Exit(False);
  Field := PraxoCorrelationField(Obj, Name);
  if Field.JSONType = jtNull then
    Exit(False);
  Ref := PraxoCorrelationValidateRef(Field, AllowedType, False);
  Result := True;
end;
function SnapshotField(Obj: TJSONObject; const Name: UTF8String): TPraxoCorrelationSnapshot;
begin
  Result := PraxoCorrelationSnapshotFromJSON(PraxoCorrelationField(Obj, Name), False);
end;
function BuildAdoptOptions(Obj: TJSONObject): TPraxoCorrelationAdoptOptions;
var
  Value: UTF8String;
begin
  Result := PraxoCorrelationAdoptOptionsNew;
  if OptionalStringField(Obj, 'session_id', Value) then
  begin
    Result.HasSessionId := True;
    Result.SessionId := Value;
  end;
  if OptionalRefField(Obj, 'host_scope_ref', 'scope', Result.HostScopeRef) then
    Result.HasHostScopeRef := True;
end;
function ExecuteCorrelationOp(const Op: UTF8String; Input: TJSONData): TJSONData;
var
  Obj: TJSONObject;
  ParentField, Field, ParentData: TJSONData;
  Snapshot, Prior, Resolved: TPraxoCorrelationSnapshot;
  Host: TPraxoCorrelationHostContext;
  SessionValue, Relation: UTF8String;
  HasParent, HasSession, HasCheckpoint, HasScope: Boolean;
  RunId, ActionId, AttemptId: UTF8String;
  Ref, CheckpointRef, HostScopeRef: TPraxoCorrelationRef;
  Link: TPraxoCorrelationLink;
  Decision: TPraxoCorrelationRetryDecision;
  Options: TPraxoCorrelationAdoptOptions;
begin
  Result := nil;
  if Op = 'validate' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationValidateSnapshotJSON(
      PraxoCorrelationField(Obj, 'snapshot'), FlagField(Obj, 'untrusted')));
  end;
  if Op = 'start_run' then
  begin
    Obj := InputObject(Input);
    ParentField := PraxoCorrelationField(Obj, 'parent');
    HasParent := (ParentField <> nil) and (ParentField.JSONType <> jtNull);
    if HasParent then Snapshot := SnapshotField(Obj, 'parent')
    else Snapshot := Default(TPraxoCorrelationSnapshot);
    RunId := CorrelationRequiredString(Obj, 'run_id');
    HasSession := OptionalStringField(Obj, 'session_id', SessionValue);
    Host := PraxoCorrelationHostContextFromJSON(PraxoCorrelationField(Obj, 'host'));
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationStartRun(
      HasParent, Snapshot, RunId, SessionValue, HasSession, Host)));
  end;
  if Op = 'start_action' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    ActionId := CorrelationRequiredString(Obj, 'action_id');
    Exit(PraxoCorrelationSnapshotToJSON(
      PraxoCorrelationStartAction(Snapshot, ActionId)));
  end;
  if Op = 'start_attempt' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    AttemptId := CorrelationRequiredString(Obj, 'attempt_id');
    Exit(PraxoCorrelationSnapshotToJSON(
      PraxoCorrelationStartAttempt(Snapshot, AttemptId)));
  end;
  if Op = 'authorize_retry' then
  begin
    Obj := InputObject(Input);
    Decision := PraxoCorrelationAuthorizeRetry(
      PraxoCorrelationRetryInputFromJSON(Input));
    Exit(PraxoCorrelationRetryDecisionToJSON(Decision));
  end;
  if Op = 'resume_run' then
  begin
    Obj := InputObject(Input);
    Prior := SnapshotField(Obj, 'previous');
    RunId := CorrelationRequiredString(Obj, 'new_run_id');
    HasCheckpoint := OptionalRefField(Obj, 'checkpoint_ref', 'checkpoint',
      CheckpointRef);
    if PraxoCorrelationHasField(Obj, 'relation') then
      Relation := CorrelationRequiredString(Obj, 'relation')
    else
      Relation := 'resume-of';
    HasScope := OptionalRefField(Obj, 'host_scope_ref', 'scope',
      HostScopeRef);
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationResumeRun(
      Prior, RunId, HasCheckpoint, CheckpointRef, Relation, HasScope,
      HostScopeRef)));
  end;
  if Op = 'add_causal_link' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    Link := PraxoCorrelationValidateLink(PraxoCorrelationField(Obj, 'link'),
      FlagField(Obj, 'untrusted'));
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationAddCausalLink(
      Snapshot, Link, FlagField(Obj, 'untrusted'))));
  end;
  if Op = 'add_domain_ref' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    Ref := PraxoCorrelationValidateRef(PraxoCorrelationField(Obj, 'ref'), '',
      FlagField(Obj, 'untrusted'));
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationAddDomainRef(
      Snapshot, Ref, FlagField(Obj, 'untrusted'))));
  end;
  if Op = 'resolve_context' then
  begin
    Obj := InputObject(Input);
    ParentData := PraxoCorrelationField(Obj, 'explicit');
    HasParent := (ParentData <> nil) and (ParentData.JSONType <> jtNull);
    if HasParent then Snapshot := SnapshotField(Obj, 'explicit')
    else Snapshot := Default(TPraxoCorrelationSnapshot);
    ParentData := PraxoCorrelationField(Obj, 'ambient');
    HasSession := (ParentData <> nil) and (ParentData.JSONType <> jtNull);
    if HasSession then Prior := SnapshotField(Obj, 'ambient')
    else Prior := Default(TPraxoCorrelationSnapshot);
    Resolved := PraxoCorrelationResolveContext(HasParent, Snapshot,
      HasSession, Prior, FlagField(Obj, 'untrusted_explicit'));
    Exit(PraxoCorrelationSnapshotToJSON(Resolved));
  end;
  if Op = 'project' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    Exit(PraxoCorrelationProject(Snapshot, FlagField(Obj, 'include_scope_ref'),
      FlagField(Obj, 'include_domain_refs')));
  end;
  if Op = 'validate_traceparent' then
    Exit(PraxoCorrelationParseTraceParent(Input));
  if Op = 'format_traceparent' then
  begin
    Obj := InputObject(Input);
    Field := nil;
    if PraxoCorrelationHasField(Obj, 'flags') then
      Field := PraxoCorrelationField(Obj, 'flags');
    Exit(CorrelationJsonString(PraxoCorrelationFormatTraceParent(
      PraxoCorrelationField(Obj, 'trace_id'),
      PraxoCorrelationField(Obj, 'span_id'), Field)));
  end;
  if Op = 'validate_tracestate' then
    Exit(PraxoCorrelationValidateTraceState(Input));
  if Op = 'encode_observation' then
  begin
    Obj := InputObject(Input);
    Field := nil;
    if PraxoCorrelationHasField(Obj, 'flags') then
      Field := PraxoCorrelationField(Obj, 'flags');
    Exit(PraxoCorrelationEncodeObservation(
      PraxoCorrelationField(Obj, 'trace_id'),
      PraxoCorrelationField(Obj, 'span_id'), Field,
      PraxoCorrelationField(Obj, 'tracestate'),
      PraxoCorrelationField(Obj, 'traceparent')));
  end;
  if Op = 'decode_observation' then
    Exit(PraxoCorrelationDecodeObservation(Input));
  if Op = 'encode_envelope' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    Exit(PraxoCorrelationEncodeEnvelope(Snapshot));
  end;
  if Op = 'decode_envelope' then
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationDecodeEnvelope(Input)));
  if Op = 'encode_worker' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    Exit(CorrelationJsonString(PraxoCorrelationEncodeWorker(Snapshot)));
  end;
  if Op = 'decode_worker' then
  begin
    Obj := InputObject(Input);
    Field := PraxoCorrelationField(Obj, 'payload');
    if (Field = nil) or (Field.JSONType <> jtString) then
      PraxoCorrelationRaiseInvalid('worker payload must be a JSON string');
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationDecodeWorker(
      TJSONString(Field).AsString)));
  end;
  if Op = 'encode_mcp_meta' then
  begin
    Obj := InputObject(Input);
    Snapshot := SnapshotField(Obj, 'snapshot');
    Exit(PraxoCorrelationEncodeMCPMeta(Snapshot));
  end;
  if Op = 'decode_mcp_meta' then
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationDecodeMCPMeta(Input)));
  if Op = 'adopt_worker_context' then
  begin
    Obj := InputObject(Input);
    Field := PraxoCorrelationField(Obj, 'payload');
    if (Field = nil) or (Field.JSONType <> jtString) then
      PraxoCorrelationRaiseInvalid('worker payload must be a JSON string');
    RunId := CorrelationRequiredString(Obj, 'local_run_id');
    Options := BuildAdoptOptions(Obj);
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationAdoptWorkerContext(
      TJSONString(Field).AsString, RunId, Options)));
  end;
  if Op = 'adopt_mcp_context' then
  begin
    Obj := InputObject(Input);
    RunId := CorrelationRequiredString(Obj, 'local_run_id');
    Options := BuildAdoptOptions(Obj);
    Exit(PraxoCorrelationSnapshotToJSON(PraxoCorrelationAdoptMcpContext(
      PraxoCorrelationField(Obj, 'meta'), RunId, Options)));
  end;
  if Op = 'map_ref' then
  begin
    Obj := InputObject(Input);
    Field := PraxoCorrelationField(Obj, 'product');
    if (Field = nil) or (Field.JSONType <> jtString) then
      PraxoCorrelationRaiseInvalid('unknown product');
    Relation := TJSONString(Field).AsString;
    Field := PraxoCorrelationField(Obj, 'kind');
    if (Field = nil) or (Field.JSONType <> jtString) then
      PraxoCorrelationRaiseInvalid('unknown mapping kind');
    RunId := TJSONString(Field).AsString;
    Ref := PraxoCorrelationMapRef(Relation, RunId,
      PraxoCorrelationField(Obj, 'record'), FlagField(Obj, 'trusted'));
    Exit(PraxoCorrelationRefToJSON(Ref));
  end;
  if Op = 'map_nomivela_evidence' then
  begin
    Obj := InputObject(Input);
    Ref := PraxoCorrelationMapNomivelaEvidence(
      PraxoCorrelationField(Obj, 'record'));
    Exit(PraxoCorrelationRefToJSON(Ref));
  end;
  if Op = 'map_eidovela_context' then
  begin
    Obj := InputObject(Input);
    Field := PraxoCorrelationField(Obj, 'profile');
    if (Field <> nil) and (Field.JSONType = jtString) then
      RunId := TJSONString(Field).AsString
    else
      RunId := '';
    Exit(PraxoCorrelationMapEidovelaContext(
      PraxoCorrelationField(Obj, 'record'), RunId));
  end;
  if Op = 'map_symbivela_record' then
  begin
    Obj := InputObject(Input);
    Ref := PraxoCorrelationMapSymbivelaRecord(
      PraxoCorrelationField(Obj, 'record'));
    Exit(PraxoCorrelationRefToJSON(Ref));
  end;
  if Op = 'map_rheovela_record' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationMapRheovelaRecord(
      PraxoCorrelationField(Obj, 'record')));
  end;
  if Op = 'map_aegivela_record' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationMapAegivelaRecord(
      PraxoCorrelationField(Obj, 'record')));
  end;
  if Op = 'map_harmovela_envelope' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationMapHarmovelaEnvelope(
      PraxoCorrelationField(Obj, 'record')));
  end;
  if Op = 'map_ontovela_assertion' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationMapOntovelaAssertion(
      PraxoCorrelationField(Obj, 'record')));
  end;
  if Op = 'map_ontovela_effect' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationMapOntovelaEffect(
      PraxoCorrelationField(Obj, 'record')));
  end;
  if Op = 'map_kelivela_record' then
  begin
    Obj := InputObject(Input);
    Exit(PraxoCorrelationMapKelivelaRecord(
      PraxoCorrelationField(Obj, 'record')));
  end;
  raise Exception.Create('unknown vector op: ' + Op);
end;
function ExecuteVectorCase(CaseObj: TJSONObject): TJSONObject;
var
  Value: TJSONData;
begin
  Value := nil;
  try
    Value := ExecuteCorrelationOp(CorrelationRequiredString(CaseObj, 'op'),
      PraxoCorrelationField(CaseObj, 'input'));
    Result := TJSONObject.Create;
    Result.Add('ok', TJSONBoolean.Create(True));
    if Value = nil then
      Result.Add('result', TJSONNull.Create)
    else
      Result.Add('result', Value);
  except
    on E: EPraxoCorrelationError do
    begin
      Value.Free;
      Result := TJSONObject.Create;
      Result.Add('ok', TJSONBoolean.Create(False));
      Result.Add('code', TJSONString.Create(E.Code));
    end;
  end;
end;
function RunFixtureVectors(const Name: UTF8String): Integer;
var
  Fixture: TJSONObject;
  Cases: TJSONArray;
  CaseObj, Expected, Actual: TJSONObject;
  i: Integer;
begin
  Fixture := CorrelationFixture(Name);
  try
    if CorrelationRequiredString(Fixture, 'specVersion') <> '0.5.0' then
      raise Exception.Create(Name + ': specVersion mismatch');
    if not PraxoCorrelationTryArray(PraxoCorrelationField(Fixture, 'cases'),
      Cases) or (Cases.Count = 0) then
      raise Exception.Create(Name + ': empty cases');
    for i := 0 to Cases.Count - 1 do
    begin
      CaseObj := TJSONObject(Cases.Items[i]);
      if not PraxoCorrelationTryObject(PraxoCorrelationField(CaseObj, 'expect'),
        Expected) then
        raise Exception.Create(Name + ': binding case missing expect');
      Actual := ExecuteVectorCase(CaseObj);
      try
        if not CorrelationCanonicalEqual(Actual, Expected) then
          raise Exception.Create(Name + ': ' +
            CorrelationRequiredString(CaseObj, 'id') + ' expected ' +
            PraxoCorrelationCanonicalJSON(Expected) + ' got ' +
            PraxoCorrelationCanonicalJSON(Actual));
      finally
        Actual.Free;
      end;
    end;
    Result := Cases.Count;
  finally
    Fixture.Free;
  end;
end;
function RunCorrelationVectors(const SpecRoot: UTF8String): Integer;
begin
  Result := 0;
  Inc(Result, RunFixtureVectors('correlation.json'));
  Inc(Result, RunFixtureVectors('propagation.json'));
  Inc(Result, RunFixtureVectors('mapping.json'));
end;
end.
