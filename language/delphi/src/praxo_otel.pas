unit praxo_otel;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo, praxo_core, praxo_execution;

type
  EPraxoOtel = class(Exception)
  public
    Code: UTF8String;
    Status: Integer;
    constructor CreateCode(const ACode, AMessage: UTF8String; AStatus: Integer = 0);
  end;

  TPraxoOtelKeys = array of UTF8String;

  TPraxoOtelRequest = record
    Method, URL, ContentType, Body: UTF8String;
  end;

  TPraxoOtelResponse = record
    StatusCode: Integer;
    Body: UTF8String;
  end;

  TPraxoOtelTransport = function(const Request: TPraxoOtelRequest):
    TPraxoOtelResponse of object;
  TPraxoOtelClock = function: Int64;

  TPraxoOtelSink = class
  private
    FEndpoint, FServiceName: UTF8String;
    FAllowedDataKeys: TPraxoOtelKeys;
    FIncludeCorrelationIds: Boolean;
    FTransport: TPraxoOtelTransport;
    FClock: TPraxoOtelClock;
    FTimeoutMs: Integer;
    function Send(const Request: TPraxoOtelRequest): TPraxoOtelResponse;
  public
    constructor Create(const AEndpoint: UTF8String);
    procedure AllowDataKey(const Key: UTF8String);
    procedure Emit(const Event: TPraxoEvent);
    property Endpoint: UTF8String read FEndpoint write FEndpoint;
    property ServiceName: UTF8String read FServiceName write FServiceName;
    property AllowedDataKeys: TPraxoOtelKeys read FAllowedDataKeys write FAllowedDataKeys;
    property IncludeCorrelationIds: Boolean read FIncludeCorrelationIds
      write FIncludeCorrelationIds;
    property Transport: TPraxoOtelTransport read FTransport write FTransport;
    property Clock: TPraxoOtelClock read FClock write FClock;
    property TimeoutMs: Integer read FTimeoutMs write FTimeoutMs;
  end;

  TPraxoOtelMetrics = class
  private
    FEndpoint, FServiceName: UTF8String;
    FTransport: TPraxoOtelTransport;
    FClock: TPraxoOtelClock;
    FTimeoutMs: Integer;
  public
    constructor Create(const AEndpoint: UTF8String =
      'http://127.0.0.1:4318/v1/metrics');
    procedure RecordFailure(const Labels: TJSONObject); overload;
    procedure RecordFailure(const Code, Category, Operation: UTF8String);
      overload;
    property Endpoint: UTF8String read FEndpoint write FEndpoint;
    property ServiceName: UTF8String read FServiceName write FServiceName;
    property Transport: TPraxoOtelTransport read FTransport write FTransport;
    property Clock: TPraxoOtelClock read FClock write FClock;
    property TimeoutMs: Integer read FTimeoutMs write FTimeoutMs;
  end;

function SendOtelRequest(const Request: TPraxoOtelRequest;
  TimeoutMs: Integer): TPraxoOtelResponse;

implementation

uses Classes, DateUtils, fphttpclient;

const
  MaxOtelBody = 512;

constructor EPraxoOtel.CreateCode(const ACode, AMessage: UTF8String;
  AStatus: Integer);
begin
  inherited Create(AMessage);
  Code := ACode;
  Status := AStatus;
end;

function DefaultOtelClock: Int64;
var
  Utc: TDateTime;
  Year, Month, Day, Hour, Minute, Second, Milli: Word;
begin
  Utc := LocalTimeToUniversal(Now);
  DecodeDateTime(Utc, Year, Month, Day, Hour, Minute, Second, Milli);
  Result := DateTimeToUnix(Utc, True) * Int64(1000000000) +
    Int64(Milli) * 1000000;
end;

function StableId(const Text: UTF8String): UTF8String;
var
  I: Integer;
  Hash: LongWord;
begin
  Hash := LongWord($811C9DC5);
  for I := 1 to Length(Text) do
  begin
    Hash := Hash xor LongWord(Ord(Text[I]));
    Hash := LongWord((QWord(Hash) * QWord($01000193)) and QWord($FFFFFFFF));
  end;
  Result := LowerCase(IntToHex(Int64(Hash), 8));
end;

function OtelText(Value: TJSONData): UTF8String;
begin
  if Value = nil then Exit('');
  if Value.JSONType = jtNull then Exit('');
  if Value.JSONType = jtString then Exit(Value.AsString);
  Result := PraxoEncodeJSON(Value);
end;

function OtelAttribute(const Key, Value: UTF8String): TJSONObject;
var
  ValueObject: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('key', Key);
  ValueObject := TJSONObject.Create;
  ValueObject.Add('stringValue', Value);
  Result.Add('value', ValueObject);
