program lifecycle_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo, praxo_agent, praxo_candidate_types,
  praxo_candidate_errors, praxo_lifecycle, praxo_otel, praxo_otel_lifecycle,
  execution_test_support;

type
  TRecorder = class
    Items: array of TPraxoLifecycleRecord;
    Adapter: TPraxoOtelLifecycle;
    FailObserver, Deny, Retry, FailTransport: Boolean;
    Bodies: UTF8String;
    Sends: Integer;
    procedure Observe(const Item: TPraxoLifecycleRecord);
    function Policy(const Kind: UTF8String): Boolean;
    function Middleware(const Messages: TJSONArray; OnDelta: TPraxoAgentDeltaHook;
      const Next: TPraxoModelInvoke): TJSONObject;
    function Send(const Request: TPraxoOtelRequest): TPraxoOtelResponse;
    function Ends(const Name: UTF8String): Integer;
    procedure Balanced;
  end;

var DenyPolicy: Boolean;

function PolicyHook(const Kind: UTF8String): Boolean;
begin Result := not DenyPolicy end;

procedure TRecorder.Observe(const Item: TPraxoLifecycleRecord);
begin
  SetLength(Items, Length(Items) + 1);
  Items[High(Items)] := Item;
  Adapter.Observe(Item);
  if FailObserver then raise Exception.Create('private observer fault');
end;

function TRecorder.Policy(const Kind: UTF8String): Boolean;
begin Result := not Deny end;

function TRecorder.Middleware(const Messages: TJSONArray; OnDelta: TPraxoAgentDeltaHook;
  const Next: TPraxoModelInvoke): TJSONObject;
begin
  if Retry then begin Result := Next(Messages, OnDelta); Result.Free end;
  Result := Next(Messages, OnDelta);
end;

function TRecorder.Send(const Request: TPraxoOtelRequest): TPraxoOtelResponse;
begin
  Inc(Sends);
  Bodies := Bodies + Request.Body;
  Result.StatusCode := 200;
  if FailTransport then Result.StatusCode := 503;
  Result.Body := '';
end;

function TRecorder.Ends(const Name: UTF8String): Integer;
var I: Integer;
begin
  Result := 0;
  for I := 0 to High(Items) do
    if (Items[I].Phase = 'end') and (Items[I].Name = Name) then Inc(Result);
end;

procedure TRecorder.Balanced;
var I, J, Found: Integer;
begin
  for I := 0 to High(Items) do
    if Items[I].Phase = 'start' then
    begin
      Found := 0;
      for J := I + 1 to High(Items) do
        if (Items[J].Phase = 'end') and (Items[J].Id = Items[I].Id) then
        begin
          Inc(Found);
          Check(Items[J].EndedNs >= Items[J].StartedNs, 'nonnegative duration');
        end;
      Check(Found = 1, 'one terminal observation');
      if Items[I].ParentId <> '' then
      begin
        Found := 0;
        for J := 0 to I - 1 do
          if (Items[J].Id = Items[I].ParentId) and (Items[J].Phase = 'start') then Inc(Found);
        Check(Found = 1, 'parent started first');
      end;
    end;
end;

procedure RunCase(const Script: UTF8String; Deny, Retry, Broken, ToolFailure: Boolean);
var Host: TExecHost; O: TPraxoCandidateOptions; R: TPraxoAgentResult;
  Info: TPraxoCandidateClass; Rec: TRecorder; Success: Boolean; I: Integer;
