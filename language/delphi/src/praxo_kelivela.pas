unit praxo_kelivela;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo;

type
  EPraxoKelivela = class(Exception)
  public
    Code: UTF8String;
    Status: Integer;
    constructor CreateCode(const ACode, AMessage: UTF8String; AStatus: Integer = 0);
  end;

  TPraxoKelivelaRequest = record
    Method, URL, Authorization, IdempotencyKey, Body: UTF8String;
  end;

  TPraxoKelivelaResponse = record
    StatusCode: Integer;
    Body: UTF8String;
  end;

  TPraxoKelivelaTransport = function(const Request: TPraxoKelivelaRequest):
    TPraxoKelivelaResponse of object;

  TPraxoKelivela = class
  private
    FEndpoint, FToken, FTemplateId, FTemplateVersion: UTF8String;
    FTTLSeconds: Integer;
    FCleanup: UTF8String;
    FTransport: TPraxoKelivelaTransport;
    FSessionId, FState: UTF8String;
    FSandbox: TJSONObject;
    function Send(const Request: TPraxoKelivelaRequest): TPraxoKelivelaResponse;
    function RequestJSON(const Method, Path, QueryKey, QueryValue, Key,
      Body: UTF8String): TJSONObject;
    procedure Validate;
    procedure WaitSandbox(Closed: Boolean);
    procedure WaitOperation(const Id: UTF8String);
    function FilesPath: UTF8String;
  public
    constructor Create(const AEndpoint, AToken, ATemplateId,
      ATemplateVersion: UTF8String);
    destructor Destroy; override;
    procedure Open(const IdempotencyKey: UTF8String);
    procedure Attach(const SandboxId: UTF8String);
    function Read(const Path: UTF8String): UTF8String;
    function Write(const Path, Content: UTF8String): TJSONObject;
    function List(const Path: UTF8String): TJSONArray;
    procedure Delete(const Path: UTF8String; Recursive: Boolean = False);
    function Execute(const Argv: TPraxoStringArray; const Cwd: UTF8String = '';
      TimeoutMs: Integer = 30000): TJSONObject;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
    function ToolSpecs: TJSONArray;
    function Close: TJSONObject;
    property Endpoint: UTF8String read FEndpoint write FEndpoint;
    property Token: UTF8String read FToken write FToken;
    property TemplateId: UTF8String read FTemplateId write FTemplateId;
    property TemplateVersion: UTF8String read FTemplateVersion
      write FTemplateVersion;
    property TTLSeconds: Integer read FTTLSeconds write FTTLSeconds;
    property Cleanup: UTF8String read FCleanup write FCleanup;
    property Transport: TPraxoKelivelaTransport read FTransport write FTransport;
    property SessionId: UTF8String read FSessionId;
    property State: UTF8String read FState;
  end;

implementation

uses Classes, base64, fphttpclient;

var
  KeyCounter: Integer = 0;

constructor EPraxoKelivela.CreateCode(const ACode, AMessage: UTF8String;
  AStatus: Integer);
begin
  inherited Create(AMessage);
  Code := ACode;
  Status := AStatus;
end;

function TrimRightSlashes(const Value: UTF8String): UTF8String;
var
  LengthValue: Integer;
begin
  Result := Value;
  LengthValue := System.Length(Result);
  while (LengthValue > 0) and (Result[LengthValue] = '/') do
    Dec(LengthValue);
  Result := Copy(Result, 1, LengthValue);
end;

function URLEncode(const Value: UTF8String): UTF8String;
const
  Hex = '0123456789ABCDEF';
var
  I: Integer;
  B: Byte;
begin
  Result := '';
  for I := 1 to System.Length(Value) do
  begin
    B := Ord(Value[I]);
    if ((B >= Ord('A')) and (B <= Ord('Z'))) or
       ((B >= Ord('a')) and (B <= Ord('z'))) or
       ((B >= Ord('0')) and (B <= Ord('9'))) or
       (B = Ord('-')) or (B = Ord('.')) or (B = Ord('_')) or (B = Ord('~')) then
      Result := Result + Value[I]
    else
      Result := Result + '%' + Hex[(B shr 4) + 1] + Hex[(B and $0F) + 1];
  end;