end;

function EventKey(const Event: TPraxoEvent; const Stamp: UTF8String): UTF8String;
var
  DataText: UTF8String;
begin
  if Event.Data = nil then DataText := ''
  else DataText := PraxoEncodeJSON(Event.Data);
  Result := Event.SessionId + '|' + Event.RunId + '|' + Event.Kind + '|' +
    Stamp + '|' + DataText;
end;

function BuildPayload(Sink: TPraxoOtelSink; const Event: TPraxoEvent;
  Nanos: Int64): TJSONObject;
var
  Key, Stamp, TraceId, SpanId, Service, Name, Text: UTF8String;
  Data: TJSONObject;
  Value: TJSONData;
  I: Integer;
  Attributes, ResourceAttributes, ScopeSpans, Spans, ResourceSpans: TJSONArray;
  Span, Scope, Resource, ResourceSpan: TJSONObject;
begin
  Stamp := IntToStr(Nanos);
  Key := EventKey(Event, Stamp);
  TraceId := StableId('trace-a:' + Key) + StableId('trace-b:' + Key) +
    StableId('trace-c:' + Key) + StableId('trace-d:' + Key);
  SpanId := StableId('span-a:' + Key) + StableId('span-b:' + Key);

  Attributes := TJSONArray.Create;
  Attributes.Add(OtelAttribute('praxo.event.type', Event.Kind));
  if Sink.IncludeCorrelationIds then
  begin
    if Event.SessionId <> '' then
      Attributes.Add(OtelAttribute('praxo.session.id', Event.SessionId));
    if Event.RunId <> '' then
      Attributes.Add(OtelAttribute('praxo.run.id', Event.RunId));
  end;
  Attributes.Add(OtelAttribute('praxo.event.at', Stamp));
  if (Event.Data <> nil) and (Event.Data.JSONType = jtObject) then
  begin
    Data := TJSONObject(Event.Data);
    for I := 0 to High(Sink.AllowedDataKeys) do
    begin
      Name := Sink.AllowedDataKeys[I];
      Value := Data.Find(Name);
      if Value <> nil then
      begin
        Text := OtelText(Value);
        Attributes.Add(OtelAttribute('praxo.event.data.' + Name, Text));
      end;
    end;
  end;

  Span := TJSONObject.Create;
  Span.Add('traceId', TraceId);
  Span.Add('spanId', SpanId);
  Span.Add('name', 'praxo.' + Event.Kind);
  Span.Add('kind', 1);
  Span.Add('startTimeUnixNano', Stamp);
  Span.Add('endTimeUnixNano', Stamp);
  Span.Add('attributes', Attributes);

  Spans := TJSONArray.Create;
  Spans.Add(Span);
  Scope := TJSONObject.Create;
  Scope.Add('name', 'praxo-core');
  Scope.Add('spans', Spans);
  ScopeSpans := TJSONArray.Create;
  ScopeSpans.Add(Scope);

  Service := Sink.ServiceName;
  if Service = '' then Service := 'praxo-core';
  ResourceAttributes := TJSONArray.Create;
  ResourceAttributes.Add(OtelAttribute('service.name', Service));
  Resource := TJSONObject.Create;
  Resource.Add('attributes', ResourceAttributes);
  ResourceSpan := TJSONObject.Create;
  ResourceSpan.Add('resource', Resource);
  ResourceSpan.Add('scopeSpans', ScopeSpans);
  ResourceSpans := TJSONArray.Create;
  ResourceSpans.Add(ResourceSpan);

  Result := TJSONObject.Create;
  Result.Add('resourceSpans', ResourceSpans);
end;

constructor TPraxoOtelSink.Create(const AEndpoint: UTF8String);
begin
  inherited Create;
  FEndpoint := AEndpoint;
  FServiceName := 'praxo-core';
  SetLength(FAllowedDataKeys, 0);
  FIncludeCorrelationIds := False;
  FClock := @DefaultOtelClock;
  FTimeoutMs := 30000;
end;

procedure TPraxoOtelSink.AllowDataKey(const Key: UTF8String);
var
  Count: Integer;
begin
  Count := Length(FAllowedDataKeys);
  SetLength(FAllowedDataKeys, Count + 1);
  FAllowedDataKeys[Count] := Key;
end;

procedure TPraxoOtelSink.Emit(const Event: TPraxoEvent);
var
  Request: TPraxoOtelRequest;
  Response: TPraxoOtelResponse;
  Payload: TJSONObject;
  Sender: TPraxoOtelTransport;
  Nanos: Int64;
  Target: UTF8String;
