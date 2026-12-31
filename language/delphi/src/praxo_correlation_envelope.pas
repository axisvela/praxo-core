unit praxo_correlation_envelope;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo, praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation,
  praxo_correlation_transitions;

function PraxoCorrelationEncodeEnvelope(
  const Snapshot: TPraxoCorrelationSnapshot): TJSONObject;
function PraxoCorrelationDecodeEnvelope(
  Value: TJSONData): TPraxoCorrelationSnapshot;
function PraxoCorrelationEncodeWorker(
  const Snapshot: TPraxoCorrelationSnapshot): UTF8String;
function PraxoCorrelationDecodeWorker(
  const Payload: UTF8String): TPraxoCorrelationSnapshot;
function PraxoCorrelationEncodeMCPMeta(
  const Snapshot: TPraxoCorrelationSnapshot): TJSONObject;
function PraxoCorrelationDecodeMCPMeta(
  Meta: TJSONData): TPraxoCorrelationSnapshot;

implementation

function PraxoCorrelationEncodeEnvelope(
  const Snapshot: TPraxoCorrelationSnapshot): TJSONObject;
var
  Validated: TPraxoCorrelationSnapshot;
  Arr: TJSONArray;
  i: Integer;
begin
  Validated := PraxoCorrelationValidateSnapshot(Snapshot);
  if not Validated.HasRunId or not Validated.HasRootRunId then
    PraxoCorrelationRaiseInvalid('propagated snapshot requires runId and rootRunId');
  if Length(Validated.DomainRefs) > PraxoCorrelationMaxWorkerEnvelopeDomainRefs then
    PraxoCorrelationRaiseInvalid('domainRefs exceeds propagation limit');
  if Length(Validated.CausalLinks) > PraxoCorrelationMaxPropagationCausalLinks then
    PraxoCorrelationRaiseInvalid('causalLinks exceeds propagation limit');
  Result := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Result, 'kind', PraxoCorrelationPropagationKind);
    PraxoCorrelationAddString(Result, 'version', PraxoCorrelationPropagationVersion);
    PraxoCorrelationAddString(Result, 'runId', Validated.RunId);
    PraxoCorrelationAddString(Result, 'rootRunId', Validated.RootRunId);
    if Validated.HasSessionId then
      PraxoCorrelationAddString(Result, 'sessionId', Validated.SessionId);
    if Validated.HasCorrelationRef then
      Result.Add('correlationRef',
        PraxoCorrelationRefToJSON(Validated.CorrelationRef, False));
    if Validated.HasSessionRef then
      Result.Add('sessionRef',
        PraxoCorrelationRefToJSON(Validated.SessionRef, False));
    if Validated.HasProcessRef then
      Result.Add('processRef',
        PraxoCorrelationRefToJSON(Validated.ProcessRef, False));
    if Validated.HasCheckpointRef then
      Result.Add('checkpointRef',
        PraxoCorrelationRefToJSON(Validated.CheckpointRef, False));
    if Length(Validated.DomainRefs) > 0 then
    begin
      Arr := TJSONArray.Create;
      for i := 0 to High(Validated.DomainRefs) do
        Arr.Add(PraxoCorrelationRefToJSON(Validated.DomainRefs[i], False));
      Result.Add('domainRefs', Arr);
    end;
    if Length(Validated.CausalLinks) > 0 then
    begin
      Arr := TJSONArray.Create;
      for i := 0 to High(Validated.CausalLinks) do
        Arr.Add(PraxoCorrelationLinkToJSON(Validated.CausalLinks[i], False));
      Result.Add('causalLinks', Arr);
    end;
    if Length(PraxoCorrelationCanonicalJSON(Result)) >
      PraxoCorrelationMaxEnvelopeBytes then
      PraxoCorrelationRaiseInvalid('envelope exceeds byte budget');
  except
    Result.Free;
    raise;
  end;
end;

function PraxoCorrelationDecodeEnvelope(
  Value: TJSONData): TPraxoCorrelationSnapshot;
var
  Obj, SnapshotObj: TJSONObject;
  i: Integer;
  Name: UTF8String;
  Field, KindField, VersionField: TJSONData;
  Arr: TJSONArray;
  ValidatedObj: TJSONObject;
