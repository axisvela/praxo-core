program mcp_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo, praxo_mcp;

type
  TFakeTransport = class(TPraxoMcpTransport)
  public
    Closed: Boolean;
    Notified: UTF8String;
    function Request(const Method: UTF8String; Params: TJSONObject;
      TimeoutMs: Integer): TJSONObject; override;
    procedure Notify(const Method: UTF8String; Params: TJSONObject); override;
    procedure Close; override;
  end;

function TFakeTransport.Request(const Method: UTF8String;
  Params: TJSONObject; TimeoutMs: Integer): TJSONObject;
begin
  if Method = 'initialize' then
    Result := PraxoParseJSON(
      '{"protocolVersion":"2025-03-26","serverInfo":{"name":"fake-http"}}'
    ) as TJSONObject
  else if Method = 'tools/list' then
    Result := PraxoParseJSON(
      '{"tools":[{"name":"echo","description":"Echo input",' +
      '"inputSchema":{"type":"object"}}]}'
    ) as TJSONObject
  else if Method = 'tools/call' then
    Result := PraxoParseJSON(
      '{"content":[{"type":"text","text":"http-ok"}]}'
    ) as TJSONObject
  else
    Result := TJSONObject.Create;
end;

procedure TFakeTransport.Notify(const Method: UTF8String;
  Params: TJSONObject);
begin
  Notified := Method;
end;

procedure TFakeTransport.Close;
begin
  Closed := True;
end;

procedure Check(Condition: Boolean; const Detail: UTF8String);
begin
  if not Condition then
    raise Exception.Create(Detail);
end;

function PythonExecutable: UTF8String;
var
  Value: string;
begin
  Value := GetEnvironmentVariable('PRAXO_PYTHON');
  if Value = '' then Value := GetEnvironmentVariable('PYTHON');
  if Value = '' then
  {$IFDEF WINDOWS}
    Value := 'python';
  {$ELSE}
    Value := 'python3';
  {$ENDIF}
  Result := UTF8String(Value);
end;

var
  Fake: TFakeTransport;
  Client: TPraxoMcpClient;
  Transport: TPraxoStdioMcpTransport;
  Params, Dummy: TJSONObject;
  Tools: TJSONArray;
  Arguments, ResultData: TJSONData;
  Code: UTF8String;
  Started: QWord;
begin
  Fake := TFakeTransport.Create;
  Client := TPraxoMcpClient.Create(Fake, '2025-03-26');
  try
    Client.Start;
    Check(Client.ProtocolVersion = '2025-03-26', 'mcp protocol version');
    Check(Fake.Notified = 'notifications/initialized', 'mcp notify');
    Tools := Client.ListTools;
    try
      Check(Tools.Count = 1, 'mcp tools');
      Check((Tools.Items[0] as TJSONObject).Get('name', '') = 'echo',
        'mcp tool name');
    finally
      Tools.Free;
    end;
    Arguments := PraxoParseJSON('{"text":"hi"}');
    try
      ResultData := Client.CallTool('echo', Arguments as TJSONObject);
    finally
      Arguments.Free;
    end;
    try
      Check(ResultData.AsString = 'http-ok', 'mcp call');
    finally
      ResultData.Free;
    end;
    Client.Close;
    Check(Fake.Closed, 'mcp close');
  finally
    Client.Free;
    Fake.Free;
  end;

  Code := '';
  try
    TPraxoHttpMcpTransport.Create('http://example.com/mcp');
  except
    on Error: EPraxoMcp do
      Code := Error.Code;
  end;
  Check(Code = 'MCP_TRANSPORT', 'mcp https required');

  Transport := TPraxoStdioMcpTransport.Create(PythonExecutable,
    ['-c', 'import sys,time; sys.stdin.readline(); time.sleep(30)']);
  Params := TJSONObject.Create;
  try
    Started := GetTickCount64;
    Code := '';
    try
      Dummy := Transport.Request('initialize', Params, 200);
      Dummy.Free;
    except
      on Error: EPraxoMcp do
        Code := Error.Code;
    end;
    Check(Code = 'MCP_TIMEOUT', 'mcp stdio timeout code');
    Check(GetTickCount64 - Started < 5000, 'mcp stdio timeout bounded');
    Code := '';
    try
      Dummy := Transport.Request('initialize', Params, 200);
      Dummy.Free;
    except
      on Error: EPraxoMcp do Code := Error.Code;
    end;
    Check(Code = 'MCP_CLOSED', 'mcp timeout prevents reopening');
  finally
    Params.Free;
    Transport.Free;
  end;

  WriteLn('MCP tests passed');
end.
