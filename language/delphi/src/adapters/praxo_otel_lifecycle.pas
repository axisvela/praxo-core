unit praxo_otel_lifecycle;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo_lifecycle, praxo_otel;

type
  TPraxoOtelLifecycle = class
  private
    FActive: TJSONArray;
    FQueue: TJSONArray;
    FLinks: TJSONArray;
    FParent: TJSONObject;
    FCapacity: Integer;
    FDropped: Integer;
    FIncludeIds: Boolean;
    FEndpoint: UTF8String;
    FTransport: TPraxoOtelTransport;
    procedure Enqueue(Value: TJSONObject);
  public
    constructor Create(const Endpoint: UTF8String; Capacity: Integer = 256);
    destructor Destroy; override;
    procedure SetPropagation(Headers: TJSONObject; Links: TJSONArray);
    procedure Observe(const Item: TPraxoLifecycleRecord);
    function Flush: Boolean;
    function Pending: Integer;
    property Dropped: Integer read FDropped;
    property IncludeCorrelationIds: Boolean read FIncludeIds write FIncludeIds;
    property Transport: TPraxoOtelTransport read FTransport write FTransport;
  end;

implementation

uses praxo, praxo_correlation_observation, praxo_otel_lifecycle_json;

constructor TPraxoOtelLifecycle.Create(const Endpoint: UTF8String; Capacity: Integer);
begin
  inherited Create;
  if (Capacity < 1) or (Capacity > 65536) then
    raise EPraxoOtel.CreateCode('AGENT_INVALID_OPTIONS', 'invalid queue capacity');
  FCapacity := Capacity;
  FEndpoint := ExcludeTrailingPathDelimiter(Endpoint);
  FActive := TJSONArray.Create;
  FQueue := TJSONArray.Create;
  FLinks := TJSONArray.Create;
end;

destructor TPraxoOtelLifecycle.Destroy;
begin
  FActive.Free;
  FQueue.Free;
  FLinks.Free;
  FParent.Free;
  inherited Destroy;
end;

procedure TPraxoOtelLifecycle.SetPropagation(Headers: TJSONObject; Links: TJSONArray);
var Parent, Link: TJSONObject; NewLinks: TJSONArray; I: Integer;
begin
  if FActive.Count <> 0 then
    raise EPraxoOtel.CreateCode('AGENT_INVALID_OPTIONS', 'active lifecycle');
  Parent := nil;
  NewLinks := TJSONArray.Create;
  try
    if Headers <> nil then Parent := PraxoCorrelationDecodeObservation(Headers);
    if Links <> nil then
    begin
      if Links.Count > 16 then
        raise EPraxoOtel.CreateCode('AGENT_CORRELATION_INVALID', 'too many links');
      for I := 0 to Links.Count - 1 do
      begin
        Link := PraxoCorrelationDecodeObservation(Links.Items[I]);
        NewLinks.Add(Link);
      end;
    end;
    FParent.Free;
    FParent := Parent;
    Parent := nil;
    FLinks.Free;
    FLinks := NewLinks;
    NewLinks := nil;
  finally Parent.Free; NewLinks.Free end;
end;

procedure TPraxoOtelLifecycle.Enqueue(Value: TJSONObject);
begin
  if FQueue.Count >= FCapacity then
  begin
    Inc(FDropped);
    Value.Free;
  end
  else FQueue.Add(Value);
end;

procedure TPraxoOtelLifecycle.Observe(const Item: TPraxoLifecycleRecord);
var
  I, Index: Integer;
  Span, Parent, Entry, Metric: TJSONObject;
  TraceId, ParentId, SpanId: UTF8String;
