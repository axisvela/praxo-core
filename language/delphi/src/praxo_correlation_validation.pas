unit praxo_correlation_validation;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types;

function PraxoCorrelationValidID(const Value: UTF8String): UTF8String;
function PraxoCorrelationValidateRef(Data: TJSONData;
  const AllowedType: UTF8String = ''; Untrusted: Boolean = False): TPraxoCorrelationRef;
function PraxoCorrelationValidateLink(Data: TJSONData;
  Untrusted: Boolean = False): TPraxoCorrelationLink;
function PraxoCorrelationValidateSnapshotJSON(Data: TJSONData;
  Untrusted: Boolean = False): TJSONObject;
function PraxoCorrelationSnapshotFromJSON(Data: TJSONData;
  Untrusted: Boolean = False): TPraxoCorrelationSnapshot;
function PraxoCorrelationSnapshotFromValidated(Obj: TJSONObject): TPraxoCorrelationSnapshot;
function PraxoCorrelationHostContextFromJSON(Data: TJSONData): TPraxoCorrelationHostContext;
function PraxoCorrelationRetryInputFromJSON(Data: TJSONData): TPraxoCorrelationRetryInput;
function PraxoCorrelationRetryDecisionToJSON(
  const Decision: TPraxoCorrelationRetryDecision): TJSONObject;
implementation
uses praxo_correlation_codec;
function IsSnapshotField(const Name: UTF8String): Boolean;
begin
  Result := (Name = 'runId') or (Name = 'rootRunId') or
    (Name = 'parentRunId') or (Name = 'actionId') or (Name = 'attemptId') or
    (Name = 'sessionId') or (Name = 'scopeRef') or
    (Name = 'correlationRef') or (Name = 'sessionRef') or
    (Name = 'processRef') or (Name = 'checkpointRef') or
    (Name = 'domainRefs') or (Name = 'causalLinks');
end;
function ValidSessionID(const Value: UTF8String): UTF8String;
begin
  if (Value = '') or (PraxoCorrelationCodepointCount(Value) >
    PraxoCorrelationMaxIdLength) or not PraxoCorrelationIsTrimmed(Value) or
    PraxoCorrelationHasControl(Value) then
    PraxoCorrelationRaiseInvalid('sessionId invalid');
  Result := Value;
end;

function PraxoCorrelationValidID(const Value: UTF8String): UTF8String;
begin
  if (Value = '') or not PraxoCorrelationIsTrimmed(Value) then
    PraxoCorrelationRaiseInvalid('id must be a non-empty trimmed string');
  if (PraxoCorrelationCodepointCount(Value) > PraxoCorrelationMaxIdLength) or
    PraxoCorrelationHasControl(Value) then
    PraxoCorrelationRaiseInvalid('id exceeds length or contains control characters');
  if not PraxoCorrelationMatches(Value, '^[A-Za-z0-9._:-]{1,128}$') then
    PraxoCorrelationRaiseInvalid('id format rejected');
  Result := Value;
end;

function PraxoCorrelationValidateRef(Data: TJSONData;
  const AllowedType: UTF8String; Untrusted: Boolean): TPraxoCorrelationRef;
var
  Obj: TJSONObject;
  i: Integer;
  Name: UTF8String;
  Field: TJSONData;
  Source, RefType, IdText, VersionText: UTF8String;
  VerifiedValue: Boolean;
