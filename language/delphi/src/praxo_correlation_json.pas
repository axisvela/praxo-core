unit praxo_correlation_json;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, RegExpr, fpjson;

type
  EPraxoCorrelationError = class(Exception)
  public
    Code: UTF8String;
    constructor CreateCode(const ACode, AMessage: UTF8String);
  end;

procedure PraxoCorrelationRaiseInvalid(const Detail: UTF8String);
procedure PraxoCorrelationRaiseConflict(const Detail: UTF8String);

function PraxoCorrelationField(Obj: TJSONObject; const Name: UTF8String): TJSONData;
function PraxoCorrelationHasField(Obj: TJSONObject; const Name: UTF8String): Boolean;
function PraxoCorrelationTryObject(Data: TJSONData; out Obj: TJSONObject): Boolean;
function PraxoCorrelationTryArray(Data: TJSONData; out Arr: TJSONArray): Boolean;
function PraxoCorrelationStrictBool(Data: TJSONData; out Value: Boolean): Boolean;
function PraxoCorrelationHasControl(const Text: UTF8String): Boolean;
function PraxoCorrelationMatches(const Value, Pattern: UTF8String): Boolean;
function PraxoCorrelationCodepointCount(const Text: UTF8String): Integer;
function PraxoCorrelationIsTrimmed(const Text: UTF8String): Boolean;
function PraxoCorrelationCanonicalJSON(Data: TJSONData): UTF8String;
function PraxoCorrelationQuoteJSON(const Text: UTF8String): UTF8String;
procedure PraxoCorrelationAddString(Obj: TJSONObject; const Name, Value: UTF8String);
procedure PraxoCorrelationAddBool(Obj: TJSONObject; const Name: UTF8String; Value: Boolean);

implementation

constructor EPraxoCorrelationError.CreateCode(const ACode, AMessage: UTF8String);
begin
  inherited Create(AMessage);
  Code := ACode;
end;

procedure PraxoCorrelationRaiseInvalid(const Detail: UTF8String);
begin
  raise EPraxoCorrelationError.CreateCode('AGENT_CORRELATION_INVALID', Detail);
end;

procedure PraxoCorrelationRaiseConflict(const Detail: UTF8String);
begin
  raise EPraxoCorrelationError.CreateCode('AGENT_CORRELATION_CONFLICT', Detail);
end;

function PraxoCorrelationField(Obj: TJSONObject; const Name: UTF8String): TJSONData;
begin
  if Obj = nil then
    Result := nil
  else
    Result := Obj.Find(Name);
end;

function PraxoCorrelationHasField(Obj: TJSONObject; const Name: UTF8String): Boolean;
begin
  Result := (Obj <> nil) and (Obj.Find(Name) <> nil);
end;

function PraxoCorrelationTryObject(Data: TJSONData; out Obj: TJSONObject): Boolean;
begin
  if (Data <> nil) and (Data.JSONType = jtObject) then
  begin
    Obj := TJSONObject(Data);
    Exit(True);
  end;
  Obj := nil;
  Result := False;
end;

function PraxoCorrelationTryArray(Data: TJSONData; out Arr: TJSONArray): Boolean;
begin
  if (Data <> nil) and (Data.JSONType = jtArray) then
  begin
    Arr := TJSONArray(Data);
    Exit(True);
  end;
  Arr := nil;
  Result := False;
end;

function PraxoCorrelationStrictBool(Data: TJSONData; out Value: Boolean): Boolean;
begin
  if (Data <> nil) and (Data.JSONType = jtBoolean) then
  begin
    Value := TJSONBoolean(Data).AsBoolean;
    Exit(True);
  end;
  Value := False;
  Result := False;
end;

function PraxoCorrelationHasControl(const Text: UTF8String): Boolean;
var
  i: Integer;
  b: Byte;
begin
  for i := 1 to Length(Text) do
  begin
    b := Ord(Text[i]);
    if (b < 32) or (b = 127) then
      Exit(True);
  end;
  Result := False;