end;

function NewKey: UTF8String;
begin
  Inc(KeyCounter);
  Result := FormatDateTime('yyyymmddhhnnsszzz', Now) + '-' +
    IntToStr(KeyCounter);
end;

function FieldString(ObjectValue: TJSONObject; const Name: UTF8String;
  const Fallback: UTF8String = ''): UTF8String;
var
  Value: TJSONData;
begin
  Value := ObjectValue.Find(Name);
  if (Value = nil) or (Value.JSONType <> jtString) then
    Result := Fallback
  else
    Result := Value.AsString;
end;

function FieldInteger(ObjectValue: TJSONObject; const Name: UTF8String;
  Fallback: Int64 = 0): Int64;
var
  Value: TJSONData;
begin
  Value := ObjectValue.Find(Name);
  if (Value = nil) or (Value.JSONType <> jtNumber) then
    Result := Fallback
  else
    Result := Value.AsInt64;
end;

function FieldBoolean(ObjectValue: TJSONObject; const Name: UTF8String;
  Fallback: Boolean = False): Boolean;
var
  Value: TJSONData;
begin
  Value := ObjectValue.Find(Name);
  if (Value = nil) or (Value.JSONType <> jtBoolean) then
    Result := Fallback
  else
    Result := Value.AsBoolean;
end;

function ErrorCode(const Code: UTF8String): UTF8String;
begin
  if Code = '' then Result := 'KELIVELA_HTTP'
  else if Code = 'NOT_FOUND' then Result := 'KELIVELA_NOT_FOUND'
  else if Code = 'PERMISSION_DENIED' then Result := 'KELIVELA_PERMISSION_DENIED'
  else if Code = 'DEADLINE_EXCEEDED' then Result := 'KELIVELA_DEADLINE_EXCEEDED'
  else if Code = 'CONFLICT' then Result := 'KELIVELA_CONFLICT'
  else if Code = 'UNAUTHENTICATED' then Result := 'KELIVELA_UNAUTHENTICATED'
  else if Code = 'INVALID_ARGUMENT' then Result := 'KELIVELA_INVALID_ARGUMENT'
  else Result := 'KELIVELA_ERROR';
end;

procedure RaiseAPI(Status: Integer; const Body: UTF8String);
var
  Data: TJSONData;
  ErrorObject: TJSONObject;
  Code, Message: UTF8String;
begin
  Code := '';
  Message := '';
  try
    Data := GetJSON(Body);
    try
      if Data is TJSONObject then
      begin
        ErrorObject := TJSONObject(Data).Find('error') as TJSONObject;
        if ErrorObject <> nil then
        begin
          Code := FieldString(ErrorObject, 'code');
          Message := FieldString(ErrorObject, 'message');
        end;
      end;
    finally
      Data.Free;
    end;
  except
  end;
  if Code = '' then
    raise EPraxoKelivela.CreateCode('KELIVELA_HTTP',
      Format('kelivela: HTTP %d', [Status]), Status);
  if Message = '' then Message := 'request failed';
  raise EPraxoKelivela.CreateCode(ErrorCode(Code),
    'kelivela: ' + Code + ': ' + Message, Status);
end;

constructor TPraxoKelivela.Create(const AEndpoint, AToken, ATemplateId,
  ATemplateVersion: UTF8String);
begin
  inherited Create;
  FEndpoint := AEndpoint;
  FToken := AToken;
  FTemplateId := ATemplateId;
  FTemplateVersion := ATemplateVersion;
  FTTLSeconds := 60;
  FCleanup := 'destroy';
  FSandbox := nil;
end;

destructor TPraxoKelivela.Destroy;
begin
  FSandbox.Free;
  inherited Destroy;
