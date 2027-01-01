unit praxo_correlation_mapping_products;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation,
  praxo_correlation_mapping;

function PraxoCorrelationMapHarmovelaEnvelope(
  RecordData: TJSONData): TJSONObject;
function PraxoCorrelationMapOntovelaAssertion(
  RecordData: TJSONData): TJSONObject;
function PraxoCorrelationMapOntovelaEffect(
  RecordData: TJSONData): TJSONObject;
function PraxoCorrelationMapKelivelaRecord(RecordData: TJSONData): TJSONObject;

implementation

function PraxoCorrelationMapHarmovelaEnvelope(
  RecordData: TJSONData): TJSONObject;
var
  Obj, Mapped, LinkObj, TargetObj: TJSONObject;
  EnvelopeId, CorrelationId, CausationId: UTF8String;
  EventRef, CorrelationMapped: TPraxoCorrelationRef;
  Arr: TJSONArray;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'Harmovela envelope');
  EnvelopeId := PraxoCorrelationMappingText(Obj, 'id');
  PraxoCorrelationMappingText(Obj, 'source');
  Mapped := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Mapped, 'id', EnvelopeId);
    EventRef := PraxoCorrelationMapRef('harmovela', 'event', Mapped, False);
  finally
    Mapped.Free;
  end;
  Result := TJSONObject.Create;
  try
    Result.Add('eventRef', PraxoCorrelationRefToJSON(EventRef));
    Arr := TJSONArray.Create;
    Result.Add('causalLinks', Arr);
    if PraxoCorrelationHasField(Obj, 'correlation_id') then
    begin
      CorrelationId := PraxoCorrelationMappingText(Obj, 'correlation_id');
      Mapped := TJSONObject.Create;
      try
        PraxoCorrelationAddString(Mapped, 'id', CorrelationId);
        CorrelationMapped := PraxoCorrelationMapRef('harmovela', 'envelope',
          Mapped, False);
      finally
        Mapped.Free;
      end;
      Result.Add('correlationRef', PraxoCorrelationRefToJSON(
        PraxoCorrelationMakeRef('harmovela', 'correlation',
          CorrelationMapped.Id, '', False)));
    end;
    if PraxoCorrelationHasField(Obj, 'causation_id') then
    begin
      CausationId := PraxoCorrelationMappingText(Obj, 'causation_id');
      LinkObj := TJSONObject.Create;
      PraxoCorrelationAddString(LinkObj, 'type', 'triggered-by');
      TargetObj := TJSONObject.Create;
      PraxoCorrelationAddString(TargetObj, 'source', 'harmovela');
      PraxoCorrelationAddString(TargetObj, 'type', 'event');
      PraxoCorrelationAddString(TargetObj, 'id', CausationId);
      PraxoCorrelationAddBool(TargetObj, 'verified', False);
      LinkObj.Add('target', TargetObj);
      Arr.Add(LinkObj);
    end;
  except
    Result.Free;
    raise;
  end;
end;

procedure ValidateObserved(RecordObj: TJSONObject;
  const LabelText: UTF8String);
var
  Field, Evidence: TJSONData;
  EvidenceObj: TJSONObject;
  Value: Boolean;
begin
  Field := PraxoCorrelationField(RecordObj, 'sourceVerified');
  if (not PraxoCorrelationStrictBool(Field, Value)) or not Value then
    PraxoCorrelationRaiseInvalid(LabelText +
      ': observed state requires sourceVerified');
  Field := PraxoCorrelationField(RecordObj, 'sourceClass');
  if (Field = nil) or (Field.JSONType <> jtString) or
    (TJSONString(Field).AsString <> 'independent-observer') then
    PraxoCorrelationRaiseInvalid(LabelText +
      ': observed state requires independent-observer');
  Evidence := PraxoCorrelationField(RecordObj, 'evidenceRef');
  if (not PraxoCorrelationTryObject(Evidence, EvidenceObj)) or
    (EvidenceObj.Count = 0) then
    PraxoCorrelationRaiseInvalid(LabelText +
      ': observed state requires evidenceRef');
  PraxoCorrelationValidateRef(Evidence, '', False);
end;

function PraxoCorrelationMapOntovelaAssertion(
  RecordData: TJSONData): TJSONObject;