begin
  Host := NewHost(Script);
  Rec := TRecorder.Create;
  Rec.Adapter := TPraxoOtelLifecycle.Create('http://localhost:4318');
  try
    Rec.Deny := Deny;
    Rec.Retry := Retry;
    Rec.FailObserver := Broken;
    Rec.Adapter.Transport := @Rec.Send;
    BaseOptions(O, ['a', 'b']);
    DenyPolicy := Deny;
    O.Policy := @PolicyHook;
    O.LifecycleObserver := @Rec.Observe;
    if Retry then begin SetLength(O.ModelMiddleware, 1); O.ModelMiddleware[0] := @Rec.Middleware end;
    if ToolFailure then Host.FailInvokeName := 'a';
    Success := RunOptions(Host, O, Info, R);
    Check(Success = not (Deny or ToolFailure), 'expected execution result');
    FreeResult(R);
    Rec.Balanced;
    Check(Rec.Ends('agent.run') = 1, 'one run');
    if Deny then
    begin
      Check(Rec.Ends('model.attempt') = 0, 'denial has no physical attempt');
      Check(Rec.Items[High(Rec.Items)].Outcome = 'policy-denied', 'denial outcome');
    end
    else if Retry then
    begin
      Check(Rec.Ends('model.generate') = 1, 'one logical action');
      Check(Rec.Ends('model.attempt') = 2, 'physical attempts');
    end;
    if ToolFailure then Check(Rec.Ends('tool.attempt') = 2, 'batch drains both attempts');
    for I := 0 to High(Rec.Items) do
      if (Rec.Items[I].Phase = 'start') and (Rec.Items[I].Name = 'model.attempt') then
        Check(Rec.Items[I].ParentId <> Rec.Items[0].Id, 'attempt belongs to action');
    Check(Rec.Sends = 0, 'no export on execution thread');
    Rec.FailTransport := True;
    Check(not Rec.Adapter.Flush, 'failed flush retained');
    Check(Rec.Adapter.Pending > 0, 'pending retained');
    Rec.FailTransport := False;
    Check(Rec.Adapter.Flush, 'flush succeeds');
    Check(Rec.Adapter.Pending = 0, 'queue drained');
    Check(Pos('private', Rec.Bodies) = 0, 'private data absent');
    Check(Pos('praxo.run.id', Rec.Bodies) = 0, 'IDs default off');
    Check(Pos('praxo.execution.runs', Rec.Bodies) > 0, 'run metrics');
    Check(Pos('praxo.execution.run.duration', Rec.Bodies) > 0, 'duration metric');
  finally Rec.Adapter.Free; Rec.Free; Host.Free end;
end;

procedure PropagationAndBounds;
var Adapter: TPraxoOtelLifecycle; Rec: TRecorder; Headers: TJSONObject;
  Links: TJSONArray; Run, Action: TPraxoLifecycleScope; Rejected: Boolean;
begin
  Rec := TRecorder.Create;
  Adapter := TPraxoOtelLifecycle.Create('http://localhost:4318', 1);
  Headers := TJSONObject.Create(['traceparent',
    '00-12345678901234567890123456789012-1234567890123456-01', 'tracestate', 'vendor=value']);
  Links := TJSONArray.Create;
  Links.Add(Headers.Clone);
  try
    Adapter.Transport := @Rec.Send;
    Adapter.SetPropagation(Headers, Links);
    Run := TPraxoLifecycleScope.CreateRun('private-run', @Adapter.Observe);
    Action := TPraxoLifecycleScope.Create('model.generate');
    Action.Free;
    Run.Free;
    Check(Adapter.Dropped = 1, 'bounded active storage');
    Check(Adapter.Pending = 1, 'bounded export queue');
    Check(Adapter.Flush, 'propagation flush');
    Check(Pos('"links"', Rec.Bodies) > 0, 'links exported');
    Check(Pos('12345678901234567890123456789012', Rec.Bodies) > 0, 'remote trace adopted');
    Headers.Strings['traceparent'] := '00-ABC45678901234567890123456789012-1234567890123456-01';
    Rejected := False;
    try Adapter.SetPropagation(Headers, nil); except Rejected := True end;
    Check(Rejected, 'strict lowercase propagation');
  finally Links.Free; Headers.Free; Adapter.Free; Rec.Free end;
end;

begin
  RunCase('[{"content":"private output"}]', False, False, False, False);
  RunCase('[{"content":"private output"}]', True, False, False, False);
  RunCase('[{"content":"discard"},{"content":"private output"}]', False, True, False, False);
  RunCase('[{"content":"private output"}]', False, False, True, False);
  RunCase('[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}},{"id":"2","name":"b","arguments":{}}]}]',
    False, False, False, True);
  PropagationAndBounds;
  WriteLn('lifecycle-v1: topology, denial, retries, batch, isolation, OTLP privacy/queue/propagation passed');
end.