end;

procedure TPraxoKelivela.Validate;
begin
  if (Copy(FEndpoint, 1, 8) <> 'https://') and
     (Copy(FEndpoint, 1, 11) <> 'http://127.') and
     (Copy(FEndpoint, 1, 16) <> 'http://localhost') then
    raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_CONFIG',
      'kelivela: endpoint must use https or loopback http');
  if (FToken = '') or (FTemplateId = '') or (FTemplateVersion = '') then
    raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_CONFIG',
      'kelivela: token, template id and version are required');
  if (FTTLSeconds <= 0) or (FTTLSeconds > 86400) then
    raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_CONFIG',
      'kelivela: ttl must be within (0, 86400]');
  if (FCleanup <> 'destroy') and (FCleanup <> 'detach') then
    raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_CONFIG',
      'kelivela: cleanup must be destroy or detach');
end;

type
  TPraxoKelivelaResponseLimit = class
  private
    FLimit: Int64;
  public
    constructor Create(ALimit: Int64);
    procedure Check(Sender: TObject; const ContentLength: Int64;
      const TotalBytes: Int64);
  end;

constructor TPraxoKelivelaResponseLimit.Create(ALimit: Int64);
begin
  inherited Create;
  FLimit := ALimit;
end;

procedure TPraxoKelivelaResponseLimit.Check(Sender: TObject;
  const ContentLength: Int64; const TotalBytes: Int64);
begin
  if ((ContentLength > 0) and (ContentLength > FLimit)) or
    (TotalBytes > FLimit) then
    raise Exception.Create('response exceeds size limit');
end;

function TPraxoKelivela.Send(const Request: TPraxoKelivelaRequest):
  TPraxoKelivelaResponse;
var
  Client: TFPHTTPClient;
  RequestStream, ResponseStream: TStringStream;
  Guard: TPraxoKelivelaResponseLimit;
begin
  if Assigned(FTransport) then Exit(FTransport(Request));
  Result.StatusCode := 0;
  Result.Body := '';
  Client := TFPHTTPClient.Create(nil);
  RequestStream := TStringStream.Create(Request.Body);
  ResponseStream := TStringStream.Create('');
  Guard := TPraxoKelivelaResponseLimit.Create(16 * 1024 * 1024);
  try
    Client.OnDataReceived := @Guard.Check;
    Client.AllowRedirect := False;
    Client.ConnectTimeout := 30000;
    Client.IOTimeout := 30000;
    if Request.Body <> '' then
      Client.RequestBody := RequestStream;
    Client.AddHeader('Authorization', Request.Authorization);
    if Request.IdempotencyKey <> '' then
      Client.AddHeader('Idempotency-Key', Request.IdempotencyKey);
    if Request.Body <> '' then
      Client.AddHeader('Content-Type', 'application/json');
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
          raise EPraxoKelivela.CreateCode('KELIVELA_HTTP',
            'kelivela: request failed: ' + E.Message);
      end;
    end;
  finally
    Client.Free;
    RequestStream.Free;
    ResponseStream.Free;
    Guard.Free;
  end;
end;

function TPraxoKelivela.FilesPath: UTF8String;
begin
  Result := '/sandboxes/' + URLEncode(FSessionId) + '/files';
end;

function TPraxoKelivela.RequestJSON(const Method, Path, QueryKey, QueryValue,
  Key, Body: UTF8String): TJSONObject;
var
  HTTPRequest: TPraxoKelivelaRequest;
  Response: TPraxoKelivelaResponse;
  Data: TJSONData;
  URL: UTF8String;
