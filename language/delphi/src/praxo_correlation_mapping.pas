unit praxo_correlation_mapping;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation;

function PraxoCorrelationMapRef(const Product, Kind: UTF8String;
  RecordData: TJSONData; Trusted: Boolean = False): TPraxoCorrelationRef;
function PraxoCorrelationMapNomivelaEvidence(
  RecordData: TJSONData): TPraxoCorrelationRef;
function PraxoCorrelationMapEidovelaContext(RecordData: TJSONData;
  const Profile: UTF8String): TJSONObject;
function PraxoCorrelationMapSymbivelaRecord(
  RecordData: TJSONData): TPraxoCorrelationRef;
function PraxoCorrelationMapRheovelaRecord(RecordData: TJSONData): TJSONObject;
function PraxoCorrelationMapAegivelaRecord(RecordData: TJSONData): TJSONObject;
function PraxoCorrelationMappingRecord(Data: TJSONData;
  const LabelText: UTF8String): TJSONObject;
function PraxoCorrelationMappingText(RecordObj: TJSONObject;
  const Key: UTF8String; const LabelText: UTF8String = ''): UTF8String;
function PraxoCorrelationJsonTruthy(Data: TJSONData): Boolean;

implementation

function PraxoCorrelationMappingRecord(Data: TJSONData; const LabelText: UTF8String): TJSONObject;
begin
  if not PraxoCorrelationTryObject(Data, Result) then
    PraxoCorrelationRaiseInvalid(LabelText + ' must be an object');
end;

function PraxoCorrelationMappingText(RecordObj: TJSONObject; const Key: UTF8String;
  const LabelText: UTF8String = ''): UTF8String;
var
  Field: TJSONData;
  Name: UTF8String;
