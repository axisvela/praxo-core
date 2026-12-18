unit praxo_plugin_process;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Process, fpjson, jsonparser, base64
  {$IFDEF UNIX}, BaseUnix{$ENDIF};

const
  PraxoPluginProtocolVersion = 1;
  PraxoPluginControlService = 'host.control';
  PraxoPluginHealth = 'health';
  PraxoPluginShutdown = 'shutdown';
  PraxoPluginTokenEnv = 'PRAXOVELA_PLUGIN_TOKEN';

type
  EPraxoPluginProcess = class(Exception);

  TPraxoPluginProcessConfig = record
    PluginId: string;
    Path: string;
    Args: array of string;
    Token: string;
    StartTimeoutMs: Cardinal;
    InvokeTimeoutMs: Cardinal;
  end;

  TPraxoPluginProcess = class
  private
    FConfig: TPraxoPluginProcessConfig;
    FToken: string;
    FProcess: TProcess;
    FSeq: Integer;
    FActive: Boolean;
    FTimeoutMs: Cardinal;
    function Call(const Service, Method: string; const Payload: RawByteString): RawByteString;
  public
    constructor Create(const Config: TPraxoPluginProcessConfig);
    destructor Destroy; override;
    procedure Start;
    function Invoke(const Service, Method: string;
      const Payload: RawByteString = ''): RawByteString;
    procedure Stop;
    property Active: Boolean read FActive;
  end;

implementation

type
  TPraxoPluginExchange = class(TThread)
  private
    FProcess: TProcess;
    FRequest: RawByteString;
    FMaxFrame: SizeInt;
  public
    ResponseLine: UTF8String;
    ErrorMessage: string;
    Failed: Boolean;
    constructor Create(AProcess: TProcess; const ARequest: RawByteString;
      AMaxFrame: SizeInt);
  protected
    procedure Execute; override;
  end;

constructor TPraxoPluginExchange.Create(AProcess: TProcess;
  const ARequest: RawByteString; AMaxFrame: SizeInt);
begin
  inherited Create(True);
  FProcess := AProcess;
  FRequest := ARequest;
  FMaxFrame := AMaxFrame;
end;

procedure TPraxoPluginExchange.Execute;
var
  B: Byte;
  Buffer: UTF8String;
begin
  Failed := True;
  ErrorMessage := '';
  try
    if Length(FRequest) > 0 then
      FProcess.Input.Write(FRequest[1], Length(FRequest));
    Buffer := '';
    while True do
    begin
      B := 0;
      if FProcess.Output.Read(B, 1) <> 1 then
      begin
        ErrorMessage := 'plugin: process closed the stream';
        Exit;
      end;
      if B = 10 then Break;
      if Length(Buffer) >= FMaxFrame then
      begin
        ErrorMessage := 'plugin: response exceeds maximum frame size';
        Exit;
      end;
      SetLength(Buffer, Length(Buffer) + 1);
      Buffer[Length(Buffer)] := AnsiChar(B);
    end;
    ResponseLine := Buffer;
    Failed := False;
  except
    on Error: Exception do
      ErrorMessage := Error.Message;
  end;
end;

procedure TerminateProcessTree(AProcess: TProcess);
begin
  if AProcess = nil then
    Exit;
  {$IFDEF UNIX}
  if AProcess.ProcessID > 0 then
    fpKill(-AProcess.ProcessID, 9);
  {$ENDIF}
  if AProcess.Running then
    AProcess.Terminate(0);
end;

constructor TPraxoPluginProcess.Create(const Config: TPraxoPluginProcessConfig);
var
  Guid: TGUID;
begin
  if Config.PluginId = '' then
    raise EPraxoPluginProcess.Create('plugin: PluginID is required');
  if Config.Path = '' then
    raise EPraxoPluginProcess.Create('plugin: path is required');
  FConfig := Config;
  if FConfig.Token <> '' then
    FToken := FConfig.Token
  else
  begin
    CreateGUID(Guid);
    FToken := GUIDToString(Guid);
  end;
end;

destructor TPraxoPluginProcess.Destroy;
begin
  Stop;
  inherited Destroy;
end;

procedure TPraxoPluginProcess.Start;
var
  I: Integer;