begin
  if not PraxoCorrelationTryObject(Data, Obj) then
    PraxoCorrelationRaiseInvalid('ref must be an object');
  for i := 0 to Obj.Count - 1 do
  begin
    Name := Obj.Names[i];
    if (Name <> 'source') and (Name <> 'type') and (Name <> 'id') and
      (Name <> 'version') and (Name <> 'verified') then
      PraxoCorrelationRaiseInvalid('ref contains unknown fields');
  end;
  Field := PraxoCorrelationField(Obj, 'source');
  if (Field = nil) or (Field.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid('ref source invalid');
  Source := TJSONString(Field).AsString;
  if not PraxoCorrelationMatches(Source, '^[a-z0-9][a-z0-9._-]{0,63}$') then
    PraxoCorrelationRaiseInvalid('ref source invalid');
  Field := PraxoCorrelationField(Obj, 'type');
  if (Field = nil) or (Field.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid('ref type not in frozen enum');
  RefType := TJSONString(Field).AsString;
  if (not PraxoCorrelationIsRefType(RefType)) or
    not PraxoCorrelationMatches(RefType, '^[a-z][a-zA-Z0-9]{0,63}$') then
    PraxoCorrelationRaiseInvalid('ref type not in frozen enum');
  if (AllowedType <> '') and (RefType <> AllowedType) then
    PraxoCorrelationRaiseInvalid('ref type not allowed for this field or edge');
  Field := PraxoCorrelationField(Obj, 'id');
  if (Field = nil) or (Field.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid('ref id invalid');
  IdText := TJSONString(Field).AsString;
  if (IdText = '') or not PraxoCorrelationIsTrimmed(IdText) or
    (PraxoCorrelationCodepointCount(IdText) > PraxoCorrelationMaxRefIdLength) or
    PraxoCorrelationHasControl(IdText) then
    PraxoCorrelationRaiseInvalid('ref id invalid');
  VersionText := '';
  if PraxoCorrelationHasField(Obj, 'version') then
  begin
    Field := PraxoCorrelationField(Obj, 'version');
    if (Field = nil) or (Field.JSONType <> jtString) then
      PraxoCorrelationRaiseInvalid('ref version invalid');
    VersionText := TJSONString(Field).AsString;
    if (VersionText = '') or (PraxoCorrelationCodepointCount(VersionText) >
      PraxoCorrelationMaxRefVersionLength) or
      PraxoCorrelationHasControl(VersionText) then
      PraxoCorrelationRaiseInvalid('ref version invalid');
  end;
  VerifiedValue := False;
  if PraxoCorrelationHasField(Obj, 'verified') then
  begin
    if not PraxoCorrelationStrictBool(PraxoCorrelationField(Obj, 'verified'),
      VerifiedValue) then
      PraxoCorrelationRaiseInvalid('ref verified must be a boolean');
  end;
  if Untrusted then
    VerifiedValue := False;
  Result := PraxoCorrelationMakeRef(Source, RefType, IdText, VersionText,
    VerifiedValue);
end;

function PraxoCorrelationValidateLink(Data: TJSONData;
  Untrusted: Boolean): TPraxoCorrelationLink;
var
  Obj: TJSONObject;
  Field: TJSONData;
  EdgeType: UTF8String;
  Target: TPraxoCorrelationRef;
begin
  if not PraxoCorrelationTryObject(Data, Obj) then
    PraxoCorrelationRaiseInvalid('causal link must have exactly type and target');
  if (Obj.Count <> 2) or not PraxoCorrelationHasField(Obj, 'type') or
    not PraxoCorrelationHasField(Obj, 'target') then
    PraxoCorrelationRaiseInvalid('causal link must have exactly type and target');
  Field := PraxoCorrelationField(Obj, 'type');
  if (Field = nil) or (Field.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid('causal edge type not in frozen enum');
  EdgeType := TJSONString(Field).AsString;
  if not PraxoCorrelationEdgeKnown(EdgeType) then
    PraxoCorrelationRaiseInvalid('causal edge type not in frozen enum');
  Target := PraxoCorrelationValidateRef(PraxoCorrelationField(Obj, 'target'), '',
    Untrusted);
  if not PraxoCorrelationEdgeAllows(EdgeType, Target.RefType) then
    PraxoCorrelationRaiseInvalid('ref type not allowed for this field or edge');
  Result.EdgeType := EdgeType;
  Result.Target := Target;
end;

function PraxoCorrelationValidateSnapshotJSON(Data: TJSONData;
  Untrusted: Boolean): TJSONObject;
var
  Obj: TJSONObject;
  i, j: Integer;
  Name, ValueText: UTF8String;
  Field, RunData, ParentData: TJSONData;
  ResultObj: TJSONObject;
  Ref: TPraxoCorrelationRef;
  Link: TPraxoCorrelationLink;
  RefArray: TPraxoCorrelationRefArray;
  LinkArray: TPraxoCorrelationLinkArray;
  RefFieldNames, RefFieldTypes: array[0..4] of UTF8String;
  RawArray: TJSONArray;
  Merged, Found: Boolean;
  NewRef: TPraxoCorrelationRef;
  NewLink: TPraxoCorrelationLink;
begin
  if not PraxoCorrelationTryObject(Data, Obj) then
    PraxoCorrelationRaiseInvalid('snapshot must be an object');
  for i := 0 to Obj.Count - 1 do
    if not IsSnapshotField(Obj.Names[i]) then
      PraxoCorrelationRaiseInvalid('snapshot contains unknown fields');
  ResultObj := TJSONObject.Create;
  try
    for i := 0 to Obj.Count - 1 do
    begin
      Name := Obj.Names[i];
      if (Name = 'runId') or (Name = 'rootRunId') or
        (Name = 'parentRunId') or (Name = 'actionId') or
        (Name = 'attemptId') or (Name = 'sessionId') then
      begin
        Field := Obj.Items[i];
        if Field.JSONType <> jtString then
        begin
          if Name = 'sessionId' then
            PraxoCorrelationRaiseInvalid('sessionId invalid')
          else
            PraxoCorrelationRaiseInvalid('id must be a non-empty trimmed string');
        end;
        ValueText := TJSONString(Field).AsString;
        if Name = 'sessionId' then
          ValueText := ValidSessionID(ValueText)
        else
          ValueText := PraxoCorrelationValidID(ValueText);
        PraxoCorrelationAddString(ResultObj, Name, ValueText);
      end;
    end;
    RunData := PraxoCorrelationField(ResultObj, 'runId');
    ParentData := PraxoCorrelationField(ResultObj, 'parentRunId');
    if (RunData <> nil) and (ParentData <> nil) and
      (TJSONString(RunData).AsString = TJSONString(ParentData).AsString) then
      PraxoCorrelationRaiseInvalid('run cannot be its own parent');
    RefFieldNames[0] := 'scopeRef'; RefFieldTypes[0] := 'scope';
    RefFieldNames[1] := 'correlationRef'; RefFieldTypes[1] := 'correlation';
    RefFieldNames[2] := 'sessionRef'; RefFieldTypes[2] := 'session';
    RefFieldNames[3] := 'processRef'; RefFieldTypes[3] := 'process';
    RefFieldNames[4] := 'checkpointRef'; RefFieldTypes[4] := 'checkpoint';
    for i := 0 to 4 do
    begin
      if not PraxoCorrelationHasField(Obj, RefFieldNames[i]) then
        Continue;
      Field := PraxoCorrelationField(Obj, RefFieldNames[i]);
      if Field.JSONType = jtNull then
        PraxoCorrelationRaiseInvalid(RefFieldNames[i] +
          ' must be omitted when absent, not null');
      Ref := PraxoCorrelationValidateRef(Field, RefFieldTypes[i], Untrusted);
      ResultObj.Add(RefFieldNames[i], PraxoCorrelationRefToJSON(Ref, True));
    end;
    if PraxoCorrelationHasField(Obj, 'domainRefs') then
    begin
      if not PraxoCorrelationTryArray(PraxoCorrelationField(Obj, 'domainRefs'),
        RawArray) then
        PraxoCorrelationRaiseInvalid('domainRefs exceeds limit');
      if RawArray.Count > PraxoCorrelationMaxDomainRefs then
        PraxoCorrelationRaiseInvalid('domainRefs exceeds limit');
      SetLength(RefArray, 0);
      for i := 0 to RawArray.Count - 1 do
      begin
        NewRef := PraxoCorrelationValidateRef(RawArray.Items[i], '', Untrusted);
        Found := False;
        for j := 0 to High(RefArray) do
          if PraxoCorrelationRefKeyEqual(RefArray[j], NewRef) then
          begin
            Found := True;
            Break;
          end;
        if not Found then
        begin
          SetLength(RefArray, Length(RefArray) + 1);
          RefArray[High(RefArray)] := NewRef;
        end;
      end;
      if Length(RefArray) > 0 then
      begin
        RawArray := TJSONArray.Create;
        for i := 0 to High(RefArray) do
          RawArray.Add(PraxoCorrelationRefToJSON(RefArray[i], True));
        ResultObj.Add('domainRefs', RawArray);
      end;
    end;
    if PraxoCorrelationHasField(Obj, 'causalLinks') then
    begin
      if not PraxoCorrelationTryArray(PraxoCorrelationField(Obj, 'causalLinks'),
        RawArray) then
        PraxoCorrelationRaiseInvalid('causalLinks exceeds limit');
      if RawArray.Count > PraxoCorrelationMaxCausalLinks then
        PraxoCorrelationRaiseInvalid('causalLinks exceeds limit');
      SetLength(LinkArray, 0);
      for i := 0 to RawArray.Count - 1 do
      begin
        NewLink := PraxoCorrelationValidateLink(RawArray.Items[i], Untrusted);
        Found := False;
        for j := 0 to High(LinkArray) do
          if PraxoCorrelationLinkKeyEqual(LinkArray[j], NewLink) then
          begin
            Found := True;
            Break;
          end;
        if not Found then
        begin
          SetLength(LinkArray, Length(LinkArray) + 1);
          LinkArray[High(LinkArray)] := NewLink;
        end;
      end;
      if Length(LinkArray) > 0 then
      begin
        RawArray := TJSONArray.Create;
        for i := 0 to High(LinkArray) do
          RawArray.Add(PraxoCorrelationLinkToJSON(LinkArray[i], True));
        ResultObj.Add('causalLinks', RawArray);
      end;
    end;
    if Length(PraxoCorrelationCanonicalJSON(ResultObj)) >
      PraxoCorrelationMaxSnapshotBytes then
      PraxoCorrelationRaiseInvalid('snapshot exceeds byte budget');
    Result := ResultObj;
  except
    ResultObj.Free;
    raise;
  end;
end;

function PraxoCorrelationSnapshotFromValidated(
  Obj: TJSONObject): TPraxoCorrelationSnapshot;
var
  Field: TJSONData;
  Arr: TJSONArray;
  i: Integer;
begin
  Result := Default(TPraxoCorrelationSnapshot);
  Field := PraxoCorrelationField(Obj, 'runId');
  if Field <> nil then
  begin
    Result.HasRunId := True;
    Result.RunId := TJSONString(Field).AsString;
  end;
  Field := PraxoCorrelationField(Obj, 'rootRunId');
  if Field <> nil then
  begin
    Result.HasRootRunId := True;
    Result.RootRunId := TJSONString(Field).AsString;
  end;
  Field := PraxoCorrelationField(Obj, 'parentRunId');
  if Field <> nil then
  begin
    Result.HasParentRunId := True;
    Result.ParentRunId := TJSONString(Field).AsString;
  end;
  Field := PraxoCorrelationField(Obj, 'actionId');
  if Field <> nil then
  begin
    Result.HasActionId := True;
    Result.ActionId := TJSONString(Field).AsString;
  end;
  Field := PraxoCorrelationField(Obj, 'attemptId');
  if Field <> nil then
  begin
    Result.HasAttemptId := True;
    Result.AttemptId := TJSONString(Field).AsString;
  end;
  Field := PraxoCorrelationField(Obj, 'sessionId');
  if Field <> nil then
  begin
    Result.HasSessionId := True;
    Result.SessionId := TJSONString(Field).AsString;
  end;
  Field := PraxoCorrelationField(Obj, 'scopeRef');
  if Field <> nil then
  begin
    Result.HasScopeRef := True;
    Result.ScopeRef := PraxoCorrelationValidateRef(Field);
  end;
  Field := PraxoCorrelationField(Obj, 'correlationRef');
  if Field <> nil then
  begin
    Result.HasCorrelationRef := True;
    Result.CorrelationRef := PraxoCorrelationValidateRef(Field);
  end;
  Field := PraxoCorrelationField(Obj, 'sessionRef');
  if Field <> nil then
  begin
    Result.HasSessionRef := True;
    Result.SessionRef := PraxoCorrelationValidateRef(Field);
  end;
  Field := PraxoCorrelationField(Obj, 'processRef');
  if Field <> nil then
  begin
    Result.HasProcessRef := True;
    Result.ProcessRef := PraxoCorrelationValidateRef(Field);
  end;
  Field := PraxoCorrelationField(Obj, 'checkpointRef');
  if Field <> nil then
  begin
    Result.HasCheckpointRef := True;
    Result.CheckpointRef := PraxoCorrelationValidateRef(Field);
  end;
  Field := PraxoCorrelationField(Obj, 'domainRefs');
  if PraxoCorrelationTryArray(Field, Arr) then
  begin
    SetLength(Result.DomainRefs, Arr.Count);
    for i := 0 to Arr.Count - 1 do
      Result.DomainRefs[i] := PraxoCorrelationValidateRef(Arr.Items[i]);
  end;
  Field := PraxoCorrelationField(Obj, 'causalLinks');
  if PraxoCorrelationTryArray(Field, Arr) then
  begin
    SetLength(Result.CausalLinks, Arr.Count);
    for i := 0 to Arr.Count - 1 do
      Result.CausalLinks[i] := PraxoCorrelationValidateLink(Arr.Items[i]);
  end;
end;

function PraxoCorrelationSnapshotFromJSON(Data: TJSONData;
  Untrusted: Boolean): TPraxoCorrelationSnapshot;
var
  Obj: TJSONObject;
begin
  Obj := PraxoCorrelationValidateSnapshotJSON(Data, Untrusted);
  try
    Result := PraxoCorrelationSnapshotFromValidated(Obj);
  finally
    Obj.Free;
  end;
end;

function PraxoCorrelationHostContextFromJSON(
  Data: TJSONData): TPraxoCorrelationHostContext;
var
  Obj: TJSONObject;
  i: Integer;
  Name: UTF8String;
  Field: TJSONData;
  Ref: TPraxoCorrelationRef;
begin
  Result := Default(TPraxoCorrelationHostContext);
  if (Data = nil) or (Data.JSONType = jtNull) then
    Exit;
  if not PraxoCorrelationTryObject(Data, Obj) then
    PraxoCorrelationRaiseInvalid('host context must be an object');
  for i := 0 to Obj.Count - 1 do
  begin
    Name := Obj.Names[i];
    if (Name <> 'scopeRef') and (Name <> 'correlationRef') and
      (Name <> 'sessionRef') and (Name <> 'processRef') then
      PraxoCorrelationRaiseInvalid('host context contains non-host keys');
  end;
  if PraxoCorrelationHasField(Obj, 'scopeRef') then
  begin
    Ref := PraxoCorrelationValidateRef(PraxoCorrelationField(Obj, 'scopeRef'),
      'scope', False);
    Result.HasScopeRef := True;
    Result.ScopeRef := Ref;
  end;
  if PraxoCorrelationHasField(Obj, 'correlationRef') then
  begin
    Ref := PraxoCorrelationValidateRef(
      PraxoCorrelationField(Obj, 'correlationRef'), 'correlation', False);
    Result.HasCorrelationRef := True;
    Result.CorrelationRef := Ref;
  end;
  if PraxoCorrelationHasField(Obj, 'sessionRef') then
  begin
    Ref := PraxoCorrelationValidateRef(
      PraxoCorrelationField(Obj, 'sessionRef'), 'session', False);
    Result.HasSessionRef := True;
    Result.SessionRef := Ref;
  end;
  if PraxoCorrelationHasField(Obj, 'processRef') then
  begin
    Ref := PraxoCorrelationValidateRef(
      PraxoCorrelationField(Obj, 'processRef'), 'process', False);
    Result.HasProcessRef := True;
    Result.ProcessRef := Ref;
  end;
end;

function PraxoCorrelationRetryInputFromJSON(
  Data: TJSONData): TPraxoCorrelationRetryInput;
var
  Obj: TJSONObject;
  Field: TJSONData;
  Value: Boolean;
begin
  if not PraxoCorrelationTryObject(Data, Obj) then
    PraxoCorrelationRaiseInvalid('retry input must be an object');
  Field := PraxoCorrelationField(Obj, 'effectCertainty');
  if (Field = nil) or (Field.JSONType <> jtString) or
    not PraxoCorrelationIsEffectCertainty(TJSONString(Field).AsString) then
    PraxoCorrelationRaiseInvalid('unknown effectCertainty');
  Result := Default(TPraxoCorrelationRetryInput);
  Result.EffectCertainty := TJSONString(Field).AsString;
  if PraxoCorrelationHasField(Obj, 'idempotent') then
  begin
    if not PraxoCorrelationStrictBool(PraxoCorrelationField(Obj, 'idempotent'),
      Value) then
      PraxoCorrelationRaiseInvalid('idempotent must be boolean');
    Result.Idempotent := Value;
  end;
  if PraxoCorrelationHasField(Obj, 'hasIdempotencyKey') then
  begin
    if not PraxoCorrelationStrictBool(
      PraxoCorrelationField(Obj, 'hasIdempotencyKey'), Value) then
      PraxoCorrelationRaiseInvalid('hasIdempotencyKey must be boolean');
    Result.HasIdempotencyKey := Value;
  end;
  if PraxoCorrelationHasField(Obj, 'reconciled') then
  begin
    if not PraxoCorrelationStrictBool(PraxoCorrelationField(Obj, 'reconciled'),
      Value) then
      PraxoCorrelationRaiseInvalid('reconciled must be boolean');
    Result.Reconciled := Value;
  end;
  if PraxoCorrelationHasField(Obj, 'effectConfirmedAbsent') then
  begin
    if not PraxoCorrelationStrictBool(
      PraxoCorrelationField(Obj, 'effectConfirmedAbsent'), Value) then
      PraxoCorrelationRaiseInvalid('effectConfirmedAbsent must be boolean');
    Result.EffectConfirmedAbsent := Value;
  end;
end;

function PraxoCorrelationRetryDecisionToJSON(
  const Decision: TPraxoCorrelationRetryDecision): TJSONObject;
begin
  Result := TJSONObject.Create;
  PraxoCorrelationAddBool(Result, 'allowRetry', Decision.AllowRetry);
  PraxoCorrelationAddString(Result, 'reason', Decision.Reason);
end;

end.
