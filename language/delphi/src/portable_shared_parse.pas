unit portable_shared_parse;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, fpjson, praxo;

const
  PraxoPortableSharedApiVersion = 'praxo.config/v1';
  PraxoPortableSharedContractVersion = '0.3.0';
  PraxoPortableSharedDefaultMaxSteps = 8;
  PraxoPortableSharedMaxInputBytes = 1048576;
  PraxoPortableSharedMaxDepth = 64;

type
  TPraxoPortableSharedDiagnostic = record
    Stage: UTF8String;
    Code: UTF8String;
    Path: UTF8String;
  end;

  TPraxoPortableSharedDiagnostics = array of TPraxoPortableSharedDiagnostic;

procedure PraxoPortableSharedAddDiagnostic(
  var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Stage, Code, Path: UTF8String);
function PraxoPortableSharedHasDiagnostic(
  const Diagnostics: TPraxoPortableSharedDiagnostics;
  const Stage, Code: UTF8String): Boolean;
function PraxoPortableSharedParseText(const Text: UTF8String;
  out Root: TJSONObject; out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
function PraxoPortableSharedFieldOf(Obj: TJSONObject; const Name: UTF8String): TJSONData;
function PraxoPortableSharedFieldText(Obj: TJSONObject; const Name: UTF8String): UTF8String;
function PraxoPortableSharedFieldObject(Obj: TJSONObject; const Name: UTF8String): TJSONObject;
function PraxoPortableSharedFieldArray(Obj: TJSONObject; const Name: UTF8String): TJSONArray;
function PraxoPortableSharedFieldBool(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Boolean): Boolean;
function PraxoPortableSharedFieldInt(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Int64): Int64;
function PraxoPortableSharedStringIn(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;

implementation

procedure PraxoPortableSharedAddDiagnostic(
  var Diagnostics: TPraxoPortableSharedDiagnostics;
  const Stage, Code, Path: UTF8String);
var
  Index: Integer;
begin
  Index := Length(Diagnostics);
  SetLength(Diagnostics, Index + 1);
  Diagnostics[Index].Stage := Stage;
  Diagnostics[Index].Code := Code;
  Diagnostics[Index].Path := Path;
end;

function IsSpaceChar(Ch: Char): Boolean; inline;
begin
  Result := (Ch = ' ') or (Ch = #9) or (Ch = #10) or (Ch = #13);
end;

function ValidUtf8(const Text: UTF8String): Boolean;
var
  Index, Count, Offset: Integer;
  First, NextByte: Byte;
  CodePoint: Cardinal;
begin
  Result := False;
  Index := 1;
  Count := Length(Text);
  while Index <= Count do
  begin
    First := Ord(Text[Index]);
    if First < $80 then
    begin
      Inc(Index);
      Continue;
    end;
    if (First and $E0) = $C0 then
    begin
      Offset := 1;
      CodePoint := First and $1F;
    end
    else if (First and $F0) = $E0 then
    begin
      Offset := 2;
      CodePoint := First and $0F;
    end
    else if (First and $F8) = $F0 then
    begin
      Offset := 3;
      CodePoint := First and $07;
    end
    else
      Exit;
    Inc(Index);
    while Offset > 0 do
    begin
      if Index > Count then
        Exit;
      NextByte := Ord(Text[Index]);
      if (NextByte and $C0) <> $80 then
        Exit;
      CodePoint := (CodePoint shl 6) or (NextByte and $3F);
      Inc(Index);
      Dec(Offset);
    end;
    if ((CodePoint < $80) and ((First and $E0) = $C0)) or
      ((CodePoint < $800) and ((First and $F0) = $E0)) or
      ((CodePoint < $10000) and ((First and $F8) = $F0)) or
      (CodePoint > $10FFFF) or ((CodePoint >= $D800) and (CodePoint <= $DFFF)) then
      Exit;
  end;
  Result := True;
end;

function ScanStringEnd(const Text: UTF8String; StartIndex: Integer): Integer;
var
  Index, Count: Integer;
begin
  Result := -1;
  Count := Length(Text);
  Index := StartIndex + 1;
  while Index <= Count do
  begin
    if Text[Index] = '\' then
    begin
      if Index + 1 > Count then
        Exit;
      Inc(Index, 2);
    end
    else if Text[Index] = '"' then
      Exit(Index + 1)
    else
      Inc(Index);
  end;
end;

function JsonEnd(const Text: UTF8String; StartIndex: Integer): Integer;
var
  Index, Count, Depth, NextIndex: Integer;
  Ch: Char;
begin
  Result := -1;
  Count := Length(Text);
  Index := StartIndex;
  while (Index <= Count) and IsSpaceChar(Text[Index]) do
    Inc(Index);
  if Index > Count then
    Exit;
  if Text[Index] = '"' then
    Exit(ScanStringEnd(Text, Index));
  if (Text[Index] = '{') or (Text[Index] = '[') then
  begin
    Depth := 0;
    while Index <= Count do
    begin
      Ch := Text[Index];
      if Ch = '"' then
      begin
        NextIndex := ScanStringEnd(Text, Index);
        if NextIndex < 0 then
          Exit;
        Index := NextIndex;
        Continue;
      end;
      if (Ch = '{') or (Ch = '[') then
        Inc(Depth)
      else if (Ch = '}') or (Ch = ']') then
      begin
        Dec(Depth);
        if Depth = 0 then
          Exit(Index + 1);
      end;
      Inc(Index);
    end;
    Exit;
  end;
  while (Index <= Count) and not IsSpaceChar(Text[Index]) and
    not (Text[Index] in [',', ']', '}']) do
    Inc(Index);
  Result := Index;
end;

function PreScan(const Text: UTF8String;
  out Stage, Code: UTF8String): Boolean;
var
  Index, Count, Depth, NextIndex, After, I: Integer;
  Ch: Char;
  Objects: array of TStringList;
  Key: UTF8String;
begin
  Result := False;
  Stage := '';
  Code := '';
  Count := Length(Text);
  if Count > PraxoPortableSharedMaxInputBytes then
  begin
    Stage := 'parse';
    Code := 'CONFIG_INPUT_TOO_LARGE';
    Exit;
  end;
  if not ValidUtf8(Text) then
  begin
    Stage := 'parse';
    Code := 'CONFIG_JSON_INVALID_UTF8';
    Exit;
  end;
  NextIndex := JsonEnd(Text, 1);
  if NextIndex > 0 then
  begin
    After := NextIndex;
    while (After <= Count) and IsSpaceChar(Text[After]) do
      Inc(After);
    if After <= Count then
    begin
      Stage := 'parse';
      Code := 'CONFIG_JSON_TRAILING';
      Exit;
    end;
  end;
  Depth := 0;
  SetLength(Objects, 0);
  try
    Index := 1;
    while Index <= Count do
    begin
      Ch := Text[Index];
      if Ch = '"' then
      begin
        NextIndex := ScanStringEnd(Text, Index);
        if NextIndex < 0 then
        begin
          Stage := 'parse';
          Code := 'CONFIG_JSON_INVALID';
          Exit;
        end;
        if Length(Objects) > 0 then
        begin
          After := NextIndex;
          while (After <= Count) and IsSpaceChar(Text[After]) do
            Inc(After);
          if (After <= Count) and (Text[After] = ':') then
          begin
            Key := Copy(Text, Index + 1, NextIndex - Index - 2);
            if Objects[High(Objects)].IndexOf(Key) >= 0 then
            begin
              Stage := 'parse';
              Code := 'CONFIG_JSON_DUPLICATE_KEY';
              Exit;
            end;
            Objects[High(Objects)].Add(Key);
          end;
        end;
        Index := NextIndex;
        Continue;
      end;
      if Ch = '{' then
      begin
        Inc(Depth);
        if Depth > PraxoPortableSharedMaxDepth then
        begin
          Stage := 'parse';
          Code := 'CONFIG_INPUT_TOO_DEEP';
          Exit;
        end;
        SetLength(Objects, Length(Objects) + 1);
        Objects[High(Objects)] := TStringList.Create;
        Objects[High(Objects)].CaseSensitive := True;
      end
      else if Ch = '[' then
      begin
        Inc(Depth);
        if Depth > PraxoPortableSharedMaxDepth then
        begin
          Stage := 'parse';
          Code := 'CONFIG_INPUT_TOO_DEEP';
          Exit;
        end;
      end
      else if Ch = '}' then
      begin
        if Depth > 0 then
          Dec(Depth);
        if Length(Objects) > 0 then
        begin
          Objects[High(Objects)].Free;
          SetLength(Objects, Length(Objects) - 1);
        end;
      end
      else if Ch = ']' then
      begin
        if Depth > 0 then
          Dec(Depth);
      end
      else if Ch = 'N' then
      begin
        if (Index + 2 <= Count) and (Copy(Text, Index, 3) = 'NaN') then
        begin
          Stage := 'parse';
          Code := 'CONFIG_JSON_INVALID';
          Exit;
        end;
      end
      else if Ch = 'I' then
      begin
        if (Index + 7 <= Count) and (Copy(Text, Index, 8) = 'Infinity') then
        begin
          Stage := 'parse';
          Code := 'CONFIG_JSON_INVALID';
          Exit;
        end;
      end
      else if Ch = '-' then
      begin
        if (Index + 8 <= Count) and (Copy(Text, Index, 9) = '-Infinity') then
        begin
          Stage := 'parse';
          Code := 'CONFIG_JSON_INVALID';
          Exit;
        end;
      end;
      Inc(Index);
    end;
  finally
    for I := 0 to High(Objects) do
      Objects[I].Free;
  end;
  Result := True;
end;

function PraxoPortableSharedFieldOf(Obj: TJSONObject; const Name: UTF8String): TJSONData;
begin
  if Obj = nil then
    Result := nil
  else
    Result := Obj.Find(Name);
end;

function PraxoPortableSharedFieldText(Obj: TJSONObject; const Name: UTF8String): UTF8String;
var
  Data: TJSONData;
begin
  Data := PraxoPortableSharedFieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtString) then
    Result := Data.AsString
  else
    Result := '';
end;

function PraxoPortableSharedFieldObject(Obj: TJSONObject; const Name: UTF8String): TJSONObject;
var
  Data: TJSONData;
begin
  Data := PraxoPortableSharedFieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtObject) then
    Result := TJSONObject(Data)
  else
    Result := nil;
end;

function PraxoPortableSharedFieldArray(Obj: TJSONObject; const Name: UTF8String): TJSONArray;
var
  Data: TJSONData;
begin
  Data := PraxoPortableSharedFieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtArray) then
    Result := TJSONArray(Data)
  else
    Result := nil;