begin
  URL := TrimRightSlashes(FEndpoint) + '/sandbox/v1' + Path;
  if QueryKey <> '' then
    URL := URL + '?' + URLEncode(QueryKey) + '=' + URLEncode(QueryValue);
  HTTPRequest.Method := Method;
  HTTPRequest.URL := URL;
  HTTPRequest.Authorization := 'Bearer ' + FToken;
  HTTPRequest.IdempotencyKey := Key;
  HTTPRequest.Body := Body;
  Response := Send(HTTPRequest);
  if (Response.StatusCode < 200) or (Response.StatusCode >= 300) then
    RaiseAPI(Response.StatusCode, Response.Body);
  if Trim(Response.Body) = '' then Exit(TJSONObject.Create);
  Data := GetJSON(Response.Body);
  if not (Data is TJSONObject) then
  begin
    Data.Free;
    raise EPraxoKelivela.CreateCode('KELIVELA_RESPONSE',
      'kelivela: invalid response');
  end;
  Result := TJSONObject(Data);
end;

procedure TPraxoKelivela.WaitSandbox(Closed: Boolean);
var
  Attempt: Integer;
  Data: TJSONObject;
begin
  for Attempt := 1 to 600 do
  begin
    Data := RequestJSON('GET', '/sandboxes/' + URLEncode(FSessionId),
      '', '', '', '');
    try
      FState := FieldString(Data, 'state');
      if Closed then
      begin
        if (FState = 'closed') or (FState = 'failed') or
           (FState = 'cleanup_unknown') then
        begin
          FreeAndNil(FSandbox);
          FSandbox := TJSONObject(Data.Clone);
          Exit;
        end;
      end
      else if (FState = 'ready') or (FState = 'closed') or
              (FState = 'failed') or (FState = 'cleanup_unknown') then
      begin
        FreeAndNil(FSandbox);
        FSandbox := TJSONObject(Data.Clone);
        Exit;
      end;
    finally
      Data.Free;
    end;
    Sleep(50);
  end;
  raise EPraxoKelivela.CreateCode('KELIVELA_TIMEOUT',
    'kelivela: timed out waiting for sandbox');
end;

procedure TPraxoKelivela.WaitOperation(const Id: UTF8String);
var
  Attempt: Integer;
  Data: TJSONObject;
begin
  for Attempt := 1 to 600 do
  begin
    Data := RequestJSON('GET', '/operations/' + URLEncode(Id), '', '', '', '');
    try
      FState := FieldString(Data, 'state');
      if (FState = 'succeeded') or (FState = 'failed') or
         (FState = 'canceled') or (FState = 'outcome_unknown') then Exit;
    finally
      Data.Free;
    end;
    Sleep(50);
  end;
  raise EPraxoKelivela.CreateCode('KELIVELA_TIMEOUT',
    'kelivela: timed out waiting for operation');
end;

procedure TPraxoKelivela.Open(const IdempotencyKey: UTF8String);
var
  Body, Requirements: TJSONObject;
  Capabilities: TJSONArray;
  Data: TJSONObject;
  I: Integer;
  Names: array[0..2] of UTF8String = ('files.read', 'files.write',
    'commands.execute');
begin
  Validate;
  Body := TJSONObject.Create;
  try
    Body.Add('templateId', FTemplateId);
    Body.Add('templateVersion', FTemplateVersion);
    Body.Add('ttlSeconds', FTTLSeconds);
    Capabilities := TJSONArray.Create;
    for I := Low(Names) to High(Names) do Capabilities.Add(Names[I]);
    Body.Add('capabilities', Capabilities);
    Requirements := TJSONObject.Create;
    Requirements.Add('network', 'deny');
    Requirements.Add('isolation', 'none');
    Body.Add('requirements', Requirements);
    Data := RequestJSON('POST', '/sandboxes', '', '', IdempotencyKey,
      Body.AsJSON);
  finally
    Body.Free;
  end;
  try
    FSessionId := FieldString(Data, 'id');
    if FSessionId = '' then
      raise EPraxoKelivela.CreateCode('KELIVELA_RESPONSE',
        'kelivela: create response has no sandbox id');
    FState := 'creating';
  finally
    Data.Free;
  end;
  WaitSandbox(False);
  if FState <> 'ready' then
    raise EPraxoKelivela.CreateCode('KELIVELA_UNAVAILABLE',
      'kelivela: sandbox is not ready');
