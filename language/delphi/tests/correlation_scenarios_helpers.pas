unit correlation_scenarios_helpers;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types;

procedure AddInt(Obj: TJSONObject; const Name: UTF8String; Value: Int64);
procedure AddStrArray(Obj: TJSONObject; const Name: UTF8String;
  const Values: array of UTF8String);
function MapRefRecord(const Product, Kind, Id, Version: UTF8String;
  Trusted: Boolean = False): TPraxoCorrelationRef;
function JsonFieldString(Obj: TJSONObject; const Name: UTF8String): UTF8String;
function JsonFieldObj(Obj: TJSONObject; const Name: UTF8String): TJSONObject;
function JsonFieldArr(Obj: TJSONObject; const Name: UTF8String): TJSONArray;
function NewRun(const RunId: UTF8String): TPraxoCorrelationSnapshot;
function MapOntovelaEffectRecord: TJSONObject;

implementation

uses
  praxo_correlation_codec, praxo_correlation_validation,
  praxo_correlation_transitions, praxo_correlation_mapping;

procedure AddInt(Obj: TJSONObject; const Name: UTF8String; Value: Int64);
begin
  Obj.Add(Name, TJSONInt64Number.Create(Value));
end;

procedure AddStrArray(Obj: TJSONObject; const Name: UTF8String;
  const Values: array of UTF8String);
var
  Arr: TJSONArray;
  i: Integer;
begin
  Arr := TJSONArray.Create;
  for i := Low(Values) to High(Values) do
    Arr.Add(TJSONString.Create(Values[i]));
  Obj.Add(Name, Arr);
end;

function MapRefRecord(const Product, Kind, Id, Version: UTF8String;
  Trusted: Boolean = False): TPraxoCorrelationRef;
var
  Obj: TJSONObject;
begin
  Obj := TJSONObject.Create;
  try
    PraxoCorrelationAddString(Obj, 'id', Id);
    if Version <> '' then
      PraxoCorrelationAddString(Obj, 'version', Version);
    Result := PraxoCorrelationMapRef(Product, Kind, Obj, Trusted);
  finally
    Obj.Free;
  end;
end;

function JsonFieldString(Obj: TJSONObject; const Name: UTF8String): UTF8String;
var
  Field: TJSONData;
begin
  Field := PraxoCorrelationField(Obj, Name);
  if (Field = nil) or (Field.JSONType <> jtString) then
    raise Exception.Create('missing string field ' + Name);
  Result := TJSONString(Field).AsString;
end;

function JsonFieldObj(Obj: TJSONObject; const Name: UTF8String): TJSONObject;
var
  Field: TJSONData;
begin
  Field := PraxoCorrelationField(Obj, Name);
  if (Field = nil) or (Field.JSONType <> jtObject) then
    raise Exception.Create('missing object field ' + Name);
  Result := TJSONObject(Field);
end;

function JsonFieldArr(Obj: TJSONObject; const Name: UTF8String): TJSONArray;
var
  Field: TJSONData;
begin
  Field := PraxoCorrelationField(Obj, Name);
  if (Field = nil) or (Field.JSONType <> jtArray) then
    raise Exception.Create('missing array field ' + Name);
  Result := TJSONArray(Field);
end;

function NewRun(const RunId: UTF8String): TPraxoCorrelationSnapshot;
begin
  Result := PraxoCorrelationStartRun(False, Default(TPraxoCorrelationSnapshot),
    RunId, '', False, Default(TPraxoCorrelationHostContext));
end;

function MapOntovelaEffectRecord: TJSONObject;
var
  Evidence: TJSONObject;
begin
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'effectId', 'effect-1');
  PraxoCorrelationAddString(Result, 'stateKind', 'inferred');
  PraxoCorrelationAddString(Result, 'effectCertainty', 'unknown');
  Evidence := TJSONObject.Create;
  PraxoCorrelationAddString(Evidence, 'source', 'kelivela');
  PraxoCorrelationAddString(Evidence, 'type', 'receipt');
  PraxoCorrelationAddString(Evidence, 'id', 'rcpt-1');
  Result.Add('evidenceRef', Evidence);
  PraxoCorrelationAddBool(Result, 'cancelRequested', True);
  PraxoCorrelationAddBool(Result, 'cleanupConfirmed', False);
end;

end.
