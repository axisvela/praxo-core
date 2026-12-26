unit praxo_contract04_json;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, fpjson, praxo;

const
  PraxoContract04SpecVersion = '0.4.0';
  PraxoContract04ApiVersion = 'praxo.config/v1';
  PraxoContract04LegacySpecVersion = '0.3.0';
  PraxoContract04MaxInputBytes = 1048576;
  PraxoContract04MaxJsonDepth = 128;
  PraxoContract04MaxPortableInt = 2147483647;
  PraxoContract04MaxExactInt = 9007199254740991;

type
  EPraxoContract04Json = class(Exception)
  public
    Code: UTF8String;
    constructor CreateCode(const ACode, AMessage: UTF8String);
  end;

function PraxoContract04IsValidUtf8(const Text: UTF8String): Boolean;
function PraxoContract04ParseStrictAny(const Text: UTF8String): TJSONData;
function PraxoContract04ParseStrictDocument(const Text: UTF8String): TJSONObject;
function PraxoContract04CopyJson(Data: TJSONData): TJSONData;
procedure PraxoContract04MergeJsonObject(Target, Patch: TJSONObject);
function PraxoContract04Sha256Hex(const Text: UTF8String): UTF8String;
function PraxoContract04JsonText(Data: TJSONData): UTF8String;
function PraxoContract04IsPortableInt(Data: TJSONData;
  MinValue: Int64 = 0): Boolean;
function PraxoContract04IntValue(Data: TJSONData): Int64;
function PraxoContract04IsIntegerNumber(Data: TJSONData): Boolean;
function PraxoContract04FieldOf(Obj: TJSONObject;
  const Name: UTF8String): TJSONData;
function PraxoContract04FieldText(Obj: TJSONObject;
  const Name: UTF8String): UTF8String;
function PraxoContract04FieldObject(Obj: TJSONObject;
  const Name: UTF8String): TJSONObject;
function PraxoContract04FieldArray(Obj: TJSONObject;
  const Name: UTF8String): TJSONArray;
