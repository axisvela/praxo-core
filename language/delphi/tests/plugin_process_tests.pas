program plugin_process_tests;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, praxo_plugin_process;

var
  Config: TPraxoPluginProcessConfig;
  Host: TPraxoPluginProcess;
  Response: RawByteString;
  Started: QWord;
  TimedOut, WrongRejected: Boolean;
  ErrorText: string;
begin
  Config.PluginId := 'com.example.echo';
  {$IFDEF WINDOWS}
  Config.Path := 'C:\Python314\python.exe';
  Config.Args := ['tests/fixtures/process_plugin.py'];
  {$ELSE}
  Config.Path := 'python3';
  Config.Args := ['tests/fixtures/process_plugin.py'];
  {$ENDIF}
  Config.Token := '';
  Config.StartTimeoutMs := 10000;
  Config.InvokeTimeoutMs := 30000;
  Host := TPraxoPluginProcess.Create(Config);
  try
    Host.Start;
    Response := Host.Invoke('tool.provider', 'echo', '{"text":"hi"}');
    if Response <> '{"text":"hi"}' then
      raise Exception.Create('unexpected response: ' + Response);
    if Host.Invoke('tool.provider', 'env', 'PATH') <> '' then
      raise Exception.Create('parent environment leaked');
    if Host.Invoke('tool.provider', 'env', 'PRAXOVELA_PLUGIN_TOKEN') = '' then
      raise Exception.Create('plugin token environment missing');
  finally
    Host.Free;
  end;

  Config.InvokeTimeoutMs := 200;
  Host := TPraxoPluginProcess.Create(Config);
  try
    Host.Start;
    Started := GetTickCount64;
    TimedOut := False;
    try
      Host.Invoke('tool.provider', 'block');
    except
      on Error: Exception do
      begin
        TimedOut := Pos('timed out', LowerCase(Error.Message)) > 0;
        ErrorText := Error.Message;
      end;
    end;
    if not TimedOut then
      raise Exception.Create('expected timeout, got: ' + ErrorText);
    if GetTickCount64 - Started > 5000 then
      raise Exception.Create('timeout was not bounded');
    if Host.Active then
      raise Exception.Create('timeout left host active');
    try
      Host.Invoke('tool.provider', 'echo', '');
      raise Exception.Create('expected inactive host');
    except
      on Error: Exception do
        if Pos('not active', LowerCase(Error.Message)) = 0 then
          raise;
    end;
  finally
    Host.Free;
  end;

  Config.InvokeTimeoutMs := 2000;
  Host := TPraxoPluginProcess.Create(Config);
  try
    Host.Start;
    WrongRejected := False;
    try
      Host.Invoke('tool.provider', 'wrong_id');
    except
      on Error: Exception do
      begin
        WrongRejected := Pos('mismatched response id', Error.Message) > 0;
      end;
    end;
    if not WrongRejected then
      raise Exception.Create('expected mismatched response id rejection');
    if Host.Active then
      raise Exception.Create('response id mismatch left host active');
  finally
    Host.Free;
  end;
  WriteLn('delphi plugin process tests passed');
end.