begin
  if LabelText = '' then
    Name := Key
  else
    Name := LabelText;
  Field := PraxoCorrelationField(RecordObj, Key);
  if (Field = nil) or (Field.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid(Name + ' must be a non-empty trimmed string');
  Result := TJSONString(Field).AsString;
  if (Result = '') or not PraxoCorrelationIsTrimmed(Result) or
    PraxoCorrelationHasControl(Result) then
    PraxoCorrelationRaiseInvalid(Name + ' must be a non-empty trimmed string');
end;

function PraxoCorrelationJsonTruthy(Data: TJSONData): Boolean;
begin
  if Data = nil then Exit(False);
  case Data.JSONType of
    jtNull: Result := False;
    jtBoolean: Result := TJSONBoolean(Data).AsBoolean;
    jtNumber: Result := TJSONNumber(Data).AsFloat <> 0;
    jtString: Result := TJSONString(Data).AsString <> '';
    jtArray: Result := TJSONArray(Data).Count > 0;
    jtObject: Result := TJSONObject(Data).Count > 0;
  else
    Result := True;
  end;
end;

function ProductCoreType(const Product, Kind: UTF8String): UTF8String;
begin
  Result := '';
  if Product = 'nomivela' then
  begin
    if Kind = 'registryAgent' then Result := 'registryAgent'
    else if Kind = 'namespace' then Result := 'namespace'
    else if Kind = 'instance' then Result := 'instance'
    else if Kind = 'evidence' then Result := 'external';
  end
  else if Product = 'eidovela' then
  begin
    if Kind = 'verifiedContext' then Result := 'principal';
  end
  else if Product = 'symbivela' then
  begin
    if Kind = 'approval' then Result := 'approval'
    else if Kind = 'humanDecision' then Result := 'humanDecision';
  end
  else if Product = 'rheovela' then
  begin
    if Kind = 'process' then Result := 'process'
    else if Kind = 'event' then Result := 'event';
  end
  else if Product = 'aegivela' then
  begin
    if (Kind = 'policyEvaluation') or (Kind = 'policyDecision') or
      (Kind = 'approval') or (Kind = 'grant') or (Kind = 'evidence') then
    begin
      if Kind = 'evidence' then Result := 'external' else Result := Kind;
    end;
  end
  else if Product = 'harmovela' then
  begin
    if Kind = 'envelope' then Result := 'correlation'
    else if Kind = 'event' then Result := 'event';
  end
  else if Product = 'kelivela' then
  begin
    if Kind = 'sandbox' then Result := 'sandbox'
    else if Kind = 'operation' then Result := 'operation';
  end
  else if Product = 'ontovela' then
  begin
    if (Kind = 'twin') or (Kind = 'assertion') or (Kind = 'snapshot') or
      (Kind = 'effect') or (Kind = 'receipt') then
      Result := Kind;
  end;
end;

function PraxoCorrelationMapRef(const Product, Kind: UTF8String;
  RecordData: TJSONData; Trusted: Boolean): TPraxoCorrelationRef;
var
  CoreType: UTF8String;
  Obj, RefObj: TJSONObject;
  Field: TJSONData;
  VerifiedValue, HasVerified: Boolean;
  Ref: TPraxoCorrelationRef;
begin
  if (Product <> 'nomivela') and (Product <> 'eidovela') and
    (Product <> 'symbivela') and (Product <> 'rheovela') and
    (Product <> 'aegivela') and (Product <> 'harmovela') and
    (Product <> 'kelivela') and (Product <> 'ontovela') then
    PraxoCorrelationRaiseInvalid('unknown product: ' + Product);
  CoreType := ProductCoreType(Product, Kind);
  if CoreType = '' then
    PraxoCorrelationRaiseInvalid('unknown ' + Product + ' mapping kind: ' + Kind);
  Obj := PraxoCorrelationMappingRecord(RecordData, 'product record');
  RefObj := TJSONObject.Create;
  try
    PraxoCorrelationAddString(RefObj, 'source', Product);
    PraxoCorrelationAddString(RefObj, 'type', CoreType);
    PraxoCorrelationAddString(RefObj, 'id', PraxoCorrelationMappingText(Obj, 'id'));
    if PraxoCorrelationHasField(Obj, 'version') then
      PraxoCorrelationAddString(RefObj, 'version',
        PraxoCorrelationMappingText(Obj, 'version'));
    HasVerified := PraxoCorrelationHasField(Obj, 'verified');
    VerifiedValue := False;
    if HasVerified then
    begin
      Field := PraxoCorrelationField(Obj, 'verified');
      if not PraxoCorrelationStrictBool(Field, VerifiedValue) then
        PraxoCorrelationRaiseInvalid('verified must be boolean');
    end;
    if not Trusted then
      VerifiedValue := False;
    PraxoCorrelationAddBool(RefObj, 'verified', VerifiedValue);
    Ref := PraxoCorrelationValidateRef(RefObj, CoreType, not Trusted);
  finally
    RefObj.Free;
  end;
  Result := Ref;
end;

function MappedRecordId(RecordObj: TJSONObject; const Primary: UTF8String): TJSONObject;
var
  Field: TJSONData;
begin
  Result := TJSONObject.Create;
  Field := PraxoCorrelationField(RecordObj, Primary);
  if (Field <> nil) and PraxoCorrelationJsonTruthy(Field) then
    Result.Add('id', Field.Clone)
  else if PraxoCorrelationHasField(RecordObj, 'id') then
    Result.Add('id', PraxoCorrelationField(RecordObj, 'id').Clone)
  else
    Result.Add('id', TJSONNull.Create);
end;

function PraxoCorrelationMapNomivelaEvidence(
  RecordData: TJSONData): TPraxoCorrelationRef;
var
  Obj, Mapped: TJSONObject;
  Source, CorrelationId, EvidenceId: UTF8String;
  Field: TJSONData;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'NOMIVELA evidence');
  Source := PraxoCorrelationMappingText(Obj, 'source', 'evidence source');
  CorrelationId := PraxoCorrelationMappingText(Obj, 'correlationId', 'evidence correlationId');
  Field := PraxoCorrelationField(Obj, 'id');
  if (Field <> nil) and PraxoCorrelationJsonTruthy(Field) then
  begin
    if Field.JSONType <> jtString then
      PraxoCorrelationRaiseInvalid('NOMIVELA evidence id must be a string');
    EvidenceId := TJSONString(Field).AsString;
  end
  else
    EvidenceId := Source + ':' + CorrelationId;
  Mapped := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Mapped, 'id', EvidenceId);
    if PraxoCorrelationHasField(Obj, 'version') then
      Mapped.Add('version', PraxoCorrelationField(Obj, 'version').Clone);
    Result := PraxoCorrelationMapRef('nomivela', 'evidence', Mapped, False);
  finally
    Mapped.Free;
  end;
