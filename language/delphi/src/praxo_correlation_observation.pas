unit praxo_correlation_observation;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types;

function PraxoCorrelationParseTraceParent(Value: TJSONData): TJSONObject;
function PraxoCorrelationFormatTraceParent(TraceId, SpanId, Flags: TJSONData): UTF8String;
function PraxoCorrelationValidateTraceState(Value: TJSONData): TJSONArray;
function PraxoCorrelationEncodeObservation(TraceId, SpanId, Flags, TraceState,
  TraceParent: TJSONData): TJSONObject;
function PraxoCorrelationDecodeObservation(Headers: TJSONData): TJSONObject;

implementation

function ZeroHex(const Value: UTF8String): Boolean;
var
  i: Integer;
begin
  if Value = '' then Exit(False);
  for i := 1 to Length(Value) do
    if Value[i] <> '0' then
      Exit(False);
  Result := True;
end;

function ParseTraceParentText(const Text: UTF8String): TJSONObject;
var
  TraceId, SpanId, Flags: UTF8String;
  FlagValue: Integer;
begin
  if (PraxoCorrelationCodepointCount(Text) > 55) then
    PraxoCorrelationRaiseInvalid('traceparent must be a string of at most 55 characters');
  if not PraxoCorrelationMatches(Text, '^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$') then
    PraxoCorrelationRaiseInvalid('traceparent must be strict lowercase version 00');
  TraceId := Copy(Text, 4, 32);
  SpanId := Copy(Text, 37, 16);
  Flags := Copy(Text, 54, 2);
  if ZeroHex(TraceId) then
    PraxoCorrelationRaiseInvalid('traceparent trace-id must not be all zero');
  if ZeroHex(SpanId) then
    PraxoCorrelationRaiseInvalid('traceparent parent-id must not be all zero');
  FlagValue := StrToInt('$' + Flags);
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'version', '00');
  PraxoCorrelationAddString(Result, 'traceId', TraceId);
  PraxoCorrelationAddString(Result, 'spanId', SpanId);
  PraxoCorrelationAddString(Result, 'flags', Flags);
  PraxoCorrelationAddBool(Result, 'sampled', (FlagValue and 1) = 1);
end;

function PraxoCorrelationParseTraceParent(Value: TJSONData): TJSONObject;
var
  Text: UTF8String;
begin
  if (Value = nil) or (Value.JSONType <> jtString) then
    PraxoCorrelationRaiseInvalid('traceparent must be a string of at most 55 characters');
  Text := TJSONString(Value).AsString;
  Result := ParseTraceParentText(Text);
end;

function FormatTraceParentData(TraceId, SpanId, Flags: TJSONData): UTF8String;
var
  TraceText, SpanText, FlagText: UTF8String;
  Parsed: TJSONObject;
begin
  if (TraceId <> nil) and (TraceId.JSONType = jtString) then
    TraceText := TJSONString(TraceId).AsString
  else
    PraxoCorrelationRaiseInvalid('trace-id must be 32 lowercase hex characters');
  if (SpanId <> nil) and (SpanId.JSONType = jtString) then
    SpanText := TJSONString(SpanId).AsString
  else
    PraxoCorrelationRaiseInvalid('span-id must be 16 lowercase hex characters');
  if (Flags <> nil) and (Flags.JSONType = jtString) then
    FlagText := TJSONString(Flags).AsString
  else
    PraxoCorrelationRaiseInvalid('trace flags must be 2 lowercase hex characters');
  if not PraxoCorrelationMatches(TraceText, '^[0-9a-f]{32}$') or
    ZeroHex(TraceText) then
    PraxoCorrelationRaiseInvalid('trace-id must be 32 lowercase hex characters');
  if not PraxoCorrelationMatches(SpanText, '^[0-9a-f]{16}$') or
    ZeroHex(SpanText) then
    PraxoCorrelationRaiseInvalid('span-id must be 16 lowercase hex characters');
  if not PraxoCorrelationMatches(FlagText, '^[0-9a-f]{2}$') then
    PraxoCorrelationRaiseInvalid('trace flags must be 2 lowercase hex characters');
  Result := '00-' + TraceText + '-' + SpanText + '-' + FlagText;
  Parsed := ParseTraceParentText(Result);
  Parsed.Free;
