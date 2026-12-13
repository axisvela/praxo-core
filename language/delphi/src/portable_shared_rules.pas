unit portable_shared_rules;
{$mode objfpc}{$H+}

interface

uses
  Math, fpjson, praxo;

function PraxoPortableSharedOnlyKeys(Obj: TJSONObject;
  const Allowed: array of UTF8String): Boolean;
function PraxoPortableSharedIsSemver(const Value: UTF8String): Boolean;
function PraxoPortableSharedIsEnvName(const Value: UTF8String): Boolean;
function PraxoPortableSharedIsRequirement(const Value: UTF8String): Boolean;
function PraxoPortableSharedIsExtensionId(const Value: UTF8String): Boolean;
function PraxoPortableSharedBindingSafe(const Value: UTF8String): Boolean;
function PraxoPortableSharedIntegerInRange(Data: TJSONData;
  MinValue, MaxValue: Int64; out Value: Int64): Boolean;

implementation

function IsAsciiDigit(Ch: Char): Boolean; inline;
begin
  Result := (Ch >= '0') and (Ch <= '9');
end;

function IsLowerAlpha(Ch: Char): Boolean; inline;
begin
  Result := (Ch >= 'a') and (Ch <= 'z');
end;

function IsUpperAlpha(Ch: Char): Boolean; inline;
begin
  Result := (Ch >= 'A') and (Ch <= 'Z');
end;

function IsAsciiAlnum(Ch: Char): Boolean; inline;
begin
  Result := IsAsciiDigit(Ch) or IsLowerAlpha(Ch) or IsUpperAlpha(Ch);
end;

function PraxoPortableSharedOnlyKeys(Obj: TJSONObject;
  const Allowed: array of UTF8String): Boolean;
var
  Index, Choice: Integer;
  Found: Boolean;
begin
  Result := False;
  if Obj = nil then
    Exit;
  for Index := 0 to Obj.Count - 1 do
  begin
    Found := False;
    for Choice := Low(Allowed) to High(Allowed) do
      if Obj.Names[Index] = Allowed[Choice] then
      begin
        Found := True;
        Break;
      end;
    if not Found then
      Exit;
  end;
  Result := True;
end;

function PraxoPortableSharedIsSemver(const Value: UTF8String): Boolean;
var
  Index, Parts, StartIndex: Integer;
begin
  Result := False;
  if Length(Value) = 0 then
    Exit;
  Parts := 0;
  StartIndex := 1;
  for Index := 1 to Length(Value) + 1 do
  begin
    if (Index > Length(Value)) or (Value[Index] = '.') then
    begin
      if Index = StartIndex then
        Exit;
      Inc(Parts);
      StartIndex := Index + 1;
    end
    else if not IsAsciiDigit(Value[Index]) then
      Exit;
  end;
  Result := Parts = 3;
end;

function PraxoPortableSharedIsEnvName(const Value: UTF8String): Boolean;
var
  Index: Integer;
begin
  Result := False;
  if Length(Value) = 0 then
    Exit;
  if not (IsLowerAlpha(Value[1]) or IsUpperAlpha(Value[1]) or (Value[1] = '_')) then
    Exit;
  for Index := 2 to Length(Value) do
    if not (IsAsciiAlnum(Value[Index]) or (Value[Index] = '_')) then
      Exit;
  Result := True;
end;

function PraxoPortableSharedIsRequirement(const Value: UTF8String): Boolean;
var
  Index: Integer;
begin
  Result := False;
  if Length(Value) = 0 then
    Exit;
  if not (IsLowerAlpha(Value[1]) or IsAsciiDigit(Value[1])) then
    Exit;
  for Index := 2 to Length(Value) do
    if not (IsLowerAlpha(Value[Index]) or IsAsciiDigit(Value[Index]) or
      (Value[Index] = '.') or (Value[Index] = '-')) then
      Exit;
  Result := True;
end;

function PraxoPortableSharedIsExtensionId(const Value: UTF8String): Boolean;
var
  Parts: TPraxoStringArray;
  Index, CharIndex, Count: Integer;
  Part: UTF8String;
begin
  Result := False;
  SetLength(Parts, 0);
  Count := 0;
  Part := '';
  for Index := 1 to Length(Value) + 1 do
  begin
    if (Index > Length(Value)) or (Value[Index] = '.') then
    begin
      SetLength(Parts, Count + 1);
      Parts[Count] := Part;
      Inc(Count);
      Part := '';
    end
    else
      Part := Part + Value[Index];
  end;
  if Length(Parts) < 3 then
    Exit;
  Part := Parts[0];
  if (Length(Part) = 0) or not IsLowerAlpha(Part[1]) then
    Exit;
  for CharIndex := 2 to Length(Part) do
    if not (IsLowerAlpha(Part[CharIndex]) or IsAsciiDigit(Part[CharIndex]) or
      (Part[CharIndex] = '-')) then
      Exit;
  for Index := 1 to High(Parts) - 1 do
  begin
    Part := Parts[Index];
    if (Length(Part) = 0) or not (IsLowerAlpha(Part[1]) or IsAsciiDigit(Part[1])) then
      Exit;
    for CharIndex := 2 to Length(Part) do
      if not (IsLowerAlpha(Part[CharIndex]) or IsAsciiDigit(Part[CharIndex]) or
        (Part[CharIndex] = '-')) then
        Exit;
  end;
  Part := Parts[High(Parts)];
  if (Length(Part) < 2) or (Part[1] <> 'v') then
    Exit;
  for CharIndex := 2 to Length(Part) do
    if not IsAsciiDigit(Part[CharIndex]) then
      Exit;
  Result := True;
end;

function PraxoPortableSharedBindingSafe(const Value: UTF8String): Boolean;
begin
  Result := False;
  if Length(Value) = 0 then
    Exit;
  if Value[1] = '.' then
    Exit;
  if Pos('://', Value) > 0 then
    Exit;
  if Pos('/', Value) > 0 then
    Exit;
  if Pos('\', Value) > 0 then
    Exit;
  if Pos(' ', Value) > 0 then
    Exit;
  if Pos(#9, Value) > 0 then
    Exit;
  if Pos(#10, Value) > 0 then
    Exit;
  Result := True;
end;

function PraxoPortableSharedIntegerInRange(Data: TJSONData;
  MinValue, MaxValue: Int64; out Value: Int64): Boolean;
var
  Number: Double;
begin
  Result := False;
  Value := 0;
  if (Data = nil) or (Data.JSONType <> jtNumber) then
    Exit;
  Number := Data.AsFloat;
  if IsNan(Number) or IsInfinite(Number) then
    Exit;
  if (Number < MinValue) or (Number > MaxValue) then
    Exit;
  if Number <> Trunc(Number) then
    Exit;
  Value := Trunc(Number);
  Result := True;
end;

end.