end;

procedure TPraxoKelivela.Attach(const SandboxId: UTF8String);
var
  Data: TJSONObject;
  Identifier: UTF8String;
begin
  Validate;
  Data := RequestJSON('POST', '/sandboxes/' + URLEncode(SandboxId) + '/attach',
    '', '', '', '');
  try
    Identifier := FieldString(Data, 'id');
    if Identifier = '' then Identifier := SandboxId;
    FSessionId := Identifier;
    FreeAndNil(FSandbox);
    FSandbox := TJSONObject(Data.Clone);
  finally
    Data.Free;
  end;
end;

function TPraxoKelivela.Read(const Path: UTF8String): UTF8String;
var
  Data: TJSONObject;
  Encoded: UTF8String;
begin
  Data := RequestJSON('GET', FilesPath, 'path', Path, '', '');
  try
    Encoded := FieldString(Data, 'contentBase64');
    if Data.Find('contentBase64') = nil then
      raise EPraxoKelivela.CreateCode('KELIVELA_RESPONSE',
        'kelivela: read response has no content');
    Result := DecodeStringBase64(Encoded);
  finally
    Data.Free;
  end;
end;

function TPraxoKelivela.Write(const Path, Content: UTF8String): TJSONObject;
var
  Body: TJSONObject;
begin
  Body := TJSONObject.Create;
  try
    Body.Add('contentBase64', EncodeStringBase64(Content));
    Result := RequestJSON('PUT', FilesPath, 'path', Path, '', Body.AsJSON);
  finally
    Body.Free;
  end;
end;

function TPraxoKelivela.List(const Path: UTF8String): TJSONArray;
var
  Data: TJSONObject;
  Entries: TJSONData;
begin
  Result := TJSONArray.Create;
  Data := RequestJSON('GET', '/sandboxes/' + URLEncode(FSessionId) +
    '/entries', 'path', Path, '', '');
  try
    Entries := Data.Find('entries');
    if (Entries <> nil) and (Entries.JSONType = jtArray) then
    begin
      Result.Free;
      Result := TJSONArray(Entries.Clone);
    end;
  finally
    Data.Free;
  end;
end;

procedure TPraxoKelivela.Delete(const Path: UTF8String; Recursive: Boolean);
var
  Data: TJSONObject;
begin
  if Recursive then
    Data := RequestJSON('DELETE', FilesPath + '?path=' + URLEncode(Path) +
      '&recursive=true', '', '', '', '')
  else
    Data := RequestJSON('DELETE', FilesPath, 'path', Path, '', '');
  Data.Free;
end;

function TPraxoKelivela.Execute(const Argv: TPraxoStringArray;
  const Cwd: UTF8String; TimeoutMs: Integer): TJSONObject;
var
  Body: TJSONObject;
  Values: TJSONArray;
  I: Integer;
  Data: TJSONObject;
  OperationId: UTF8String;
begin
  if System.Length(Argv) = 0 then
    raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_ARGUMENT',
      'kelivela: argv is required');
  Body := TJSONObject.Create;
  try
    Body.Add('kind', 'command');
    Values := TJSONArray.Create;
    for I := Low(Argv) to High(Argv) do Values.Add(Argv[I]);
    Body.Add('argv', Values);
    Body.Add('timeoutMs', TimeoutMs);
    if Cwd <> '' then Body.Add('dir', Cwd);
    Data := RequestJSON('POST', '/sandboxes/' + URLEncode(FSessionId) +
      '/operations', '', '', NewKey, Body.AsJSON);
  finally
    Body.Free;
  end;
  try
    OperationId := FieldString(Data, 'id');
    if OperationId = '' then
      raise EPraxoKelivela.CreateCode('KELIVELA_RESPONSE',
        'kelivela: submit response has no operation id');
  finally
    Data.Free;
  end;
  WaitOperation(OperationId);
  Result := RequestJSON('GET', '/operations/' + URLEncode(OperationId),
    '', '', '', '');
  FState := FieldString(Result, 'state');
  if FState <> 'succeeded' then
  begin
    Result.Free;
    raise EPraxoKelivela.CreateCode('KELIVELA_OPERATION_FAILED',
      'kelivela: operation did not succeed');
  end;