end;

function PraxoCorrelationFormatTraceParent(TraceId, SpanId,
  Flags: TJSONData): UTF8String;
var
  FlagData: TJSONData;
  OwnFlagData: Boolean;
begin
  OwnFlagData := False;
  if Flags = nil then
  begin
    FlagData := TJSONString.Create('01');
    OwnFlagData := True;
  end
  else
    FlagData := Flags;
  try
    Result := FormatTraceParentData(TraceId, SpanId, FlagData);
  finally
    if OwnFlagData then
      FlagData.Free;
  end;
end;

function ValidTraceStateKey(const Key: UTF8String): Boolean;
begin
  Result := PraxoCorrelationMatches(Key,
    '^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$');
end;

function ValidTraceStateValue(const Value: UTF8String): Boolean;
var
  i: Integer;
  b: Byte;
begin
  if (Value = '') or (Value[1] = ' ') or (Value[Length(Value)] = ' ') then
    Exit(False);
  for i := 1 to Length(Value) do
  begin
    b := Ord(Value[i]);
    if not (((b >= $20) and (b <= $2B)) or ((b >= $2D) and (b <= $3C)) or
      ((b >= $3E) and (b <= $7E))) then
      Exit(False);
  end;
  Result := True;
end;

function ParseTraceStateText(const Text: UTF8String): TJSONArray;
var
  Members: array of UTF8String;
  Seen: array of UTF8String;
  i, j, startPos, memberCount: Integer;
  Item, Key, Val: UTF8String;
  EqPos: Integer;
  Found: Boolean;
  MemberObj: TJSONObject;
begin
  if PraxoCorrelationHasControl(Text) then
    PraxoCorrelationRaiseInvalid('tracestate contains control characters');
  if Length(Text) > PraxoCorrelationMaxTraceStateBytes then
    PraxoCorrelationRaiseInvalid('tracestate exceeds byte limit');
  if Trim(Text) = '' then
    PraxoCorrelationRaiseInvalid('tracestate must not be empty when present');
  SetLength(Members, 0);
  startPos := 1;
  for i := 1 to Length(Text) do
    if Text[i] = ',' then
    begin
      SetLength(Members, Length(Members) + 1);
      Members[High(Members)] := Copy(Text, startPos, i - startPos);
      startPos := i + 1;
    end;
  SetLength(Members, Length(Members) + 1);
  Members[High(Members)] := Copy(Text, startPos, Length(Text) - startPos + 1);
  if Length(Members) > PraxoCorrelationMaxTraceStateMembers then
    PraxoCorrelationRaiseInvalid('tracestate exceeds member limit');
  Result := TJSONArray.Create;
  try
    SetLength(Seen, 0);
    for i := 0 to High(Members) do
    begin
      Item := Trim(Members[i]);
      EqPos := Pos('=', Item);
      if EqPos = 0 then
        PraxoCorrelationRaiseInvalid('tracestate member missing ''=''');
      Key := Copy(Item, 1, EqPos - 1);
      Val := Copy(Item, EqPos + 1, Length(Item) - EqPos);
      if not ValidTraceStateKey(Key) then
        PraxoCorrelationRaiseInvalid('tracestate key invalid');
      Found := False;
      for j := 0 to High(Seen) do
        if Seen[j] = Key then
        begin
          Found := True;
          Break;
        end;
      if Found then
        PraxoCorrelationRaiseInvalid('duplicate tracestate key');
      if not ValidTraceStateValue(Val) then
        PraxoCorrelationRaiseInvalid('tracestate value invalid');
      SetLength(Seen, Length(Seen) + 1);
      Seen[High(Seen)] := Key;
      MemberObj := TJSONObject.Create;
      PraxoCorrelationAddString(MemberObj, 'key', Key);
      PraxoCorrelationAddString(MemberObj, 'value', Val);
      Result.Add(MemberObj);
    end;
  except
    Result.Free;
    raise;
  end;