begin
  Target := Trim(FEndpoint);
  if Target = '' then
    raise EPraxoOtel.CreateCode('OTEL_URL', 'otel: endpoint is required');
  Nanos := DefaultOtelClock;
  if Assigned(FClock) then Nanos := FClock();
  Payload := BuildPayload(Self, Event, Nanos);
  try
    Request.Method := 'POST';
    Request.URL := Target;
    Request.ContentType := 'application/json';
    Request.Body := PraxoEncodeJSON(Payload);
  finally
    Payload.Free;
  end;
  Sender := FTransport;
  if Assigned(Sender) then Response := Sender(Request) else Response := Send(Request);
  if (Response.StatusCode < 200) or (Response.StatusCode >= 300) then
    raise EPraxoOtel.CreateCode('OTEL_HTTP',
      'otel: HTTP ' + IntToStr(Response.StatusCode) + ': ' +
      Copy(Trim(Response.Body), 1, MaxOtelBody), Response.StatusCode);
end;

type
  TPraxoOtelResponseLimit = class
  private
    FLimit: Int64;
  public
    constructor Create(ALimit: Int64);
    procedure Check(Sender: TObject; const ContentLength: Int64;
      const TotalBytes: Int64);
  end;

constructor TPraxoOtelResponseLimit.Create(ALimit: Int64);
begin
  inherited Create;
  FLimit := ALimit;
end;

procedure TPraxoOtelResponseLimit.Check(Sender: TObject;
  const ContentLength: Int64; const TotalBytes: Int64);
begin
  if ((ContentLength > 0) and (ContentLength > FLimit)) or
    (TotalBytes > FLimit) then
    raise Exception.Create('response exceeds size limit');
end;

function SendOtelRequest(const Request: TPraxoOtelRequest;
  TimeoutMs: Integer): TPraxoOtelResponse;
var
  Client: TFPHTTPClient;
  RequestStream, ResponseStream: TStringStream;
  Guard: TPraxoOtelResponseLimit;
begin
  Result.StatusCode := 0;
  Result.Body := '';
  Client := TFPHTTPClient.Create(nil);
  RequestStream := TStringStream.Create(Request.Body);
  ResponseStream := TStringStream.Create('');
  Guard := TPraxoOtelResponseLimit.Create(16 * 1024 * 1024);
  try
    Client.OnDataReceived := @Guard.Check;
    Client.AllowRedirect := False;
    Client.ConnectTimeout := TimeoutMs;
    Client.IOTimeout := TimeoutMs;
    Client.RequestBody := RequestStream;
    Client.AddHeader('Content-Type', Request.ContentType);
    try
      Client.HTTPMethod(Request.Method, Request.URL, ResponseStream, []);
      Result.StatusCode := Client.ResponseStatusCode;
      Result.Body := ResponseStream.DataString;
    except
      on E: Exception do
      begin
        Result.StatusCode := Client.ResponseStatusCode;
        Result.Body := ResponseStream.DataString;
        if Result.StatusCode < 400 then
          raise EPraxoOtel.CreateCode('OTEL_HTTP',
            'otel: request failed: ' + E.Message);
      end;
    end;
  finally
    Client.Free;
    RequestStream.Free;
    ResponseStream.Free;
    Guard.Free;
  end;
end;

function TPraxoOtelSink.Send(const Request: TPraxoOtelRequest):
  TPraxoOtelResponse;
begin
  Result := SendOtelRequest(Request, FTimeoutMs);
end;

constructor TPraxoOtelMetrics.Create(const AEndpoint: UTF8String);
begin
  inherited Create;
  FEndpoint := AEndpoint;
  FServiceName := 'praxo-core';
  FClock := @DefaultOtelClock;
  FTimeoutMs := 30000;
end;

function BuildMetricsPayload(const Code, Category, Operation, Service: UTF8String;
  Nanos: Int64): TJSONObject;
var
  Stamp, ServiceName: UTF8String;
  Attributes, ResourceAttributes, ScopeMetrics, MetricsArray, DataPoints: TJSONArray;
  Point, Metric, SumValue, Scope, Resource, ResourceMetric: TJSONObject;