var
  Obj, Mapped: TJSONObject;
  AssertionId, StateKind, Basis: UTF8String;
  Field: TJSONData;
  Ref, Evidence: TPraxoCorrelationRef;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'ONTOVELA StateAssertion');
  AssertionId := PraxoCorrelationMappingText(Obj, 'id');
  PraxoCorrelationMappingText(Obj, 'source');
  StateKind := PraxoCorrelationMappingText(Obj, 'stateKind');
  if not PraxoCorrelationIsWorldStateKind(StateKind) then
    PraxoCorrelationRaiseInvalid('ONTOVELA stateKind not in frozen enum');
  if PraxoCorrelationHasField(Obj, 'basisStatus') then
  begin
    Field := PraxoCorrelationField(Obj, 'basisStatus');
    if Field.JSONType <> jtString then
      PraxoCorrelationRaiseInvalid('ONTOVELA basisStatus not in frozen enum');
    Basis := TJSONString(Field).AsString;
  end
  else
    Basis := 'ready';
  if not PraxoCorrelationIsBasisStatus(Basis) then
    PraxoCorrelationRaiseInvalid('ONTOVELA basisStatus not in frozen enum');
  if (Basis = 'ready') and not PraxoCorrelationIsRealBasisKind(StateKind) then
    PraxoCorrelationRaiseInvalid(
      'ONTOVELA ready basis requires observed, reported or derived state');
  if StateKind = 'observed' then
    ValidateObserved(Obj, 'ONTOVELA assertion');
  Mapped := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Mapped, 'id', AssertionId);
    Ref := PraxoCorrelationMapRef('ontovela', 'assertion', Mapped, False);
  finally
    Mapped.Free;
  end;
  Result := TJSONObject.Create;
  try
    Result.Add('assertionRef', PraxoCorrelationRefToJSON(Ref));
    PraxoCorrelationAddString(Result, 'stateKind', StateKind);
    PraxoCorrelationAddString(Result, 'basisStatus', Basis);
    if PraxoCorrelationHasField(Obj, 'evidenceRef') then
    begin
      Evidence := PraxoCorrelationValidateRef(
        PraxoCorrelationField(Obj, 'evidenceRef'), '', True);
      Result.Add('evidenceRef', PraxoCorrelationRefToJSON(Evidence));
    end;
  except
    Result.Free;
    raise;
  end;
end;

function PraxoCorrelationMapOntovelaEffect(
  RecordData: TJSONData): TJSONObject;
var
  Obj, Mapped, EvidenceObj: TJSONObject;
  EffectId, StateKind, AssertionId: UTF8String;
  Field: TJSONData;
  EffectRef, AssertionRef, Evidence: TPraxoCorrelationRef;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'ONTOVELA effect');
  EffectId := PraxoCorrelationMappingText(Obj, 'effectId');
  StateKind := PraxoCorrelationMappingText(Obj, 'stateKind');
  if not PraxoCorrelationIsWorldStateKind(StateKind) then
    PraxoCorrelationRaiseInvalid(
      'ONTOVELA effect stateKind is required and must be in frozen enum');
  if StateKind = 'observed' then
    ValidateObserved(Obj, 'ONTOVELA effect');
  Field := PraxoCorrelationField(Obj, 'evidenceRef');
  if not PraxoCorrelationTryObject(Field, EvidenceObj) then
    PraxoCorrelationRaiseInvalid('ONTOVELA effect requires evidenceRef');
  Mapped := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Mapped, 'id', EffectId);
    EffectRef := PraxoCorrelationMapRef('ontovela', 'effect', Mapped, False);
  finally
    Mapped.Free;
  end;
  Field := PraxoCorrelationField(Obj, 'assertionId');
  if (Field <> nil) and PraxoCorrelationJsonTruthy(Field) then
  begin
    if Field.JSONType <> jtString then
      PraxoCorrelationRaiseInvalid('ONTOVELA assertionId must be a string');
    AssertionId := TJSONString(Field).AsString;
  end
  else
    AssertionId := 'effect:' + EffectId;
  Mapped := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Mapped, 'id', AssertionId);
    AssertionRef := PraxoCorrelationMapRef('ontovela', 'assertion', Mapped, False);
  finally
    Mapped.Free;
  end;
  Evidence := PraxoCorrelationValidateRef(
    PraxoCorrelationField(Obj, 'evidenceRef'), '', True);
  Result := TJSONObject.Create;
  Result.Add('effectRef', PraxoCorrelationRefToJSON(EffectRef));
  Result.Add('assertionRef', PraxoCorrelationRefToJSON(AssertionRef));
  PraxoCorrelationAddString(Result, 'stateKind', StateKind);
  Result.Add('evidenceRef', PraxoCorrelationRefToJSON(Evidence));
end;

function PraxoCorrelationMapKelivelaRecord(
  RecordData: TJSONData): TJSONObject;
var
  Obj, Mapped: TJSONObject;
  Kind: string;
  Field: TJSONData;
  Ref: TPraxoCorrelationRef;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'Kelivela record');
  Field := PraxoCorrelationField(Obj, 'kind');
  if (Field <> nil) and (Field.JSONType = jtString) then
    Kind := TJSONString(Field).AsString
  else
    Kind := '';
  if (Kind <> 'sandbox') and (Kind <> 'operation') then
    PraxoCorrelationRaiseInvalid('unknown Kelivela mapping kind');
  Mapped := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Mapped, 'id', PraxoCorrelationMappingText(Obj, 'id'));
    Ref := PraxoCorrelationMapRef('kelivela', Kind, Mapped, False);
  finally
    Mapped.Free;
  end;
  Result := TJSONObject.Create;
  Result.Add('ref', PraxoCorrelationRefToJSON(Ref));
end;


end.