end;

function TPraxoKelivela.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
var
  PathValue, Content: UTF8String;
  Argv: TPraxoStringArray;
  Values: TJSONArray;
  I, TimeoutMs: Integer;
  Data: TJSONObject;
begin
  PathValue := FieldString(Arguments, 'path');
  if Name = 'fs.read' then
  begin
    if PathValue = '' then
      raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_ARGUMENT',
        'kelivela: path is required');
    Result := TJSONString.Create(Read(PathValue));
  end
  else if Name = 'fs.write' then
  begin
    if PathValue = '' then
      raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_ARGUMENT',
        'kelivela: path is required');
    Content := FieldString(Arguments, 'content');
    Result := Write(PathValue, Content);
  end
  else if Name = 'fs.list' then
  begin
    Data := TJSONObject.Create;
    try
      Data.Add('entries', List(PathValue));
      Result := Data.Clone;
    finally
      Data.Free;
    end;
  end
  else if Name = 'fs.delete' then
  begin
    if PathValue = '' then
      raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_ARGUMENT',
        'kelivela: path is required');
    Data := TJSONObject.Create;
    try
      Delete(PathValue, FieldBoolean(Arguments, 'recursive'));
      Data.Add('path', PathValue);
      Data.Add('status', 'deleted');
      Result := Data.Clone;
    finally
      Data.Free;
    end;
  end
  else if Name = 'fs.execute' then
  begin
    Values := TJSONArray(Arguments.Find('command'));
    if Values = nil then Values := TJSONArray(Arguments.Find('argv'));
    if Values = nil then
      raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_ARGUMENT',
        'kelivela: command is required');
    SetLength(Argv, Values.Count);
    for I := 0 to Values.Count - 1 do Argv[I] := Values.Strings[I];
    TimeoutMs := FieldInteger(Arguments, 'timeoutMs', 30000);
    Result := Execute(Argv, FieldString(Arguments, 'cwd'), TimeoutMs);
  end
  else
    raise EPraxoKelivela.CreateCode('KELIVELA_INVALID_ARGUMENT',
      'kelivela: unknown tool');
end;

function TPraxoKelivela.ToolSpecs: TJSONArray;
var
  Names: array[0..4] of UTF8String = ('fs.read', 'fs.write', 'fs.list',
    'fs.delete', 'fs.execute');
  Descriptions: array[0..4] of UTF8String = (
    'Read a UTF-8 file from the remote sandbox.',
    'Write a UTF-8 file in the remote sandbox.',
    'List files in a remote sandbox directory.',
    'Delete a file or directory in the remote sandbox.',
    'Execute a command in the remote sandbox.');
  I: Integer;
  Spec: TJSONObject;
begin
  Result := TJSONArray.Create;
  for I := Low(Names) to High(Names) do
  begin
    Spec := TJSONObject.Create;
    Spec.Add('name', Names[I]);
    Spec.Add('description', Descriptions[I]);
    Result.Add(Spec);
  end;
end;

function TPraxoKelivela.Close: TJSONObject;
var
  Data: TJSONObject;
begin
  if FCleanup = 'detach' then
  begin
    if FSandbox <> nil then Exit(TJSONObject(FSandbox.Clone));
    Exit(TJSONObject.Create);
  end;
  Data := RequestJSON('POST', '/sandboxes/' + URLEncode(FSessionId) +
    '/close', '', '', NewKey, '');
  Data.Free;
  WaitSandbox(True);
  Result := RequestJSON('GET', '/sandboxes/' + URLEncode(FSessionId),
    '', '', '', '');
end;

end.
