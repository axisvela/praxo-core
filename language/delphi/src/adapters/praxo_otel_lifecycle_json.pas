unit praxo_otel_lifecycle_json;
{$mode objfpc}{$H+}

interface

uses fpjson, praxo_lifecycle;

function LifecycleAttribute(const Key, Value: UTF8String): TJSONObject;
function LifecycleWrap(Value: TJSONData; const RootKey, ScopeKey, ItemsKey: UTF8String): TJSONObject;
function LifecycleLinks(Links: TJSONArray): TJSONArray;
function LifecycleMetrics(const Item: TPraxoLifecycleRecord): TJSONObject;
function LifecycleBoundCode(const Code: UTF8String): UTF8String;

implementation

uses SysUtils;

function LifecycleAttribute(const Key, Value: UTF8String): TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('key', Key);
  Result.Add('value', TJSONObject.Create(['stringValue', Value]));
end;

function LifecycleWrap(Value: TJSONData; const RootKey, ScopeKey, ItemsKey: UTF8String): TJSONObject;
var Resource, Scope: TJSONObject; Values: TJSONArray;
begin
  if Value.JSONType = jtArray then Values := TJSONArray(Value)
  else begin Values := TJSONArray.Create; Values.Add(Value) end;
  Scope := TJSONObject.Create;
  Scope.Add('scope', TJSONObject.Create(['name', 'praxo-core.lifecycle-v1']));
  Scope.Add(ItemsKey, Values);
  Resource := TJSONObject.Create;
  Resource.Add('resource', TJSONObject.Create(['attributes',
    TJSONArray.Create([LifecycleAttribute('service.name', 'praxo-core')])]));
  Resource.Add(ScopeKey, TJSONArray.Create([Scope]));
  Result := TJSONObject.Create;
  Result.Add(RootKey, TJSONArray.Create([Resource]));
end;

function LifecycleLinks(Links: TJSONArray): TJSONArray;
var I: Integer; Source, Link: TJSONObject;
begin
  Result := TJSONArray.Create;
  for I := 0 to Links.Count - 1 do
  begin
    Source := TJSONObject(Links[I]);
    Link := TJSONObject.Create(['traceId', Source.Get('traceId', ''),
      'spanId', Source.Get('spanId', '')]);
    if Source.Find('tracestate').JSONType = jtString then
      Link.Add('traceState', Source.Get('tracestate', ''));
    Result.Add(Link);
  end;
end;

function LifecycleBoundCode(const Code: UTF8String): UTF8String;
const Codes = '|AGENT_POLICY_DENIED|AGENT_TOOL_NOT_ALLOWED|AGENT_CANCELLED|AGENT_ABORTED|' +
  'AGENT_DEADLINE_EXCEEDED|MODEL_RESPONSE|MODEL_GENERATION_FAILED|TOOL_INVOCATION_FAILED|' +
  'AGENT_MAX_STEPS|AGENT_MAX_TOKENS|MODEL_OPERATION_UNSUPPORTED|EXECUTION_INTERNAL|' +
  'EXECUTION_CLEANUP_FAILED|POLICY_BACKEND_FAILED|';
begin
  Result := Code;
  if Code = '' then Exit('OK');
  if Pos('|' + Code + '|', Codes) = 0 then Result := 'EXECUTION_INTERNAL';
end;

function LifecycleMetrics(const Item: TPraxoLifecycleRecord): TJSONObject;
var Metrics, Points, Attributes: TJSONArray; Metric, Point, Data: TJSONObject;
  I, Count: Integer; Name, Category, Operation: UTF8String;
begin
  Result := nil;
  Count := 0;
  if Item.Name = 'agent.run' then Count := 2
  else if (Item.Name = 'model.attempt') or (Item.Name = 'tool.attempt') then Count := 1;
  if Count = 0 then Exit;
  Metrics := TJSONArray.Create;
  for I := 0 to Count - 1 do
  begin
    Name := 'praxo.execution.attempts';
    if Item.Name = 'agent.run' then Name := 'praxo.execution.runs';
    if I = 1 then Name := 'praxo.execution.run.duration';
    Category := 'internal';
    if Item.Code = '' then Category := 'none'
    else if Item.Outcome = 'policy-denied' then Category := 'governance'
    else if (Item.Outcome = 'timeout') or (Item.Outcome = 'cancelled') then Category := 'lifecycle'
    else if Item.Name = 'model.attempt' then Category := 'model'
    else if Item.Name = 'tool.attempt' then Category := 'tool';
    Operation := Item.Name;
    if Operation = 'agent.run' then Operation := 'run.execute';
    Attributes := TJSONArray.Create;
    Attributes.Add(LifecycleAttribute('code', LifecycleBoundCode(Item.Code)));
    Attributes.Add(LifecycleAttribute('category', Category));
    Attributes.Add(LifecycleAttribute('operation', Operation));
    Point := TJSONObject.Create;
    Point.Add('attributes', Attributes);
    Point.Add('startTimeUnixNano', IntToStr(Item.StartedNs));
    Point.Add('timeUnixNano', IntToStr(Item.EndedNs));
    Points := TJSONArray.Create;
    Points.Add(Point);
    Data := TJSONObject.Create;
    Data.Add('dataPoints', Points);
    Metric := TJSONObject.Create(['name', Name]);
    if I = 1 then
    begin
      Metric.Add('unit', 's');
      Point.Add('count', '1');
      Point.Add('sum', Item.DurationNs / 1000000000.0);
      Data.Add('aggregationTemporality', 1);
      Metric.Add('histogram', Data);
    end
    else
    begin
      Point.Add('asInt', '1');
      Data.Add('aggregationTemporality', 1);
      Data.Add('isMonotonic', True);
      Metric.Add('sum', Data);
    end;
    Metrics.Add(Metric);
  end;
  Result := LifecycleWrap(Metrics, 'resourceMetrics', 'scopeMetrics', 'metrics');
end;

end.