end;

function PraxoCorrelationMatches(const Value, Pattern: UTF8String): Boolean;
var
  Regex: TRegExpr;
begin
  Regex := TRegExpr.Create(Pattern);
  try
    Result := Regex.Exec(Value) and (Regex.MatchPos[0] = 1) and
      (Regex.MatchLen[0] = Length(Value));
  finally
    Regex.Free;
  end;
end;

function PraxoCorrelationCodepointCount(const Text: UTF8String): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 1 to Length(Text) do
    if (Ord(Text[i]) and $C0) <> $80 then
      Inc(Result);
end;

function PraxoCorrelationIsTrimmed(const Text: UTF8String): Boolean;
begin
  Result := Text = Trim(Text);
end;

function PraxoCorrelationQuoteJSON(const Text: UTF8String): UTF8String;
const
  HexDigits = '0123456789abcdef';
var
  i: Integer;
  b: Byte;
begin
  Result := '"';
  for i := 1 to Length(Text) do
  begin
    b := Ord(Text[i]);
    case b of
      34: Result := Result + '\"';
      92: Result := Result + '\\';
      8: Result := Result + '\b';
      12: Result := Result + '\f';
      10: Result := Result + '\n';
      13: Result := Result + '\r';
      9: Result := Result + '\t';
      0..7, 11, 14..31:
        Result := Result + '\u00' + HexDigits[(b shr 4) + 1] +
          HexDigits[(b and 15) + 1];
    else
      Result := Result + Chr(b);
    end;
  end;
  Result := Result + '"';
end;

function PraxoCorrelationCanonicalJSON(Data: TJSONData): UTF8String;
var
  i, j, n: Integer;
  keys: array of UTF8String;
  temp: UTF8String;
  Obj: TJSONObject;
  Arr: TJSONArray;
  Item: TJSONData;
begin
  if Data = nil then
    Exit('null');
  case Data.JSONType of
    jtNull: Result := 'null';
    jtBoolean:
      if TJSONBoolean(Data).AsBoolean then
        Result := 'true'
      else
        Result := 'false';
    jtNumber: Result := Data.AsJSON;
    jtString: Result := PraxoCorrelationQuoteJSON(TJSONString(Data).AsString);
    jtArray:
      begin
        Arr := TJSONArray(Data);
        Result := '[';
        for i := 0 to Arr.Count - 1 do
        begin
          if i > 0 then Result := Result + ',';
          Result := Result + PraxoCorrelationCanonicalJSON(Arr.Items[i]);
        end;
        Result := Result + ']';
      end;
    jtObject:
      begin
        Obj := TJSONObject(Data);
        SetLength(keys, Obj.Count);
        for i := 0 to Obj.Count - 1 do
          keys[i] := Obj.Names[i];
        for i := 1 to High(keys) do
        begin
          temp := keys[i];
          j := i - 1;
          while (j >= 0) and (CompareStr(keys[j], temp) > 0) do
          begin
            keys[j + 1] := keys[j];
            Dec(j);
          end;
          keys[j + 1] := temp;
        end;
        Result := '{';
        for i := 0 to High(keys) do
        begin
          if i > 0 then Result := Result + ',';
          Item := Obj.Find(keys[i]);
          Result := Result + PraxoCorrelationQuoteJSON(keys[i]) + ':' +
            PraxoCorrelationCanonicalJSON(Item);
        end;
        Result := Result + '}';
      end;
  else
    Result := 'null';
  end;
end;

procedure PraxoCorrelationAddString(Obj: TJSONObject; const Name, Value: UTF8String);
begin
  Obj.Add(Name, TJSONString.Create(Value));
end;

procedure PraxoCorrelationAddBool(Obj: TJSONObject; const Name: UTF8String; Value: Boolean);
begin
  Obj.Add(Name, TJSONBoolean.Create(Value));
end;

end.