end;

function PraxoCorrelationValidateTraceState(Value: TJSONData): TJSONArray;
var
  Text: UTF8String;
begin
  if (Value = nil) or (Value.JSONType = jtNull) then
    Exit(TJSONArray.Create);
  if Value.JSONType <> jtString then
    PraxoCorrelationRaiseInvalid('tracestate must be a string');
  Text := TJSONString(Value).AsString;
  Result := ParseTraceStateText(Text);
end;

function PraxoCorrelationEncodeObservation(TraceId, SpanId, Flags, TraceState,
  TraceParent: TJSONData): TJSONObject;
var
  HeaderText: UTF8String;
  TraceData, SpanData, FlagData: TJSONData;
  OwnTrace, OwnSpan, OwnFlag: Boolean;
  Parsed: TJSONObject;
  StateArray: TJSONArray;
  i: Integer;
  Member: TJSONObject;
  StateText: UTF8String;
begin
  OwnTrace := False;
  OwnSpan := False;
  OwnFlag := False;
  TraceData := nil;
  SpanData := nil;
  FlagData := nil;
  if (TraceId <> nil) and (TraceId.JSONType <> jtNull) then
  begin
    TraceData := TraceId;
    OwnTrace := False;
  end;
  if (SpanId <> nil) and (SpanId.JSONType <> jtNull) then
  begin
    SpanData := SpanId;
    OwnSpan := False;
  end;
  if Flags = nil then
  begin
    FlagData := TJSONString.Create('01');
    OwnFlag := True;
  end
  else
    FlagData := Flags;
  try
    if (TraceParent <> nil) and (TraceParent.JSONType <> jtNull) then
    begin
      if (TraceData <> nil) or (SpanData <> nil) then
        PraxoCorrelationRaiseInvalid('provide traceparent or trace_id/span_id, not both');
      Parsed := PraxoCorrelationParseTraceParent(TraceParent);
      try
        TraceData := TJSONString.Create(TJSONString(
          PraxoCorrelationField(Parsed, 'traceId')).AsString);
        OwnTrace := True;
        SpanData := TJSONString.Create(TJSONString(
          PraxoCorrelationField(Parsed, 'spanId')).AsString);
        OwnSpan := True;
        if OwnFlag then
        begin
          FlagData.Free;
          OwnFlag := False;
        end;
        FlagData := TJSONString.Create(TJSONString(
          PraxoCorrelationField(Parsed, 'flags')).AsString);
        OwnFlag := True;
        HeaderText := FormatTraceParentData(TraceData, SpanData, FlagData);
      finally
        Parsed.Free;
      end;
    end
    else
      HeaderText := FormatTraceParentData(TraceData, SpanData, FlagData);
    Result := TJSONObject.Create;
    try
      PraxoCorrelationAddString(Result, 'traceparent', HeaderText);
      if (TraceState <> nil) and (TraceState.JSONType <> jtNull) then
      begin
        StateArray := PraxoCorrelationValidateTraceState(TraceState);
        try
          if StateArray.Count > 0 then
          begin
            StateText := '';
            for i := 0 to StateArray.Count - 1 do
            begin
              Member := TJSONObject(StateArray.Items[i]);
              if i > 0 then StateText := StateText + ',';
              StateText := StateText +
                TJSONString(PraxoCorrelationField(Member, 'key')).AsString +
                '=' +
                TJSONString(PraxoCorrelationField(Member, 'value')).AsString;
            end;
            PraxoCorrelationAddString(Result, 'tracestate', StateText);
          end;
        finally
          StateArray.Free;
        end;
      end;
    except
      Result.Free;
      raise;
    end;
  finally
    if OwnTrace and (TraceData <> nil) then TraceData.Free;
    if OwnSpan and (SpanData <> nil) then SpanData.Free;
    if OwnFlag and (FlagData <> nil) then FlagData.Free;
  end;