end;

function PraxoCorrelationMapEidovelaContext(RecordData: TJSONData;
  const Profile: UTF8String): TJSONObject;
var
  Obj, SubjectObj, PrincipalObj, ResultObj: TJSONObject;
  Issuer, SubjectId, Namespace, Composite: UTF8String;
  SubjectField, TenantField: TJSONData;
  Principal: TPraxoCorrelationRef;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'EIDOVELA verified context');
  if (Profile <> 'v2') and (Profile <> 'v3') then
    PraxoCorrelationRaiseInvalid('EIDOVELA profile must be v2 or v3');
  Issuer := PraxoCorrelationMappingText(Obj, 'issuer', 'EIDOVELA issuer');
  SubjectField := PraxoCorrelationField(Obj, 'subjectRef');
  if PraxoCorrelationTryObject(SubjectField, SubjectObj) then
    SubjectId := PraxoCorrelationMappingText(SubjectObj, 'id', 'EIDOVELA subjectRef.id')
  else if (SubjectField <> nil) and (SubjectField.JSONType = jtString) then
    SubjectId := PraxoCorrelationMappingText(Obj, 'subjectRef', 'EIDOVELA subjectRef')
  else
  begin
    PraxoCorrelationRaiseInvalid('EIDOVELA verified context requires subjectRef');
    SubjectId := '';
  end;
  Namespace := '';
  if Profile = 'v3' then
  begin
    if PraxoCorrelationHasField(Obj, 'tenant_id') then
      PraxoCorrelationRaiseInvalid('EIDOVELA v3 uses namespace, not legacy tenant_id');
    Namespace := PraxoCorrelationMappingText(Obj, 'namespace', 'EIDOVELA v3 namespace');
    Composite := Issuer + ':' + Namespace + ':' + SubjectId;
  end
  else
    Composite := Issuer + ':-:' + SubjectId;
  PrincipalObj := TJSONObject.Create;
  try
    PraxoCorrelationAddString(PrincipalObj, 'id', Composite);
    PraxoCorrelationAddString(PrincipalObj, 'version', Profile);
    if PraxoCorrelationHasField(Obj, 'verified') then
      PrincipalObj.Add('verified', PraxoCorrelationField(Obj, 'verified').Clone)
    else
      PraxoCorrelationAddBool(PrincipalObj, 'verified', False);
    Principal := PraxoCorrelationMapRef('eidovela', 'verifiedContext',
      PrincipalObj, False);
  finally
    PrincipalObj.Free;
  end;
  ResultObj := TJSONObject.Create;
  try
    PraxoCorrelationAddString(ResultObj, 'profile', Profile);
    PraxoCorrelationAddString(ResultObj, 'issuer', Issuer);
    ResultObj.Add('principalRef', PraxoCorrelationRefToJSON(Principal));
    if Profile = 'v3' then
      PraxoCorrelationAddString(ResultObj, 'namespace', Namespace)
    else
      ResultObj.Add('namespace', TJSONNull.Create);
    if (Profile = 'v2') and PraxoCorrelationHasField(Obj, 'tenant_id') then
    begin
      TenantField := PraxoCorrelationField(Obj, 'tenant_id');
      if (TenantField.JSONType <> jtString) or
        (Trim(TJSONString(TenantField).AsString) = '') then
        PraxoCorrelationRaiseInvalid('EIDOVELA raw tenant_id invalid');
      PraxoCorrelationAddString(ResultObj, 'rawTenantClaim',
        TJSONString(TenantField).AsString);
    end;
  except
    ResultObj.Free;
    raise;
  end;
  Result := ResultObj;
end;

function PraxoCorrelationMapSymbivelaRecord(
  RecordData: TJSONData): TPraxoCorrelationRef;