begin
  if not PraxoCorrelationTryObject(Value, Obj) then
    PraxoCorrelationRaiseInvalid('envelope must be an object');
  for i := 0 to Obj.Count - 1 do
  begin
    Name := Obj.Names[i];
    if (Name <> 'kind') and (Name <> 'version') and (Name <> 'runId') and
      (Name <> 'rootRunId') and (Name <> 'sessionId') and
      (Name <> 'correlationRef') and (Name <> 'sessionRef') and
      (Name <> 'processRef') and (Name <> 'checkpointRef') and
      (Name <> 'domainRefs') and (Name <> 'causalLinks') then
      PraxoCorrelationRaiseInvalid('envelope contains unknown fields');
  end;
  KindField := PraxoCorrelationField(Obj, 'kind');
  VersionField := PraxoCorrelationField(Obj, 'version');
  if (KindField = nil) or (KindField.JSONType <> jtString) or
    (TJSONString(KindField).AsString <> PraxoCorrelationPropagationKind) or
    (VersionField = nil) or (VersionField.JSONType <> jtString) or
    (TJSONString(VersionField).AsString <> PraxoCorrelationPropagationVersion) then
    PraxoCorrelationRaiseInvalid('envelope kind or version mismatch');
  if Length(PraxoCorrelationCanonicalJSON(Obj)) >
    PraxoCorrelationMaxEnvelopeBytes then
    PraxoCorrelationRaiseInvalid('envelope exceeds byte budget');
  if not PraxoCorrelationHasField(Obj, 'runId') or
    not PraxoCorrelationHasField(Obj, 'rootRunId') then
    PraxoCorrelationRaiseInvalid('envelope requires runId and rootRunId');
  SnapshotObj := TJSONObject.Create;
  try
    if PraxoCorrelationHasField(Obj, 'runId') then
      SnapshotObj.Add('runId', PraxoCorrelationField(Obj, 'runId').Clone);
    if PraxoCorrelationHasField(Obj, 'rootRunId') then
      SnapshotObj.Add('rootRunId', PraxoCorrelationField(Obj, 'rootRunId').Clone);
    if PraxoCorrelationHasField(Obj, 'sessionId') then
      SnapshotObj.Add('sessionId', PraxoCorrelationField(Obj, 'sessionId').Clone);
    if PraxoCorrelationHasField(Obj, 'correlationRef') then
      SnapshotObj.Add('correlationRef',
        PraxoCorrelationField(Obj, 'correlationRef').Clone);
    if PraxoCorrelationHasField(Obj, 'sessionRef') then
      SnapshotObj.Add('sessionRef',
        PraxoCorrelationField(Obj, 'sessionRef').Clone);
    if PraxoCorrelationHasField(Obj, 'processRef') then
      SnapshotObj.Add('processRef',
        PraxoCorrelationField(Obj, 'processRef').Clone);
    if PraxoCorrelationHasField(Obj, 'checkpointRef') then
      SnapshotObj.Add('checkpointRef',
        PraxoCorrelationField(Obj, 'checkpointRef').Clone);
    if PraxoCorrelationHasField(Obj, 'domainRefs') then
    begin
      if not PraxoCorrelationTryArray(PraxoCorrelationField(Obj, 'domainRefs'),
        Arr) or (Arr.Count > PraxoCorrelationMaxWorkerEnvelopeDomainRefs) then
        PraxoCorrelationRaiseInvalid('envelope domainRefs exceeds propagation limit');
      SnapshotObj.Add('domainRefs', PraxoCorrelationField(Obj, 'domainRefs').Clone);
    end;
    if PraxoCorrelationHasField(Obj, 'causalLinks') then
    begin
      if not PraxoCorrelationTryArray(PraxoCorrelationField(Obj, 'causalLinks'),
        Arr) or (Arr.Count > PraxoCorrelationMaxPropagationCausalLinks) then
        PraxoCorrelationRaiseInvalid('envelope causalLinks exceeds propagation limit');
      SnapshotObj.Add('causalLinks', PraxoCorrelationField(Obj, 'causalLinks').Clone);
    end;
    ValidatedObj := PraxoCorrelationValidateSnapshotJSON(SnapshotObj, True);
    try
      Result := PraxoCorrelationSnapshotFromValidated(ValidatedObj);
    finally
      ValidatedObj.Free;
    end;
  finally
    SnapshotObj.Free;
  end;
end;

function PraxoCorrelationEncodeWorker(
  const Snapshot: TPraxoCorrelationSnapshot): UTF8String;
var
  Envelope: TJSONObject;
begin
  Envelope := PraxoCorrelationEncodeEnvelope(Snapshot);
  try
    Result := PraxoCorrelationCanonicalJSON(Envelope);
  finally
    Envelope.Free;
  end;
  if Length(Result) > PraxoCorrelationMaxEnvelopeBytes then
    PraxoCorrelationRaiseInvalid('worker envelope exceeds byte budget');
end;

function PraxoCorrelationDecodeWorker(
  const Payload: UTF8String): TPraxoCorrelationSnapshot;
var
  Data: TJSONData;
begin
  if Length(Payload) > PraxoCorrelationMaxEnvelopeBytes then
    PraxoCorrelationRaiseInvalid('worker envelope exceeds byte budget');
  Data := nil;
  try
    Data := PraxoParseJSON(Payload);
  except
    PraxoCorrelationRaiseInvalid('worker payload is not valid JSON');
  end;
  try
    try
      Result := PraxoCorrelationDecodeEnvelope(Data);
    except
      on E: EPraxoCorrelationError do
        raise;
      on E: Exception do
        PraxoCorrelationRaiseInvalid('worker payload is not valid JSON');
    end;
  finally
    Data.Free;
  end;
end;

function PraxoCorrelationEncodeMCPMeta(
  const Snapshot: TPraxoCorrelationSnapshot): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add(PraxoCorrelationMcpMetaKey,
    PraxoCorrelationEncodeEnvelope(Snapshot));
end;

function PraxoCorrelationDecodeMCPMeta(
  Meta: TJSONData): TPraxoCorrelationSnapshot;
var
  Obj: TJSONObject;
  Field: TJSONData;
begin
  if not PraxoCorrelationTryObject(Meta, Obj) then
    PraxoCorrelationRaiseInvalid('MCP _meta must be an object');
  Field := PraxoCorrelationField(Obj, PraxoCorrelationMcpMetaKey);
  if Field = nil then
    PraxoCorrelationRaiseInvalid('MCP _meta missing correlation entry');
  Result := PraxoCorrelationDecodeEnvelope(Field);
end;

end.