begin
  Stamp := IntToStr(Nanos);
  Attributes := TJSONArray.Create;
  Attributes.Add(OtelAttribute('code', Code));
  Attributes.Add(OtelAttribute('category', Category));
  Attributes.Add(OtelAttribute('operation', Operation));
  Point := TJSONObject.Create;
  Point.Add('attributes', Attributes);
  Point.Add('startTimeUnixNano', Stamp);
  Point.Add('timeUnixNano', Stamp);
  Point.Add('asInt', '1');
  DataPoints := TJSONArray.Create;
  DataPoints.Add(Point);
  SumValue := TJSONObject.Create;
  SumValue.Add('dataPoints', DataPoints);
  SumValue.Add('aggregationTemporality', 2);
  SumValue.Add('isMonotonic', True);
  Metric := TJSONObject.Create;
  Metric.Add('name', 'praxo.execution.failures');
  Metric.Add('description', 'Execution failures with bounded classification labels');
  Metric.Add('unit', '{failure}');
  Metric.Add('sum', SumValue);
  MetricsArray := TJSONArray.Create;
  MetricsArray.Add(Metric);
  Scope := TJSONObject.Create;
  Scope.Add('name', 'praxo-core');
  Scope.Add('metrics', MetricsArray);
  ScopeMetrics := TJSONArray.Create;
  ScopeMetrics.Add(Scope);
  ServiceName := Service;
  if ServiceName = '' then ServiceName := 'praxo-core';
  ResourceAttributes := TJSONArray.Create;
  ResourceAttributes.Add(OtelAttribute('service.name', ServiceName));
  Resource := TJSONObject.Create;
  Resource.Add('attributes', ResourceAttributes);
  ResourceMetric := TJSONObject.Create;
  ResourceMetric.Add('resource', Resource);
  ResourceMetric.Add('scopeMetrics', ScopeMetrics);
  Result := TJSONObject.Create;
  Result.Add('resourceMetrics', TJSONArray.Create);
  TJSONArray(Result.Find('resourceMetrics')).Add(ResourceMetric);
end;

procedure TPraxoOtelMetrics.RecordFailure(const Labels: TJSONObject);
const
  RequiredFields: array[0..2] of UTF8String =
    ('code', 'category', 'operation');
var
  I: Integer;
  Field: UTF8String;
  Data: TJSONData;
  Code, Category, Operation, Target, Bound: UTF8String;
  Nanos: Int64;
  Payload: TJSONObject;
  Request: TPraxoOtelRequest;
  Response: TPraxoOtelResponse;
  Sender: TPraxoOtelTransport;
begin
  if Labels = nil then
    raise EPraxoOtel.CreateCode('AGENT_INVALID_OPTIONS',
      'execution: metric labels must be an object');
  for I := 0 to Labels.Count - 1 do
    if not PraxoMetricLabelAllowed(Labels.Names[I]) then
      raise EPraxoOtel.CreateCode('AGENT_INVALID_OPTIONS',
        'execution: unbounded metric label: ' + Labels.Names[I]);
  if Labels.Count <> 3 then
    raise EPraxoOtel.CreateCode('AGENT_INVALID_OPTIONS',
      'execution: metric labels must be exactly code/category/operation');
  Code := '';
  Category := '';
  Operation := '';
  for I := 0 to High(RequiredFields) do
  begin
    Field := RequiredFields[I];
    Data := Labels.Find(Field);
    if (Data = nil) or (Data.JSONType <> jtString) or (Data.AsString = '') then
      raise EPraxoOtel.CreateCode('AGENT_INVALID_OPTIONS',
        'execution: missing metric label: ' + Field);
    if Field = 'code' then Code := Data.AsString
    else if Field = 'category' then Category := Data.AsString
    else Operation := Data.AsString;
  end;
  Target := Trim(FEndpoint);
  if Target = '' then
    raise EPraxoOtel.CreateCode('OTEL_URL', 'otel: endpoint is required');
  Nanos := DefaultOtelClock;
  if Assigned(FClock) then Nanos := FClock();
  Payload := BuildMetricsPayload(Code, Category, Operation, FServiceName, Nanos);
  try
    Request.Method := 'POST';
    Request.URL := Target;
    Request.ContentType := 'application/json';
    Request.Body := PraxoEncodeJSON(Payload);
  finally
    Payload.Free;
  end;
  Sender := FTransport;
  if Assigned(Sender) then Response := Sender(Request)
  else Response := SendOtelRequest(Request, FTimeoutMs);
  if (Response.StatusCode < 200) or (Response.StatusCode >= 300) then
  begin
    Bound := Copy(Trim(Response.Body), 1, MaxOtelBody);
    raise EPraxoOtel.CreateCode('OTEL_HTTP',
      'otel: HTTP ' + IntToStr(Response.StatusCode) + ': ' + Bound,
      Response.StatusCode);
  end;
end;

procedure TPraxoOtelMetrics.RecordFailure(const Code, Category, Operation: UTF8String);
var
  Labels: TJSONObject;
begin
  Labels := TJSONObject.Create;
  try
    Labels.Add('code', Code);
    Labels.Add('category', Category);
    Labels.Add('operation', Operation);
    RecordFailure(Labels);
  finally
    Labels.Free;
  end;
end;

end.
