program http_integration;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo, praxo_core, praxo_openai, praxo_anthropic,
  praxo_gemini, praxo_mcp, praxo_harmovela, praxo_otel;

type
  TDeltaCollector = class
  public
    Text: UTF8String;
    procedure Add(const Delta: UTF8String);
  end;

procedure TDeltaCollector.Add(const Delta: UTF8String);
begin
  Text := Text + Delta;
end;

procedure Check(Condition: Boolean; const Detail: UTF8String);
begin
  if not Condition then
  begin
    WriteLn('FAIL: ', Detail);
    Halt(1);
  end;
end;

function ProviderMessages: TJSONArray;
begin
  Result := TJSONArray(PraxoParseJSON(
    '[{"role":"user","content":"hi"}]'));
end;

function EmptyTools: TJSONArray;
begin
  Result := TJSONArray.Create;
end;

function MakeEvent: TPraxoEvent;
begin
  Result.Kind := 'tool.call';
  Result.SessionId := 's1';
  Result.RunId := 'run-1';
  Result.Data := PraxoParseJSON('{"name":"echo"}');
end;

procedure ExpectProviderError(const Name: UTF8String; Base: UTF8String;
  TimeoutMs: Integer);
var
  Messages, Tools: TJSONArray;
  OpenAI: TPraxoOpenAIAdapter;
  Anthropic: TPraxoAnthropicAdapter;
  Gemini: TPraxoGeminiAdapter;
  Code: UTF8String;
begin
  Messages := ProviderMessages;
  Tools := EmptyTools;
  try
    OpenAI := TPraxoOpenAIAdapter.Create(Base, 'test');
    Anthropic := TPraxoAnthropicAdapter.Create(Base, 'claude-test');
    Gemini := TPraxoGeminiAdapter.Create(Base, 'test');
    try
      OpenAI.APIKey := 'key';
      OpenAI.TimeoutMs := TimeoutMs;
      Code := '';
      try
        OpenAI.Generate(Messages, Tools, 'auto').Free;
      except
        on E: EPraxoProvider do Code := E.Code;
      end;
      Check(Code = 'PROVIDER_HTTP', Name + ' openai code ' + Code);

      Anthropic.APIKey := 'key';
      Anthropic.TimeoutMs := TimeoutMs;
      Code := '';
      try
        Anthropic.Generate(Messages, Tools, 'auto').Free;
      except
        on E: EPraxoProvider do Code := E.Code;
      end;
      Check(Code = 'PROVIDER_HTTP', Name + ' anthropic code ' + Code);

      Gemini.APIKey := 'key';
      Gemini.TimeoutMs := TimeoutMs;
      Code := '';
      try
        Gemini.Generate(Messages, Tools, 'auto').Free;
      except
        on E: EPraxoProvider do Code := E.Code;
      end;
      Check(Code = 'PROVIDER_HTTP', Name + ' gemini code ' + Code);
    finally
      OpenAI.Free;
      Anthropic.Free;
      Gemini.Free;
    end;
  finally
    Messages.Free;
    Tools.Free;
  end;
end;

procedure TestProviderSuccess(Base: UTF8String);
var
  Messages, Tools: TJSONArray;
  OpenAI: TPraxoOpenAIAdapter;
  Anthropic: TPraxoAnthropicAdapter;
  Gemini: TPraxoGeminiAdapter;
  Response: TJSONObject;
  Collector: TDeltaCollector;
begin
  Messages := ProviderMessages;
  Tools := EmptyTools;
  try
    OpenAI := TPraxoOpenAIAdapter.Create(Base + '/ok', 'test');
    try
      OpenAI.APIKey := 'key';
      OpenAI.TimeoutMs := 3000;
      Response := OpenAI.Generate(Messages, Tools, 'auto');
      try
        Check(Response.Get('content', '') = 'hello', 'openai content');
      finally
        Response.Free;
      end;
      Collector := TDeltaCollector.Create;
      try
        Response := OpenAI.GenerateStream(Messages, Tools, 'auto', @Collector.Add);
        try
          Check(Collector.Text = 'hello', 'openai stream deltas');
          Check(Response.Get('content', '') = 'hello', 'openai stream content');
        finally
          Response.Free;
        end;
      finally
        Collector.Free;
      end;
    finally
      OpenAI.Free;
    end;

    Anthropic := TPraxoAnthropicAdapter.Create(Base + '/ok', 'claude-test');
    try
      Anthropic.APIKey := 'key';
      Anthropic.TimeoutMs := 3000;
      Response := Anthropic.Generate(Messages, Tools, 'auto');
      try
        Check(Response.Get('content', '') = 'hello', 'anthropic content');
      finally
        Response.Free;
      end;
      Collector := TDeltaCollector.Create;
      try
        Response := Anthropic.GenerateStream(Messages, Tools, 'auto', @Collector.Add);
        try
          Check(Collector.Text = 'hello', 'anthropic stream deltas');
          Check(Response.Get('content', '') = 'hello', 'anthropic stream content');
        finally
          Response.Free;
        end;
      finally
        Collector.Free;
      end;
    finally
      Anthropic.Free;
    end;

    Gemini := TPraxoGeminiAdapter.Create(Base + '/ok', 'test');
    try
      Gemini.APIKey := 'key';
      Gemini.TimeoutMs := 3000;
      Response := Gemini.Generate(Messages, Tools, 'auto');
      try
        Check(Response.Get('content', '') = 'hello', 'gemini content');
      finally
        Response.Free;
      end;
      Collector := TDeltaCollector.Create;
      try
        Response := Gemini.GenerateStream(Messages, Tools, 'auto', @Collector.Add);
        try
          Check(Collector.Text = 'hello', 'gemini stream deltas');
          Check(Response.Get('content', '') = 'hello', 'gemini stream content');
        finally
          Response.Free;
        end;
      finally
        Collector.Free;
      end;
    finally
      Gemini.Free;
    end;
  finally
    Messages.Free;
    Tools.Free;
  end;
