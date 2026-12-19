unit praxo_process_io;
{$mode objfpc}{$H+}

interface

uses SysUtils, Process;

type
  EPraxoProcessTimeout = class(Exception);

procedure PraxoWriteProcess(AProcess: TProcess; const Data: RawByteString;
  Deadline: QWord);
function PraxoReadProcessLine(AProcess: TProcess; Deadline: QWord;
  MaxFrame: SizeInt): UTF8String;

implementation

uses
  {$IFDEF UNIX}BaseUnix{$ELSE}Windows{$ENDIF};

procedure CheckDeadline(Deadline: QWord);
begin
  if GetTickCount64 >= Deadline then
    raise EPraxoProcessTimeout.Create('process: exchange timed out');
end;

procedure PraxoWriteProcess(AProcess: TProcess; const Data: RawByteString;
  Deadline: QWord);
var
  Offset, Count, Chunk: SizeInt;
  {$IFDEF UNIX}
  Flags, ErrorCode: LongInt;
  {$ELSE}
  Mode, Written, ErrorCode: DWORD;
  {$ENDIF}
begin
  if Length(Data) > 8 * 1024 * 1024 then
    raise Exception.Create('process: request exceeds maximum frame size');
  {$IFDEF UNIX}
  Flags := fpFcntl(AProcess.Input.Handle, F_GETFL, 0);
  if (Flags < 0) or
    (fpFcntl(AProcess.Input.Handle, F_SETFL, Flags or O_NONBLOCK) < 0) then
    raise Exception.Create('process: cannot configure nonblocking input');
  {$ELSE}
  Mode := PIPE_NOWAIT;
  if not SetNamedPipeHandleState(AProcess.Input.Handle, @Mode, nil, nil) then
    raise Exception.Create('process: cannot configure nonblocking input');
  {$ENDIF}
  Offset := 1;
  while Offset <= Length(Data) do
  begin
    CheckDeadline(Deadline);
    if not AProcess.Running then
      raise Exception.Create('process: input stream closed');
    Chunk := Length(Data) - Offset + 1;
    if Chunk > 4096 then Chunk := 4096;
    {$IFDEF UNIX}
    Count := fpWrite(AProcess.Input.Handle, Data[Offset], Chunk);
    if Count < 0 then
    begin
      ErrorCode := fpGetErrno;
      if (ErrorCode <> ESysEAGAIN) and (ErrorCode <> ESysEINTR) then
        raise Exception.Create('process: input write failed');
      Count := 0;
    end;
    {$ELSE}
    Written := 0;
    if not WriteFile(AProcess.Input.Handle, Data[Offset], DWORD(Chunk), Written, nil) then
    begin
      ErrorCode := GetLastError;
      if (ErrorCode <> ERROR_NO_DATA) and (ErrorCode <> ERROR_PIPE_BUSY) then
        raise Exception.Create('process: input write failed');
    end;
    Count := Written;
    {$ENDIF}
    Inc(Offset, Count);
    if Count = 0 then Sleep(2);
  end;
end;

function PraxoReadProcessLine(AProcess: TProcess; Deadline: QWord;
  MaxFrame: SizeInt): UTF8String;
var
  B: Byte;
  Used, Capacity: SizeInt;
begin
  Result := '';
  Used := 0;
  Capacity := 0;
  while True do
  begin
    CheckDeadline(Deadline);
    if AProcess.Output.NumBytesAvailable = 0 then
    begin
      if not AProcess.Running then
        raise Exception.Create('process: output stream closed');
      Sleep(2);
      Continue;
    end;
    if AProcess.Output.Read(B, 1) <> 1 then
      raise Exception.Create('process: output stream closed');
    if B = 10 then
    begin
      SetLength(Result, Used);
      Exit;
    end;
    if Used >= MaxFrame then
      raise Exception.Create('process: response exceeds maximum frame size');
    if Used = Capacity then
    begin
      Capacity := Capacity * 2;
      if Capacity < 4096 then Capacity := 4096;
      if Capacity > MaxFrame then Capacity := MaxFrame;
      SetLength(Result, Capacity);
    end;
    Inc(Used);
    Result[Used] := AnsiChar(B);
  end;
end;

end.