begin
  if Item.Phase = 'start' then
  begin
    if FActive.Count >= FCapacity then begin Inc(FDropped); Exit end;
    TraceId := StringReplace(PraxoLifecycleNewId, '-', '', [rfReplaceAll]);
    SpanId := Copy(StringReplace(PraxoLifecycleNewId, '-', '', [rfReplaceAll]), 1, 16);
    ParentId := '';
    Parent := nil;
    for I := 0 to FActive.Count - 1 do
      if TJSONObject(FActive[I]).Get('id', '') = Item.ParentId then
        Parent := TJSONObject(TJSONObject(FActive[I]).Find('span'));
    if Parent <> nil then
    begin TraceId := Parent.Get('traceId', ''); ParentId := Parent.Get('spanId', '') end
    else if (Item.Name = 'agent.run') and (FParent <> nil) then
    begin TraceId := FParent.Get('traceId', ''); ParentId := FParent.Get('spanId', '') end;
    Span := TJSONObject.Create;
    Span.Add('traceId', TraceId);
    Span.Add('spanId', SpanId);
    if ParentId <> '' then Span.Add('parentSpanId', ParentId);
    if (FParent <> nil) and (FParent.Find('tracestate').JSONType = jtString) then
      Span.Add('traceState', FParent.Get('tracestate', ''));
    Span.Add('name', Item.Name);
    Span.Add('kind', 1);
    Span.Add('startTimeUnixNano', IntToStr(Item.StartedNs));
    Span.Add('attributes', TJSONArray.Create);
    if FIncludeIds then
    begin
      TJSONArray(Span.Find('attributes')).Add(LifecycleAttribute('praxo.run.id', Item.RunId));
      TJSONArray(Span.Find('attributes')).Add(LifecycleAttribute('praxo.lifecycle.id', Item.Id));
    end;
    if Item.Name = 'agent.run' then Span.Add('links', LifecycleLinks(FLinks));
    Entry := TJSONObject.Create;
    Entry.Add('id', Item.Id);
    Entry.Add('span', Span);
    FActive.Add(Entry);
    Exit;
  end;
  Index := -1;
  for I := 0 to FActive.Count - 1 do
    if TJSONObject(FActive[I]).Get('id', '') = Item.Id then Index := I;
  if Index < 0 then Exit;
  Span := TJSONObject(TJSONObject(FActive[Index]).Find('span').Clone);
  FActive.Delete(Index);
  Span.Add('endTimeUnixNano', IntToStr(Item.EndedNs));
  TJSONArray(Span.Find('attributes')).Add(LifecycleAttribute('praxo.outcome', Item.Outcome));
  if Item.Code <> '' then
    TJSONArray(Span.Find('attributes')).Add(LifecycleAttribute('code', LifecycleBoundCode(Item.Code)));
  I := 0;
  if Item.Outcome = 'completed' then I := 1
  else if (Item.Outcome = 'failed') or (Item.Outcome = 'timeout') then I := 2;
  Span.Add('status', TJSONObject.Create(['code', I]));
  Entry := TJSONObject.Create;
  Entry.Add('traces', LifecycleWrap(Span, 'resourceSpans', 'scopeSpans', 'spans'));
  Metric := LifecycleMetrics(Item);
  if Metric <> nil then Entry.Add('metrics', Metric);
  Enqueue(Entry);
end;

function TPraxoOtelLifecycle.Pending: Integer;
begin Result := FQueue.Count end;

function TPraxoOtelLifecycle.Flush: Boolean;
const Signals: array[0..1] of UTF8String = ('traces', 'metrics');
var Request: TPraxoOtelRequest; Response: TPraxoOtelResponse;
  Entry: TJSONObject; I: Integer; Value: TJSONData;
begin
  Result := False;
  try
    while FQueue.Count > 0 do
    begin
      Entry := TJSONObject(FQueue[0]);
      for I := 0 to 1 do
      begin
        Value := Entry.Find(Signals[I]);
        if Value = nil then Continue;
        Request.Method := 'POST';
        Request.URL := FEndpoint + '/v1/' + Signals[I];
        Request.ContentType := 'application/json';
        Request.Body := PraxoEncodeJSON(Value);
        if Assigned(FTransport) then Response := FTransport(Request)
        else Response := SendOtelRequest(Request, 5000);
        if (Response.StatusCode < 200) or (Response.StatusCode >= 300) then Exit;
        Entry.Delete(Signals[I]);
      end;
      FQueue.Delete(0);
    end;
    Result := True;
  except Result := False end;
end;

end.