begin
  if FProcess <> nil then
    raise EPraxoPluginProcess.Create('plugin: host already started');
  FProcess := TProcess.Create(nil);
  FProcess.Executable := FConfig.Path;
  for I := 0 to High(FConfig.Args) do
    FProcess.Parameters.Add(FConfig.Args[I]);
  FProcess.Options := [poUsePipes, poNewProcessGroup];
  FProcess.Environment.Add(PraxoPluginTokenEnv + '=' + FToken);
  FProcess.Execute;
  try
    if FConfig.StartTimeoutMs = 0 then
      FTimeoutMs := 10000
    else
      FTimeoutMs := FConfig.StartTimeoutMs;
    Call(PraxoPluginControlService, PraxoPluginHealth, '');
  except
    Stop;
    raise;
  end;
  FActive := True;
end;

procedure TPraxoPluginProcess.Stop;
begin
  if FProcess = nil then
    Exit;
  if FActive then
  begin
    try
      FTimeoutMs := 5000;
      Call(PraxoPluginControlService, PraxoPluginShutdown, '');
    except
    end;
  end;
  FActive := False;
  TerminateProcessTree(FProcess);
  FreeAndNil(FProcess);
end;

function TPraxoPluginProcess.Call(const Service, Method: string;
  const Payload: RawByteString): RawByteString;
var
  Frame: TJSONObject;
  RequestId, Line: UTF8String;
  Data: TJSONData;
  Response: TJSONObject;
  Encoded: string;
  Worker: TPraxoPluginExchange;
  Deadline: QWord;
  TimeoutMs: Cardinal;
begin
  Inc(FSeq);
  RequestId := 'req-' + IntToStr(FSeq);
  Frame := TJSONObject.Create;
  try
    Frame.Add('id', RequestId);
    Frame.Add('version', PraxoPluginProtocolVersion);
    Frame.Add('plugin_id', FConfig.PluginId);
    Frame.Add('service', Service);
    Frame.Add('method', Method);
    Frame.Add('token', FToken);
    Frame.Add('payload', EncodeStringBase64(Payload));
    Line := Frame.AsJSON + #10;
  finally
    Frame.Free;
  end;
  TimeoutMs := FTimeoutMs;
  if TimeoutMs = 0 then TimeoutMs := 30000;
  Worker := TPraxoPluginExchange.Create(FProcess, Line, 8 * 1024 * 1024);
  try
    Worker.Start;
    Deadline := GetTickCount64 + TimeoutMs;
    while (not Worker.Finished) and (GetTickCount64 < Deadline) do
      Sleep(5);
    if not Worker.Finished then
    begin
      FActive := False;
      TerminateProcessTree(FProcess);
      Worker.WaitFor;
      raise EPraxoPluginProcess.Create('plugin: invocation timed out');
    end;
    if Worker.Failed then
    begin
      FActive := False;
      TerminateProcessTree(FProcess);
      raise EPraxoPluginProcess.Create(Worker.ErrorMessage);
    end;
    Line := Worker.ResponseLine;
  finally
    Worker.Free;
  end;
  Data := GetJSON(Line);
  try
    Response := Data as TJSONObject;
    if Response.Strings['id'] <> RequestId then
    begin
      FActive := False;
      TerminateProcessTree(FProcess);
      raise EPraxoPluginProcess.Create('plugin: mismatched response id');
    end;
    if Response.Integers['version'] <> PraxoPluginProtocolVersion then
    begin
      FActive := False;
      TerminateProcessTree(FProcess);
      raise EPraxoPluginProcess.Create('plugin: invalid response version');
    end;
    if not Response.Booleans['ok'] then
      raise EPraxoPluginProcess.Create(Response.Strings['message']);
    Encoded := Response.Strings['payload'];
    if Encoded = '' then
      Result := ''
    else
      Result := DecodeStringBase64(Encoded);
  finally
    Data.Free;
  end;
end;

function TPraxoPluginProcess.Invoke(const Service, Method: string;
  const Payload: RawByteString): RawByteString;
begin
  if not FActive then
    raise EPraxoPluginProcess.Create('plugin: host is not active');
  FTimeoutMs := FConfig.InvokeTimeoutMs;
  if FTimeoutMs = 0 then FTimeoutMs := 30000;
  Result := Call(Service, Method, Payload);
end;

end.