function PraxoContract04FieldBool(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Boolean): Boolean;
function PraxoContract04FieldInt(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Int64): Int64;
function PraxoContract04StringIn(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;
function PraxoContract04StringArrayOf(Data: TJSONData): TPraxoStringArray;

implementation

constructor EPraxoContract04Json.CreateCode(const ACode, AMessage: UTF8String);
begin
  inherited Create(AMessage);
  Code := ACode;
end;

function PraxoContract04IsValidUtf8(const Text: UTF8String): Boolean;
var
  Index, Offset, Count: Integer;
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
      (CodePoint > $10FFFF) or
      ((CodePoint >= $D800) and (CodePoint <= $DFFF)) then
      Exit;
  end;
  Result := True;
end;

procedure AppendRawByte(var Value: UTF8String; B: Byte);
begin
  SetLength(Value, Length(Value) + 1);
  Value[Length(Value)] := Chr(B);
end;

procedure AppendCodePoint(var Value: UTF8String; CodePoint: Cardinal);
begin
  if CodePoint <= $7F then
    AppendRawByte(Value, CodePoint)
  else if CodePoint <= $7FF then
  begin
    AppendRawByte(Value, $C0 or (CodePoint shr 6));
    AppendRawByte(Value, $80 or (CodePoint and $3F));
  end
  else if CodePoint <= $FFFF then
  begin
    AppendRawByte(Value, $E0 or (CodePoint shr 12));
    AppendRawByte(Value, $80 or ((CodePoint shr 6) and $3F));
    AppendRawByte(Value, $80 or (CodePoint and $3F));
  end
  else
  begin
    AppendRawByte(Value, $F0 or (CodePoint shr 18));
    AppendRawByte(Value, $80 or ((CodePoint shr 12) and $3F));
    AppendRawByte(Value, $80 or ((CodePoint shr 6) and $3F));
    AppendRawByte(Value, $80 or (CodePoint and $3F));
  end;
end;

type
  TStrictParser = class
  private
    Text: UTF8String;
    Pos: Integer;
    Len: Integer;
    procedure Fail(const Code, MessageText: UTF8String);
    procedure SkipSpace;
    function Peek: Integer;
    function ParseStringValue: UTF8String;
    function ParseNumberValue: TJSONData;
    function ParseValue(Depth: Integer): TJSONData;
    function ParseObjectValue(Depth: Integer): TJSONObject;
    function ParseArrayValue(Depth: Integer): TJSONArray;
    function ParseLiteralValue(const Literal: UTF8String;
      Value: TJSONData): TJSONData;
    function ReadHex4: Cardinal;
  public
    constructor Create(const AText: UTF8String);
    function ParseRoot: TJSONData;
  end;

constructor TStrictParser.Create(const AText: UTF8String);
begin
  Text := AText;
  Pos := 1;
  Len := Length(AText);
end;

procedure TStrictParser.Fail(const Code, MessageText: UTF8String);
begin
  raise EPraxoContract04Json.CreateCode(Code, MessageText);
end;

procedure TStrictParser.SkipSpace;
var
  B: Byte;
begin
  while Pos <= Len do
  begin
    B := Ord(Text[Pos]);
    if (B = 32) or (B = 9) or (B = 10) or (B = 13) then
      Inc(Pos)
    else
      Break;
  end;
end;

function TStrictParser.Peek: Integer;
begin
  if Pos <= Len then
    Result := Ord(Text[Pos])
  else
    Result := -1;
end;

function TStrictParser.ReadHex4: Cardinal;
var
  Index: Integer;
  B: Byte;
  Digit: Cardinal;
begin
  if Pos + 3 > Len then
    Fail('CONFIG_JSON_INVALID', 'invalid unicode escape');
  Result := 0;
  for Index := 0 to 3 do
  begin
    B := Ord(Text[Pos]);
    Inc(Pos);
    if (B >= Ord('0')) and (B <= Ord('9')) then
      Digit := B - Ord('0')
    else if (B >= Ord('a')) and (B <= Ord('f')) then
      Digit := B - Ord('a') + 10
    else if (B >= Ord('A')) and (B <= Ord('F')) then
      Digit := B - Ord('A') + 10
    else
      Fail('CONFIG_JSON_INVALID', 'invalid unicode escape');
    Result := Result * 16 + Digit;
  end;
end;

function TStrictParser.ParseStringValue: UTF8String;
var
  B, Esc: Byte;
  Code, Low: Cardinal;
begin
  Result := '';
  Inc(Pos);
  while Pos <= Len do
  begin
    B := Ord(Text[Pos]);
    Inc(Pos);
    if B = Ord('"') then
      Exit;
    if B = Ord('\') then
    begin
      if Pos > Len then
        Fail('CONFIG_JSON_INVALID', 'unterminated escape');
      Esc := Ord(Text[Pos]);
      Inc(Pos);
      case Esc of
        Ord('"'): AppendRawByte(Result, Ord('"'));
        Ord('\'): AppendRawByte(Result, Ord('\'));
        Ord('/'): AppendRawByte(Result, Ord('/'));
        Ord('b'): AppendRawByte(Result, 8);
        Ord('f'): AppendRawByte(Result, 12);
        Ord('n'): AppendRawByte(Result, 10);
        Ord('r'): AppendRawByte(Result, 13);
        Ord('t'): AppendRawByte(Result, 9);
        Ord('u'):
          begin
            Code := ReadHex4;
            if (Code >= $D800) and (Code <= $DBFF) then
            begin
              if (Pos + 1 > Len) or (Text[Pos] <> '\') or
                (Text[Pos + 1] <> 'u') then
                Fail('CONFIG_JSON_INVALID', 'unpaired surrogate');
              Inc(Pos, 2);
              Low := ReadHex4;
              if (Low < $DC00) or (Low > $DFFF) then
                Fail('CONFIG_JSON_INVALID', 'unpaired surrogate');
              Code := $10000 + ((Code - $D800) shl 10) + (Low - $DC00);
            end
            else if (Code >= $DC00) and (Code <= $DFFF) then
              Fail('CONFIG_JSON_INVALID', 'unpaired surrogate');
            AppendCodePoint(Result, Code);
          end;
      else
        Fail('CONFIG_JSON_INVALID', 'invalid escape sequence');
      end;
      Continue;
    end;
    if B < $20 then
      Fail('CONFIG_JSON_INVALID', 'unescaped control character');
    AppendRawByte(Result, B);
  end;
  Fail('CONFIG_JSON_INVALID', 'unterminated string');
end;

function ExceedsFloat64Range(const Token: UTF8String): Boolean;
var
  I, ExpPos, MantEnd, IntDigits, LeadZeros, ExplicitExp, DecimalOrder: Integer;
  SignMult: Integer;
  HasNonZero: Boolean;
  ExpText: UTF8String;
begin
  Result := False;
  ExpPos := 0;
  for I := 1 to Length(Token) do
    if (Token[I] = 'e') or (Token[I] = 'E') then
    begin
      ExpPos := I;
      Break;
    end;
  if ExpPos > 0 then
    MantEnd := ExpPos - 1
  else
    MantEnd := Length(Token);
  ExplicitExp := 0;
  if ExpPos > 0 then
  begin
    ExpText := Copy(Token, ExpPos + 1, Length(Token) - ExpPos);
    SignMult := 1;
    if (Length(ExpText) > 0) and (ExpText[1] = '+') then
      Delete(ExpText, 1, 1)
    else if (Length(ExpText) > 0) and (ExpText[1] = '-') then
    begin
      SignMult := -1;
      Delete(ExpText, 1, 1);
    end;
    ExplicitExp := 0;
    for I := 1 to Length(ExpText) do
    begin
      if ExplicitExp > 100000 then
      begin
        ExplicitExp := 100001;
        Break;
      end;
      ExplicitExp := ExplicitExp * 10 + (Ord(ExpText[I]) - Ord('0'));
    end;
    ExplicitExp := ExplicitExp * SignMult;
  end;
  IntDigits := 0;
  LeadZeros := 0;
  HasNonZero := False;
  for I := 1 to MantEnd do
  begin
    if Token[I] = '.' then
      Break;
    Inc(IntDigits);
    if Token[I] = '0' then
    begin
      if not HasNonZero then
        Inc(LeadZeros);
    end
    else
      HasNonZero := True;
  end;
  if not HasNonZero then
  begin
    for I := 1 to MantEnd do
      if (Token[I] >= '1') and (Token[I] <= '9') then
      begin
        HasNonZero := True;
        Break;
      end;
  end;
  if not HasNonZero then
    Exit(False);
  DecimalOrder := (IntDigits - LeadZeros - 1) + ExplicitExp;
  Result := DecimalOrder > 308;
end;

function TStrictParser.ParseNumberValue: TJSONData;
var
  StartPos, I: Integer;
  IsFloatNumber, Negative: Boolean;
  B: Byte;
  Token: UTF8String;
  IntegerValue, Magnitude: Int64;
  FloatValue: Double;
  FS: TFormatSettings;
begin
  StartPos := Pos;
  if Peek = Ord('-') then
    Inc(Pos);
  if Pos > Len then
    Fail('CONFIG_JSON_INVALID', 'invalid number');
  B := Ord(Text[Pos]);
  if B = Ord('0') then
    Inc(Pos)
  else if (B >= Ord('1')) and (B <= Ord('9')) then
  begin
    Inc(Pos);
    while (Pos <= Len) and (Ord(Text[Pos]) >= Ord('0')) and
      (Ord(Text[Pos]) <= Ord('9')) do
      Inc(Pos);
  end
  else
    Fail('CONFIG_JSON_INVALID', 'invalid number');
  IsFloatNumber := False;
  if (Pos <= Len) and (Ord(Text[Pos]) = Ord('.')) then
  begin
    IsFloatNumber := True;
    Inc(Pos);
    if (Pos > Len) or (Ord(Text[Pos]) < Ord('0')) or
      (Ord(Text[Pos]) > Ord('9')) then
      Fail('CONFIG_JSON_INVALID', 'invalid fraction');
    while (Pos <= Len) and (Ord(Text[Pos]) >= Ord('0')) and
      (Ord(Text[Pos]) <= Ord('9')) do
      Inc(Pos);
  end;
  if (Pos <= Len) and ((Ord(Text[Pos]) = Ord('e')) or
    (Ord(Text[Pos]) = Ord('E'))) then
  begin
    IsFloatNumber := True;
    Inc(Pos);
    if (Pos <= Len) and ((Ord(Text[Pos]) = Ord('+')) or
      (Ord(Text[Pos]) = Ord('-'))) then
      Inc(Pos);
    if (Pos > Len) or (Ord(Text[Pos]) < Ord('0')) or
      (Ord(Text[Pos]) > Ord('9')) then
      Fail('CONFIG_JSON_INVALID', 'invalid exponent');
    while (Pos <= Len) and (Ord(Text[Pos]) >= Ord('0')) and
      (Ord(Text[Pos]) <= Ord('9')) do
      Inc(Pos);
  end;
  Token := Copy(Text, StartPos, Pos - StartPos);
  if not IsFloatNumber then
  begin
    Negative := Copy(Token, 1, 1) = '-';
    if Negative then
      Token := Copy(Token, 2, Length(Token));
    Magnitude := 0;
    for I := 1 to Length(Token) do
    begin
      if Magnitude > (PraxoContract04MaxExactInt -
        (Ord(Token[I]) - Ord('0'))) div 10 then
        Fail('CONFIG_JSON_INVALID', 'integer exceeds exact JSON range');
      Magnitude := Magnitude * 10 + (Ord(Token[I]) - Ord('0'));
    end;
    if Negative then
      IntegerValue := -Magnitude
    else
      IntegerValue := Magnitude;
    Exit(TJSONInt64Number.Create(IntegerValue));
  end;
  if ExceedsFloat64Range(Token) then
    Fail('CONFIG_JSON_INVALID', 'non-finite number is not allowed');
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  try
    FloatValue := StrToFloat(Token, FS);
  except
    on E: Exception do
      Fail('CONFIG_JSON_INVALID', 'non-finite number is not allowed');
  end;
  if IsNan(FloatValue) or IsInfinite(FloatValue) then
    Fail('CONFIG_JSON_INVALID', 'non-finite number is not allowed');
  Result := TJSONFloatNumber.Create(FloatValue);
end;

function TStrictParser.ParseLiteralValue(const Literal: UTF8String;
  Value: TJSONData): TJSONData;
var
  Index: Integer;
begin
  for Index := 1 to Length(Literal) do
  begin
    if (Pos > Len) or (Ord(Text[Pos]) <> Ord(Literal[Index])) then
      Fail('CONFIG_JSON_INVALID', 'invalid literal');
    Inc(Pos);
  end;
  Result := Value;
end;

function TStrictParser.ParseObjectValue(Depth: Integer): TJSONObject;
var
  Key: UTF8String;
  Seen: TStringList;
  Value: TJSONData;
  B: Byte;
begin
  Result := TJSONObject.Create;
  Seen := TStringList.Create;
  try
    Seen.CaseSensitive := True;
    Inc(Pos);
    SkipSpace;
    if Peek = Ord('}') then
    begin
      Inc(Pos);
      Exit;
    end;
    while True do
    begin
      SkipSpace;
      if Peek <> Ord('"') then
        Fail('CONFIG_JSON_INVALID', 'object key must be a string');
      Key := ParseStringValue;
      if Seen.IndexOf(Key) >= 0 then
        Fail('CONFIG_JSON_DUPLICATE_KEY', 'duplicate JSON object key');
      Seen.Add(Key);
      SkipSpace;
      if Peek <> Ord(':') then
        Fail('CONFIG_JSON_INVALID', 'expected colon after object key');
      Inc(Pos);
      Value := ParseValue(Depth);
      Result.Add(Key, Value);
      SkipSpace;
      if Pos > Len then
        Fail('CONFIG_JSON_INVALID', 'unterminated object');
      B := Ord(Text[Pos]);
      Inc(Pos);
      if B = Ord('}') then
        Exit;
      if B <> Ord(',') then
        Fail('CONFIG_JSON_INVALID', 'expected comma or object end');
    end;
  finally
    Seen.Free;
  end;
end;

function TStrictParser.ParseArrayValue(Depth: Integer): TJSONArray;
var
  Value: TJSONData;
  B: Byte;
begin
  Result := TJSONArray.Create;
  Inc(Pos);
  SkipSpace;
  if Peek = Ord(']') then
  begin
    Inc(Pos);
    Exit;
  end;
  while True do
  begin
    Value := ParseValue(Depth);
    Result.Add(Value);
    SkipSpace;
    if Pos > Len then
      Fail('CONFIG_JSON_INVALID', 'unterminated array');
    B := Ord(Text[Pos]);
    Inc(Pos);
    if B = Ord(']') then
      Exit;
    if B <> Ord(',') then
      Fail('CONFIG_JSON_INVALID', 'expected comma or array end');
  end;
end;

function TStrictParser.ParseValue(Depth: Integer): TJSONData;
var
  B: Integer;
begin
  if Depth > PraxoContract04MaxJsonDepth then
    Fail('CONFIG_JSON_INVALID', 'maximum nesting depth exceeded');
  SkipSpace;
  if Pos > Len then
    Fail('CONFIG_JSON_INVALID', 'unexpected end of input');
  B := Peek;
  if B = Ord('{') then
    Exit(ParseObjectValue(Depth + 1));
  if B = Ord('[') then
    Exit(ParseArrayValue(Depth + 1));
  if B = Ord('"') then
    Exit(TJSONString.Create(ParseStringValue));
  if B = Ord('t') then
    Exit(ParseLiteralValue('true', TJSONBoolean.Create(True)));
  if B = Ord('f') then
    Exit(ParseLiteralValue('false', TJSONBoolean.Create(False)));
  if B = Ord('n') then
    Exit(ParseLiteralValue('null', TJSONNull.Create));
  if (B = Ord('-')) or ((B >= Ord('0')) and (B <= Ord('9'))) then
    Exit(ParseNumberValue);
  Fail('CONFIG_JSON_INVALID', 'unexpected character in JSON input');
  Result := nil;
end;

function TStrictParser.ParseRoot: TJSONData;
begin
  SkipSpace;
  Result := ParseValue(0);
  SkipSpace;
  if Pos <= Len then
    Fail('CONFIG_JSON_TRAILING', 'trailing data after JSON value');
end;

function PraxoContract04ParseStrictAny(const Text: UTF8String): TJSONData;
var
  Parser: TStrictParser;
begin
  if Length(Text) > PraxoContract04MaxInputBytes then
    raise EPraxoContract04Json.CreateCode('CONFIG_JSON_TOO_LARGE',
      'configuration exceeds the input limit');
  if not PraxoContract04IsValidUtf8(Text) then
    raise EPraxoContract04Json.CreateCode('CONFIG_JSON_INVALID_UTF8',
      'input is not valid UTF-8');
  Parser := TStrictParser.Create(Text);
  try
    Result := Parser.ParseRoot;
  finally
    Parser.Free;
  end;
end;

function PraxoContract04ParseStrictDocument(const Text: UTF8String): TJSONObject;
var
  Value: TJSONData;
begin
  Value := PraxoContract04ParseStrictAny(Text);
  if Value.JSONType <> jtObject then
  begin
    Value.Free;
    raise EPraxoContract04Json.CreateCode('CONFIG_JSON_NOT_OBJECT',
      'configuration must be a JSON object');
  end;
  Result := TJSONObject(Value);
end;

function PraxoContract04CopyJson(Data: TJSONData): TJSONData;
begin
  if Data = nil then
    Result := nil
  else
    Result := Data.Clone;
end;

procedure PraxoContract04MergeJsonObject(Target, Patch: TJSONObject);
var
  Index: Integer;
  Key: UTF8String;
  Value, Existing: TJSONData;
begin
  if (Target = nil) or (Patch = nil) then
    Exit;
  for Index := 0 to Patch.Count - 1 do
  begin
    Key := Patch.Names[Index];
    Value := Patch.Items[Index];
    Existing := Target.Find(Key);
    if (Existing <> nil) and (Existing.JSONType = jtObject) and
      (Value <> nil) and (Value.JSONType = jtObject) then
      PraxoContract04MergeJsonObject(TJSONObject(Existing),
        TJSONObject(Value))
    else
    begin
      if Existing <> nil then
        Target.Delete(Key);
      if Value <> nil then
        Target.Add(Key, Value.Clone)
      else
        Target.Add(Key, TJSONNull.Create);
    end;
  end;
end;

function PraxoContract04JsonText(Data: TJSONData): UTF8String;
begin
  if Data = nil then
    Result := 'null'
  else
    Result := Data.AsJSON;
end;

function PraxoContract04IsIntegerNumber(Data: TJSONData): Boolean;
var
  Number: TJSONNumber;
begin
  if (Data = nil) or (Data.JSONType <> jtNumber) then
    Exit(False);
  Number := TJSONNumber(Data);
  if Number.NumberType = ntFloat then
    Exit(False);
  if IsNan(Number.AsFloat) or IsInfinite(Number.AsFloat) then
    Exit(False);
  Result := Frac(Number.AsFloat) = 0;
end;

function PraxoContract04IntValue(Data: TJSONData): Int64;
begin
  Result := TJSONNumber(Data).AsInt64;
end;

function PraxoContract04IsPortableInt(Data: TJSONData;
  MinValue: Int64): Boolean;
var
  Value: Int64;
begin
  if not PraxoContract04IsIntegerNumber(Data) then
    Exit(False);
  Value := TJSONNumber(Data).AsInt64;
  Result := (Value >= MinValue) and (Value <= PraxoContract04MaxPortableInt);
end;

function PraxoContract04FieldOf(Obj: TJSONObject;
  const Name: UTF8String): TJSONData;
begin
  if Obj = nil then
    Result := nil
  else
    Result := Obj.Find(Name);
end;

function PraxoContract04FieldText(Obj: TJSONObject;
  const Name: UTF8String): UTF8String;
var
  Data: TJSONData;
begin
  Data := PraxoContract04FieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtString) then
    Result := Data.AsString
  else
    Result := '';
end;

function PraxoContract04FieldObject(Obj: TJSONObject;
  const Name: UTF8String): TJSONObject;
var
  Data: TJSONData;
begin
  Data := PraxoContract04FieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtObject) then
    Result := TJSONObject(Data)
  else
    Result := nil;
end;

function PraxoContract04FieldArray(Obj: TJSONObject;
  const Name: UTF8String): TJSONArray;
var
  Data: TJSONData;
begin
  Data := PraxoContract04FieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtArray) then
    Result := TJSONArray(Data)
  else
    Result := nil;
end;

function PraxoContract04FieldBool(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Boolean): Boolean;
var
  Data: TJSONData;
begin
  Data := PraxoContract04FieldOf(Obj, Name);
  if (Data <> nil) and (Data.JSONType = jtBoolean) then
    Result := Data.AsBoolean
  else
    Result := DefaultValue;
end;

function PraxoContract04FieldInt(Obj: TJSONObject; const Name: UTF8String;
  DefaultValue: Int64): Int64;
var
  Data: TJSONData;
begin
  Data := PraxoContract04FieldOf(Obj, Name);
  if (Data <> nil) and PraxoContract04IsIntegerNumber(Data) then
    Result := PraxoContract04IntValue(Data)
  else
    Result := DefaultValue;
end;

function PraxoContract04StringIn(const Values: TPraxoStringArray;
  const Value: UTF8String): Boolean;
var
  Index: Integer;
begin
  for Index := 0 to High(Values) do
    if Values[Index] = Value then
      Exit(True);
  Result := False;
end;

function PraxoContract04StringArrayOf(Data: TJSONData): TPraxoStringArray;
var
  List: TJSONArray;
  Index: Integer;
begin
  Result := nil;
  if (Data = nil) or (Data.JSONType <> jtArray) then
    Exit;
  List := TJSONArray(Data);
  SetLength(Result, 0);
  for Index := 0 to List.Count - 1 do
    if List.Items[Index].JSONType = jtString then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := List.Items[Index].AsString;
    end;
end;

function RotateRight32(Value: LongWord; Bits: Integer): LongWord;
begin
  Result := (Value shr Bits) or (Value shl (32 - Bits));
end;

function Sha256Hex(const Text: UTF8String): UTF8String;
const
  K: array[0..63] of LongWord = (
    $428a2f98, $71374491, $b5c0fbcf, $e9b5dba5,
    $3956c25b, $59f111f1, $923f82a4, $ab1c5ed5,
    $d807aa98, $12835b01, $243185be, $550c7dc3,
    $72be5d74, $80deb1fe, $9bdc06a7, $c19bf174,
    $e49b69c1, $efbe4786, $0fc19dc6, $240ca1cc,
    $2de92c6f, $4a7484aa, $5cb0a9dc, $76f988da,
    $983e5152, $a831c66d, $b00327c8, $bf597fc7,
    $c6e00bf3, $d5a79147, $06ca6351, $14292967,
    $27b70a85, $2e1b2138, $4d2c6dfc, $53380d13,
    $650a7354, $766a0abb, $81c2c92e, $92722c85,
    $a2bfe8a1, $a81a664b, $c24b8b70, $c76c51a3,
    $d192e819, $d6990624, $f40e3585, $106aa070,
    $19a4c116, $1e376c08, $2748774c, $34b0bcb5,
    $391c0cb3, $4ed8aa4a, $5b9cca4f, $682e6ff3,
    $748f82ee, $78a5636f, $84c87814, $8cc70208,
    $90befffa, $a4506ceb, $bef9a3f7, $c67178f2
  );
var
  H: array[0..7] of LongWord;
  W: array[0..63] of LongWord;
  Bytes: array of Byte;
  TotalLen: Int64;
  ChunkStart, I, J: Integer;
  A, B, C, D, E, F, G, Hh, S0, S1, Ch, Maj, Temp1, Temp2: LongWord;
  BitLen: QWord;
  Digest, WordHex: UTF8String;

  procedure AppendByte(BValue: Byte);
  begin
    SetLength(Bytes, Length(Bytes) + 1);
    Bytes[High(Bytes)] := BValue;
  end;

  function HexDigit(Value: Byte): Char;
  begin
    if Value < 10 then
      Result := Chr(Ord('0') + Value)
    else
      Result := Chr(Ord('a') + Value - 10);
  end;

begin
  H[0] := $6a09e667; H[1] := $bb67ae85; H[2] := $3c6ef372;
  H[3] := $a54ff53a; H[4] := $510e527f; H[5] := $9b05688c;
  H[6] := $1f83d9ab; H[7] := $5be0cd19;
  SetLength(Bytes, 0);
  for I := 1 to Length(Text) do
    AppendByte(Ord(Text[I]));
  TotalLen := Length(Text);
  AppendByte($80);
  while (Length(Bytes) mod 64) <> 56 do
    AppendByte(0);
  BitLen := QWord(TotalLen) * 8;
  for I := 7 downto 0 do
    AppendByte(Byte((BitLen shr (I * 8)) and $FF));
  ChunkStart := 0;
  while ChunkStart < Length(Bytes) do
  begin
    for I := 0 to 15 do
    begin
      J := ChunkStart + I * 4;
      W[I] := (LongWord(Bytes[J]) shl 24) or
        (LongWord(Bytes[J + 1]) shl 16) or
        (LongWord(Bytes[J + 2]) shl 8) or
        LongWord(Bytes[J + 3]);
    end;
    for I := 16 to 63 do
    begin
      S0 := RotateRight32(W[I - 15], 7) xor RotateRight32(W[I - 15], 18) xor
        (W[I - 15] shr 3);
      S1 := RotateRight32(W[I - 2], 17) xor RotateRight32(W[I - 2], 19) xor
        (W[I - 2] shr 10);
      W[I] := W[I - 16] + S0 + W[I - 7] + S1;
    end;
    A := H[0]; B := H[1]; C := H[2]; D := H[3];
    E := H[4]; F := H[5]; G := H[6]; Hh := H[7];
    for I := 0 to 63 do
    begin
      S1 := RotateRight32(E, 6) xor RotateRight32(E, 11) xor
        RotateRight32(E, 25);
      Ch := (E and F) xor ((not E) and G);
      Temp1 := Hh + S1 + Ch + K[I] + W[I];
      S0 := RotateRight32(A, 2) xor RotateRight32(A, 13) xor
        RotateRight32(A, 22);
      Maj := (A and B) xor (A and C) xor (B and C);
      Temp2 := S0 + Maj;
      Hh := G;
      G := F;
      F := E;
      E := D + Temp1;
      D := C;
      C := B;
      B := A;
      A := Temp1 + Temp2;
    end;
    H[0] := H[0] + A; H[1] := H[1] + B;
    H[2] := H[2] + C; H[3] := H[3] + D;
    H[4] := H[4] + E; H[5] := H[5] + F;
    H[6] := H[6] + G; H[7] := H[7] + Hh;
    Inc(ChunkStart, 64);
  end;
  Digest := '';
  for I := 0 to 7 do
  begin
    WordHex := LowerCase(IntToHex(H[I], 8));
    Digest := Digest + WordHex;
  end;
  Result := Digest;
end;

function PraxoContract04Sha256Hex(const Text: UTF8String): UTF8String;
begin
  Result := Sha256Hex(Text);
end;

end.