end;

procedure TestEvents(Base: UTF8String; TimeoutMs: Integer; ExpectSuccess: Boolean);
var
  Event: TPraxoEvent;
  Harmovela: TPraxoHarmovelaSink;
  Otel: TPraxoOtelSink;
  Metrics: TPraxoOtelMetrics;
  Code: UTF8String;
  Data: TJSONData;
begin
  Event := MakeEvent;
  Data := Event.Data;
  try
    if ExpectSuccess then
    begin
      Harmovela := TPraxoHarmovelaSink.Create(Base + '/ok');
      try
        Harmovela.TimeoutMs := TimeoutMs;
        Harmovela.Emit(Event);
      finally
        Harmovela.Free;
      end;
      Otel := TPraxoOtelSink.Create(Base + '/ok/v1/traces');
      try
        Otel.TimeoutMs := TimeoutMs;
        Otel.AllowDataKey('name');
        Otel.Emit(Event);
      finally
        Otel.Free;
      end;
      Metrics := TPraxoOtelMetrics.Create(Base + '/ok/v1/metrics');
      try
        Metrics.TimeoutMs := TimeoutMs;
        Metrics.RecordFailure('AGENT_MAX_STEPS', 'resource', 'run.execute');
      finally
        Metrics.Free;
      end;
    end
    else
    begin
      Harmovela := TPraxoHarmovelaSink.Create(Base + '/redirect');
      try
        Harmovela.TimeoutMs := TimeoutMs;
        Code := '';
        try
          Harmovela.Emit(Event);
        except
          on E: EPraxoHarmovela do Code := E.Code;
        end;
        Check(Code = 'HARMOVELA_HTTP', 'harmovela redirect code ' + Code);
      finally
        Harmovela.Free;
      end;
      Otel := TPraxoOtelSink.Create(Base + '/redirect/v1/traces');
      try
        Otel.TimeoutMs := TimeoutMs;
        Code := '';
        try
          Otel.Emit(Event);
        except
          on E: EPraxoOtel do Code := E.Code;
        end;
        Check(Code = 'OTEL_HTTP', 'otel trace redirect code ' + Code);
      finally
        Otel.Free;
      end;
      Metrics := TPraxoOtelMetrics.Create(Base + '/redirect/v1/metrics');
      try
        Metrics.TimeoutMs := TimeoutMs;
        Code := '';
        try
          Metrics.RecordFailure('AGENT_MAX_STEPS', 'resource', 'run.execute');
        except
          on E: EPraxoOtel do Code := E.Code;
        end;
        Check(Code = 'OTEL_HTTP', 'otel metrics redirect code ' + Code);
      finally
        Metrics.Free;
      end;
    end;
  finally
    Data.Free;
  end;
end;

procedure TestEventFailure(Base: UTF8String; TimeoutMs: Integer;
  const Prefix: UTF8String);
var
  Event: TPraxoEvent;
  Harmovela: TPraxoHarmovelaSink;
  Otel: TPraxoOtelSink;
  Metrics: TPraxoOtelMetrics;
  Code: UTF8String;
  Data: TJSONData;