end;

function PraxoCorrelationDecodeObservation(Headers: TJSONData): TJSONObject;
var
  Obj: TJSONObject;
  i, j: Integer;
  Value: TJSONData;
  Key, Val, LowerKey, RawState: UTF8String;
  Keys, Values: array of UTF8String;
  Found: Boolean;
  RawTrace: UTF8String;
  Parsed: TJSONObject;
  TraceId, SpanId, Flags: UTF8String;
  Sampled: Boolean;
  TempArr: TJSONArray;
begin
  if not PraxoCorrelationTryObject(Headers, Obj) then
    PraxoCorrelationRaiseInvalid('headers must be an object');
  SetLength(Keys, 0);
  SetLength(Values, 0);
  for i := 0 to Obj.Count - 1 do
  begin
    Value := Obj.Items[i];
    if Value.JSONType <> jtString then
      PraxoCorrelationRaiseInvalid('header names and values must be strings');
    Key := Obj.Names[i];
    Val := TJSONString(Value).AsString;
    if PraxoCorrelationHasControl(Val) then
      PraxoCorrelationRaiseInvalid('header value contains control characters');
    LowerKey := LowerCase(Key);
    Found := False;
    for j := 0 to High(Keys) do
      if Keys[j] = LowerKey then
      begin
        Values[j] := Val;
        Found := True;
        Break;
      end;
    if not Found then
    begin
      SetLength(Keys, Length(Keys) + 1);
      SetLength(Values, Length(Values) + 1);
      Keys[High(Keys)] := LowerKey;
      Values[High(Values)] := Val;
    end;
  end;
  RawTrace := '';
  Found := False;
  for j := 0 to High(Keys) do
    if Keys[j] = 'traceparent' then
    begin
      RawTrace := Values[j];
      Found := True;
      Break;
    end;
  if not Found then
    PraxoCorrelationRaiseInvalid('traceparent header is required');
  Parsed := ParseTraceParentText(RawTrace);
  try
    TraceId := TJSONString(PraxoCorrelationField(Parsed, 'traceId')).AsString;
    SpanId := TJSONString(PraxoCorrelationField(Parsed, 'spanId')).AsString;
    Flags := TJSONString(PraxoCorrelationField(Parsed, 'flags')).AsString;
    Sampled := TJSONBoolean(PraxoCorrelationField(Parsed, 'sampled')).AsBoolean;
  finally
    Parsed.Free;
  end;
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'traceId', TraceId);
  PraxoCorrelationAddString(Result, 'spanId', SpanId);
  PraxoCorrelationAddString(Result, 'flags', Flags);
  PraxoCorrelationAddBool(Result, 'sampled', Sampled);
  RawState := '';
  Found := False;
  for j := 0 to High(Keys) do
    if Keys[j] = 'tracestate' then
    begin
      RawState := Values[j];
      Found := True;
      Break;
    end;
  if Found then
  begin
    TempArr := ParseTraceStateText(RawState);
    try
      RawState := '';
      for j := 0 to TempArr.Count - 1 do
      begin
        if j > 0 then RawState := RawState + ',';
        RawState := RawState +
          TJSONString(PraxoCorrelationField(TJSONObject(TempArr.Items[j]), 'key')).AsString +
          '=' +
          TJSONString(PraxoCorrelationField(TJSONObject(TempArr.Items[j]), 'value')).AsString;
      end;
      if RawState <> '' then
        PraxoCorrelationAddString(Result, 'tracestate', RawState)
      else
        Result.Add('tracestate', TJSONNull.Create);
    finally
      TempArr.Free;
    end;
  end
  else
    Result.Add('tracestate', TJSONNull.Create);
end;

end.