end;

function PraxoPortableSharedFieldBool(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Boolean): Boolean;
var
  Data: TJSONData;
begin
  Data := PraxoPortableSharedFieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtBoolean) then
    Result := Data.AsBoolean
  else
    Result := DefaultValue;
end;

function PraxoPortableSharedFieldInt(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Int64): Int64;
var
  Data: TJSONData;
begin
  Data := PraxoPortableSharedFieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtNumber) then
    Result := Trunc(Data.AsFloat)
  else
    Result := DefaultValue;
end;

function PraxoPortableSharedStringIn(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;
var
  Index: Integer;
begin
  for Index := 0 to High(Values) do
    if Values[Index] = Value then
      Exit(True);
  Result := False;
end;

function PraxoPortableSharedHasDiagnostic(
  const Diagnostics: TPraxoPortableSharedDiagnostics;
  const Stage, Code: UTF8String): Boolean;
var
  Index: Integer;
begin
  for Index := 0 to High(Diagnostics) do
    if (Diagnostics[Index].Stage = Stage) and (Diagnostics[Index].Code = Code) then
      Exit(True);
  Result := False;
end;

function PraxoPortableSharedParseText(const Text: UTF8String;
  out Root: TJSONObject; out Diagnostics: TPraxoPortableSharedDiagnostics): Boolean;
var
  Stage, Code: UTF8String;
  Node: TJSONData;
begin
  Root := nil;
  SetLength(Diagnostics, 0);
  Result := False;
  if not PreScan(Text, Stage, Code) then
  begin
    PraxoPortableSharedAddDiagnostic(Diagnostics, Stage, Code, 'config');
    Exit;
  end;
  Node := nil;
  try
    try
      Node := PraxoParseJSON(Text);
    except
      on E: EPraxoJSON do
      begin
        PraxoPortableSharedAddDiagnostic(Diagnostics, 'parse', 'CONFIG_JSON_INVALID', 'config');
        Exit;
      end;
    end;
    if (Node = nil) or (Node.JSONType <> jtObject) then
    begin
      PraxoPortableSharedAddDiagnostic(Diagnostics, 'parse', 'CONFIG_JSON_NOT_OBJECT', 'config');
      Exit;
    end;
    Root := TJSONObject(Node);
    Node := nil;
    Result := True;
  finally
    Node.Free;
  end;
end;

end.