begin
  Event := MakeEvent;
  Data := Event.Data;
  try
    Harmovela := TPraxoHarmovelaSink.Create(Base + '/' + Prefix);
    try
      Harmovela.TimeoutMs := TimeoutMs;
      Code := '';
      try
        Harmovela.Emit(Event);
      except
        on E: EPraxoHarmovela do Code := E.Code;
      end;
      Check(Code = 'HARMOVELA_HTTP', Prefix + ' harmovela code ' + Code);
    finally
      Harmovela.Free;
    end;
    Otel := TPraxoOtelSink.Create(Base + '/' + Prefix + '/v1/traces');
    try
      Otel.TimeoutMs := TimeoutMs;
      Code := '';
      try
        Otel.Emit(Event);
      except
        on E: EPraxoOtel do Code := E.Code;
      end;
      Check(Code = 'OTEL_HTTP', Prefix + ' otel trace code ' + Code);
    finally
      Otel.Free;
    end;
    Metrics := TPraxoOtelMetrics.Create(Base + '/' + Prefix + '/v1/metrics');
    try
      Metrics.TimeoutMs := TimeoutMs;
      Code := '';
      try
        Metrics.RecordFailure('AGENT_MAX_STEPS', 'resource', 'run.execute');
      except
        on E: EPraxoOtel do Code := E.Code;
      end;
      Check(Code = 'OTEL_HTTP', Prefix + ' otel metrics code ' + Code);
    finally
      Metrics.Free;
    end;
  finally
    Data.Free;
  end;
end;

procedure TestMcpSuccess(Base: UTF8String);
var
  Transport: TPraxoHttpMcpTransport;
  Client: TPraxoMcpClient;
  Tools: TJSONArray;
  Args: TJSONObject;
  ResultData: TJSONData;
begin
  Transport := TPraxoHttpMcpTransport.Create(Base + '/ok/mcp');
  Client := TPraxoMcpClient.Create(Transport, '2025-03-26', 3000);
  try
    Client.Start;
    Check(Client.ProtocolVersion = '2025-03-26', 'mcp protocol version');
    Tools := Client.ListTools;
    try
      Check(Tools.Count = 1, 'mcp tools');
      Check(TJSONObject(Tools.Items[0]).Get('name', '') = 'echo', 'mcp tool name');
    finally
      Tools.Free;
    end;
    Args := TJSONObject(PraxoParseJSON('{"text":"hi"}'));
    try
      ResultData := Client.CallTool('echo', Args);
    finally
      Args.Free;
    end;
    try
      Check(ResultData.AsString = 'ok', 'mcp call result');
    finally
      ResultData.Free;
    end;
    Client.Close;
  finally
    Client.Free;
    Transport.Free;
  end;
end;

procedure TestMcpFailure(Base: UTF8String; Scenario: UTF8String;
  ExpectedCode: UTF8String; TimeoutMs: Integer);
var
  Transport: TPraxoHttpMcpTransport;
  Client: TPraxoMcpClient;
  Code, Detail: UTF8String;
begin
  Transport := TPraxoHttpMcpTransport.Create(Base + '/' + Scenario + '/mcp');
  Client := TPraxoMcpClient.Create(Transport, '2025-03-26', TimeoutMs);
  try
    Code := '';
    Detail := '';
    try
      Client.Start;
    except
      on E: EPraxoMcp do
      begin
        Code := E.Code;
        Detail := E.Message;
      end;
    end;
    Check(Code = ExpectedCode, Scenario + ' mcp code ' + Code + ' ' + Detail);
  finally
    Client.Free;
    Transport.Free;
  end;
end;

var
  Base: UTF8String;
  Scenario: UTF8String;
  Started: QWord;
begin
  if ParamCount < 2 then
  begin
    WriteLn('usage: http_integration <scenario> <base-url>');
    Halt(2);
  end;
  Scenario := ParamStr(1);
  Base := ParamStr(2);
  if Scenario = 'success' then
  begin
    TestProviderSuccess(Base);
    TestEvents(Base, 3000, True);
    TestMcpSuccess(Base);
    WriteLn('ok success');
  end
  else if Scenario = 'redirect' then
  begin
    ExpectProviderError('redirect', Base + '/redirect', 3000);
    TestEvents(Base, 3000, False);
    TestMcpFailure(Base, 'redirect', 'MCP_TRANSPORT', 3000);
    WriteLn('ok redirect');
  end
  else if Scenario = 'timeout' then
  begin
    Started := GetTickCount64;
    ExpectProviderError('timeout', Base + '/slow', 300);
    TestEventFailure(Base, 300, 'slow');
    TestMcpFailure(Base, 'slow', 'MCP_TIMEOUT', 300);
    Check(GetTickCount64 - Started < 10000, 'timeout bounded');
    WriteLn('ok timeout');
  end
  else if Scenario = 'empty' then
  begin
    TestMcpFailure(Base, 'empty', 'MCP_TRANSPORT', 3000);
    WriteLn('ok empty');
  end
  else
  begin
    WriteLn('unknown scenario: ', Scenario);
    Halt(2);
  end;
end.
