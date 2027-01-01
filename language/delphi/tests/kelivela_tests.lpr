program kelivela_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo, praxo_kelivela;

type
  TFakeTransport = class
  public
    Calls: Integer;
    Mode: Char;
    Closed: Boolean;
    function Send(const Request: TPraxoKelivelaRequest):
      TPraxoKelivelaResponse;
  end;

function TFakeTransport.Send(const Request: TPraxoKelivelaRequest):
  TPraxoKelivelaResponse;
var
  Path: UTF8String;
  Question: Integer;
begin
  Inc(Calls);
  Result.StatusCode := 200;
  Result.Body := '{}';
  Path := Request.URL;
  Question := Pos('?', Path);
  if Question > 0 then Path := Copy(Path, 1, Question - 1);
  if Mode = 'F' then
  begin
    Result.StatusCode := 403;
    Result.Body :=
      '{"error":{"code":"PERMISSION_DENIED","message":"denied"}}';
    Exit;
  end;
  if (Request.Method = 'POST') and
     (Path = 'https://kelivela.test/sandbox/v1/sandboxes') then
  begin
    Result.StatusCode := 201;
    Result.Body := '{"id":"sbx-1","state":"creating"}';
  end
  else if (Request.Method = 'GET') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1') then
  begin
    if Closed then Result.Body := '{"id":"sbx-1","state":"closed"}'
    else Result.Body := '{"id":"sbx-1","state":"ready"}';
  end
  else if (Request.Method = 'POST') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-3/attach') then
    Result.Body := '{"id":"sbx-3","state":"ready"}'
  else if (Request.Method = 'PUT') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files') then
  begin
    Result.StatusCode := 200;
    Result.Body := '{"path":"notes.txt","name":"notes.txt","version":"1"}';
  end
  else if (Request.Method = 'GET') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files') then
    Result.Body := '{"path":"notes.txt","contentBase64":"aGVsbG8="}'
  else if (Request.Method = 'DELETE') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/files') then
  begin
    Result.StatusCode := 204;
    Result.Body := '';
  end
  else if (Request.Method = 'GET') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/entries') then
    Result.Body := '{"entries":[{"path":"notes.txt","name":"notes.txt"}]}'
  else if (Request.Method = 'POST') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/operations') then
  begin
    Result.StatusCode := 201;
    Result.Body := '{"id":"op-1","state":"queued"}';
  end
  else if (Request.Method = 'GET') and
          (Path = 'https://kelivela.test/sandbox/v1/operations/op-1') then
    Result.Body := '{"id":"op-1","state":"succeeded","exitCode":0,' +
      '"stdout":"ok","stderr":""}'
  else if (Request.Method = 'POST') and
          (Path = 'https://kelivela.test/sandbox/v1/sandboxes/sbx-1/close') then
  begin
    Closed := True;
    Result.Body := '{"id":"sbx-1","state":"closing"}';
  end
  else
  begin
    Result.StatusCode := 404;
    Result.Body := '{"error":{"code":"NOT_FOUND"}}';
  end;
end;

procedure Check(Condition: Boolean; const MessageText: string);
begin
  if not Condition then
    raise Exception.Create('check failed: ' + MessageText);
end;

function FieldText(Data: TJSONObject; const Name: string): string;
var
  Value: TJSONData;
begin
  Result := '';
  Value := Data.Find(Name);
  if (Value <> nil) and (Value.JSONType = jtString) then
    Result := Value.AsString;
end;

var
  Fake: TFakeTransport;
  Client, Denied, Invalid: TPraxoKelivela;
  Data: TJSONObject;
  Specs, Entries: TJSONArray;
  Argv: TPraxoStringArray;
  Before: Integer;
begin
  Fake := TFakeTransport.Create;
  try
    Client := TPraxoKelivela.Create('https://kelivela.test', 'token',
      'reference', '1');
    try
      Client.Transport := @Fake.Send;
      Client.Open('create-1');
      Check(Client.SessionId = 'sbx-1', 'session id');
      Specs := Client.ToolSpecs;
      try
        Check(Specs.Count = 5, 'tool specs');
      finally
        Specs.Free;
      end;
      Data := Client.Write('notes.txt', 'hello');
      try
        Check(FieldText(Data, 'version') = '1', 'write');
      finally
        Data.Free;
      end;
      Check(Client.Read('notes.txt') = 'hello', 'read');
      Entries := Client.List('');
      try
        Check(Entries.Count = 1, 'list');
      finally
        Entries.Free;
      end;
      SetLength(Argv, 2);
      Argv[0] := 'echo';
      Argv[1] := 'ok';
      Data := Client.Execute(Argv);
      try
        Check(FieldText(Data, 'stdout') = 'ok', 'execute');
      finally
        Data.Free;
      end;
      Client.Delete('notes.txt');
      Data := Client.Close;
      try
        Check(FieldText(Data, 'state') = 'closed', 'close');
      finally
        Data.Free;
      end;

      Client.Attach('sbx-3');
      Check(Client.SessionId = 'sbx-3', 'attach');

      Fake.Mode := 'F';
      Denied := TPraxoKelivela.Create('https://kelivela.test', 'token',
        'reference', '1');
      try
        Denied.Transport := @Fake.Send;
        try
          Denied.Open('key');
          Check(False, 'denied must raise');
        except
          on E: EPraxoKelivela do
            Check(E.Code = 'KELIVELA_PERMISSION_DENIED', 'denied code');
        end;
      finally
        Denied.Free;
      end;
      Fake.Mode := #0;

      Invalid := TPraxoKelivela.Create('http://example.com', 'token',
        'reference', '1');
      try
        Invalid.Transport := @Fake.Send;
        try
          Invalid.Open('key');
          Check(False, 'invalid must raise');
        except
          on E: EPraxoKelivela do
            Check(E.Code = 'KELIVELA_INVALID_CONFIG', 'invalid code');
        end;
      finally
        Invalid.Free;
      end;

      Fake.Closed := False;
      Client.Cleanup := 'detach';
      Client.Open('create-2');
      Before := Fake.Calls;
      Data := Client.Close;
      Data.Free;
      Check(Fake.Calls = Before, 'detach does not close');
    finally
      Client.Free;
    end;
  finally
    Fake.Free;
  end;
  WriteLn('KELIVELA tests passed');
end.