var
  Obj, Mapped: TJSONObject;
  Kind: string;
  Field: TJSONData;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'SYMBIVELA record');
  Field := PraxoCorrelationField(Obj, 'kind');
  if (Field <> nil) and (Field.JSONType = jtString) then
    Kind := TJSONString(Field).AsString
  else
    Kind := '';
  if Kind = 'approval' then
  begin
    Mapped := MappedRecordId(Obj, 'approval_id');
    try
      if PraxoCorrelationHasField(Obj, 'version') then
        Mapped.Add('version', PraxoCorrelationField(Obj, 'version').Clone);
      Result := PraxoCorrelationMapRef('symbivela', 'approval', Mapped, False);
    finally
      Mapped.Free;
    end;
  end
  else if Kind = 'humanDecision' then
  begin
    Mapped := MappedRecordId(Obj, 'decision_id');
    try
      if PraxoCorrelationHasField(Obj, 'version') then
        Mapped.Add('version', PraxoCorrelationField(Obj, 'version').Clone);
      Result := PraxoCorrelationMapRef('symbivela', 'humanDecision', Mapped, False);
    finally
      Mapped.Free;
    end;
  end
  else
    PraxoCorrelationRaiseInvalid('unknown SYMBIVELA mapping kind');
end;

function PraxoCorrelationMapRheovelaRecord(RecordData: TJSONData): TJSONObject;
var
  Obj, Mapped: TJSONObject;
  Kind: string;
  Field: TJSONData;
  Ref: TPraxoCorrelationRef;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'RHEOVELA record');
  Field := PraxoCorrelationField(Obj, 'kind');
  if (Field <> nil) and (Field.JSONType = jtString) then
    Kind := TJSONString(Field).AsString
  else
    Kind := '';
  if Kind = 'process' then
  begin
    Mapped := MappedRecordId(Obj, 'stream_id');
    try
      Ref := PraxoCorrelationMapRef('rheovela', 'process', Mapped, False);
    finally
      Mapped.Free;
    end;
  end
  else if Kind = 'event' then
  begin
    Mapped := TJSONObject.Create;
    try
      PraxoCorrelationAddString(Mapped, 'id', PraxoCorrelationMappingText(Obj, 'id'));
      Ref := PraxoCorrelationMapRef('rheovela', 'event', Mapped, False);
    finally
      Mapped.Free;
    end;
  end
  else
  begin
    PraxoCorrelationRaiseInvalid('unknown RHEOVELA mapping kind');
    Ref := PraxoCorrelationMakeRef('', '', '', '');
  end;
  Result := TJSONObject.Create;
  Result.Add('ref', PraxoCorrelationRefToJSON(Ref));
  PraxoCorrelationAddString(Result, 'orderingAuthority', 'rheovela');
end;

function PraxoCorrelationMapAegivelaRecord(RecordData: TJSONData): TJSONObject;
var
  Obj, Mapped: TJSONObject;
  Kind: UTF8String;
  Ref: TPraxoCorrelationRef;
begin
  Obj := PraxoCorrelationMappingRecord(RecordData, 'AEGIVELA record');
  Kind := PraxoCorrelationMappingText(Obj, 'kind');
  if (Kind <> 'policyEvaluation') and (Kind <> 'policyDecision') and
    (Kind <> 'approval') and (Kind <> 'grant') and (Kind <> 'evidence') then
    PraxoCorrelationRaiseInvalid('unknown AEGIVELA mapping kind');
  Mapped := TJSONObject.Create;
  try
    if PraxoCorrelationHasField(Obj, 'id') then
      Mapped.Add('id', PraxoCorrelationField(Obj, 'id').Clone)
    else
      Mapped.Add('id', TJSONNull.Create);
    if PraxoCorrelationHasField(Obj, 'version') then
      Mapped.Add('version', PraxoCorrelationField(Obj, 'version').Clone);
    Ref := PraxoCorrelationMapRef('aegivela', Kind, Mapped, False);
  finally
    Mapped.Free;
  end;
  Result := TJSONObject.Create;
  Result.Add('ref', PraxoCorrelationRefToJSON(Ref));
end;

end.
