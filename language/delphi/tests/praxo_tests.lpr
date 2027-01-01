program praxo_tests;
{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils, Classes, Math, fpjson, praxo;

var
  SpecRoot: UTF8String;

function ReadTextFile(const Path: UTF8String): UTF8String;
var
  stream: TFileStream;
begin
  stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, stream.Size);
    if stream.Size > 0 then
      stream.ReadBuffer(Result[1], stream.Size);
  finally
    stream.Free;
  end;
end;

function LastField(ObjectValue: TJSONObject; const Name: UTF8String): TJSONData;
var
  i: Integer;
begin
  Result := nil;
  for i := 0 to ObjectValue.Count - 1 do
    if ObjectValue.Names[i] = Name then
      Result := ObjectValue.Items[i];
end;

function StringField(ObjectValue: TJSONObject; const Name: UTF8String): UTF8String;
var
  data: TJSONData;
begin
  data := LastField(ObjectValue, Name);
  if (data = nil) or (data.JSONType <> jtString) then
    raise Exception.Create('missing string field ' + Name);
  Result := TJSONString(data).AsString;
end;

function BoolField(ObjectValue: TJSONObject; const Name: UTF8String): Boolean;
var
  data: TJSONData;
begin
  data := LastField(ObjectValue, Name);
  if (data = nil) or (data.JSONType <> jtBoolean) then
    raise Exception.Create('missing boolean field ' + Name);
  Result := data.AsBoolean;
end;

procedure Check(Condition: Boolean; const MessageText: UTF8String);
begin
  if not Condition then
    raise Exception.Create(MessageText);
end;

function UTF8Bytes(const Values: array of Byte): UTF8String;
var
  i: Integer;
begin
  SetLength(Result, Length(Values));
  for i := 0 to High(Values) do
    Result[i + 1] := Chr(Values[i]);
end;

function JSONQuote(const Value: UTF8String): UTF8String;
var
  i: Integer;
  b: Byte;
begin
  Result := '"';
  for i := 1 to Length(Value) do
  begin
    b := Ord(Value[i]);
    case b of
      Ord('"'): Result := Result + '\"';
      Ord('\'): Result := Result + '\\';
      8: Result := Result + '\b';
      9: Result := Result + '\t';
      10: Result := Result + '\n';
      12: Result := Result + '\f';
      13: Result := Result + '\r';
    else
      if b < 32 then
        Result := Result + '\u' + IntToHex(b, 4)
      else
        Result := Result + Value[i];
    end;
  end;
  Result := Result + '"';
end;

procedure CheckPattern(const Pattern, Value: UTF8String; Expected: Boolean);
var
  schemaNode, dataNode: TJSONData;
  paths: TPraxoStringArray;
begin
  schemaNode := PraxoParseJSON('{"type":"string","pattern":' +
    JSONQuote(Pattern) + '}');
  dataNode := PraxoParseJSON(JSONQuote(Value));
  try
    paths := PraxoValidateSchema(schemaNode, dataNode);
    Check((Length(paths) = 0) = Expected,
      'pattern match expectation: ' + Pattern + ' value ' + Value);
  finally
    schemaNode.Free;
    dataNode.Free;
  end;
end;

procedure CheckInvalidPattern(const Pattern: UTF8String);
var
  schemaNode, dataNode: TJSONData;
  paths: TPraxoStringArray;
  rejected: Boolean;
begin
  schemaNode := PraxoParseJSON('{"type":"string","pattern":' +
    JSONQuote(Pattern) + '}');
  dataNode := PraxoParseJSON('"aaaa"');
  rejected := False;
  try
    try
      paths := PraxoValidateSchema(schemaNode, dataNode);
    except
      on E: EPraxoSchema do
        rejected := True;
    end;
  finally
    schemaNode.Free;
    dataNode.Free;
  end;
  Check(rejected, 'invalid pattern accepted: ' + Pattern);
end;

procedure CheckInvalidShape(const Raw: UTF8String);
var
  schemaNode, dataNode: TJSONData;
  paths: TPraxoStringArray;
  rejected: Boolean;
begin
  schemaNode := PraxoParseJSON(Raw);
  dataNode := PraxoParseJSON('null');
  rejected := False;
  try
    try
      paths := PraxoValidateSchema(schemaNode, dataNode);
    except
      on E: EPraxoSchema do
        rejected := True;
    end;
  finally
    schemaNode.Free;
    dataNode.Free;
  end;
  Check(rejected, 'invalid schema accepted: ' + Raw);
end;

procedure CheckPaths(const Actual: TPraxoStringArray; Expected: TJSONArray; const MessageText: UTF8String);
var
  i, j: Integer;
  found: Boolean;
begin
  Check(Length(Actual) = Expected.Count, MessageText + ': path count');
  for i := 0 to Expected.Count - 1 do
  begin
    found := False;
    for j := 0 to High(Actual) do
      if Actual[j] = TJSONString(Expected.Items[i]).AsString then
        found := True;
    Check(found, MessageText + ': path ' + TJSONString(Expected.Items[i]).AsString);
  end;
end;

procedure TestJSON;
var
  node: TJSONData;
begin
  node := PraxoParseJSON('{"a":[true,false,null,{"b":"x"}],"n":1.5}');
  try
    Check(node.JSONType = jtObject, 'object');
    Check(PraxoEncodeJSON(node) <> '', 'encode');
  finally
    node.Free;
  end;
  try
    PraxoParseJSON(''); Check(False, 'empty accepted');
  except
    on E: EPraxoJSON do ;
  end;
  try
    PraxoParseJSON('{} {}'); Check(False, 'trailing accepted');
  except
    on E: EPraxoJSON do ;
  end;
  try
    PraxoParseJSON(StringOfChar('[', 66) + '0' + StringOfChar(']', 66));
    Check(False, 'depth accepted');
  except
    on E: EPraxoJSON do ;
  end;
  try
    PraxoParseJSON(StringOfChar(' ', 1048577)); Check(False, 'capacity accepted');
  except
    on E: EPraxoJSON do ;
  end;
{$IFDEF WINDOWS}
  node := PraxoParseJSON('"\u00e9\ud83d\ude00"');
  try
    Check(PraxoJSONEqual(PraxoParseJSON(PraxoEncodeJSON(node)), node), 'unicode roundtrip');
  finally
    node.Free;
  end;
{$ENDIF}
  Writeln('test_json passed');
end;

procedure TestToolCall;
var
  document, input, expect, vectors, vector: TJSONObject;
  arrayValue: TJSONArray;
  data: TJSONData;
  call: TPraxoCall;
  i: Integer;
  content, operation: UTF8String;
begin
  data := PraxoParseJSON(ReadTextFile(SpecRoot + '/vectors/toolcall.json'));
  try
    vectors := TJSONObject(data);
    arrayValue := TJSONArray(LastField(vectors, 'vectors'));
    Check(arrayValue.Count > 0, 'toolcall vectors');
    for i := 0 to arrayValue.Count - 1 do
    begin
      vector := TJSONObject(arrayValue.Items[i]);
      input := TJSONObject(LastField(vector, 'input'));
      expect := TJSONObject(LastField(vector, 'expect'));
      content := StringField(input, 'content');
      operation := StringField(input, 'operation');
      if operation = 'strip' then
        Check(PraxoStripToolCallMarkup(content) = StringField(expect, 'text'), 'strip vector')
      else
      begin
        if LastField(expect, 'nil') <> nil then
          Check(not PraxoParseToolCall(content, call), 'expected no call')
        else
        begin
          Check(PraxoParseToolCall(content, call), 'expected call');
          Check(call.Name = StringField(expect, 'name'), 'call name');
          Check(PraxoJSONEqual(call.Input, LastField(expect, 'input')), 'call input');
        end;
      end;
    end;
  finally
    data.Free;
  end;
  Check(PraxoParseToolCall('<a.one>{}</a.one><b.two>{bad}</b.two>', call) = False, 'invalid final block');
  Check(PraxoParseToolCall('{"name":"x","input":{},"risk":42}', call) = False, 'typed metadata');
  Check(PraxoStripToolCallMarkup('x.y {}') = 'x.y {}', 'strip preserves plain');
  Check(not PraxoParseToolCall('echo {}', call), 'plain needs dotted name');
  Check(PraxoStripToolCallMarkup('a<tool_call name="x">unfinished') = 'a', 'unfinished block');
  Writeln('test_toolcall passed');
end;

procedure TestSchema;
var
  document, vector, input, expect: TJSONObject;
  data, schemaNode, expectedData: TJSONData;
  arrayValue: TJSONArray;
  paths: TPraxoStringArray;
  valid: Boolean;
  i: Integer;
begin
  data := PraxoParseJSON(ReadTextFile(SpecRoot + '/vectors/jsonschema.json'));
  try
    arrayValue := TJSONArray(LastField(TJSONObject(data), 'vectors'));
    for i := 0 to arrayValue.Count - 1 do
    begin
      vector := TJSONObject(arrayValue.Items[i]);
      input := TJSONObject(LastField(vector, 'input'));
      expect := TJSONObject(LastField(vector, 'expect'));
      try
        paths := PraxoValidateSchema(LastField(input, 'schema'), LastField(input, 'data'));
      except
        on E: EPraxoSchema do
        begin
          Writeln('schema vector ', i, ': ', PraxoEncodeJSON(LastField(input, 'schema')));
          raise;
        end;
      end;
      valid := BoolField(expect, 'valid');
      Check((Length(paths) = 0) = valid, 'schema validity ' + IntToStr(i));
      if not valid then
        CheckPaths(paths, TJSONArray(LastField(expect, 'errorPaths')), 'schema vector ' + IntToStr(i));
    end;
  finally
    data.Free;
  end;
  schemaNode := PraxoParseJSON('{"enum":["a",null,{"x":1},[1]]}');
  try
    expectedData := PraxoParseJSON('"a"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'untyped enum string');
    finally
      expectedData.Free;
    end;
    expectedData := PraxoParseJSON('null');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'untyped enum null');
    finally
      expectedData.Free;
    end;
    expectedData := PraxoParseJSON('{"x":1.0}');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'untyped enum object');
    finally
      expectedData.Free;
    end;
    expectedData := PraxoParseJSON('[1.0]');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'untyped enum array');
    finally
      expectedData.Free;
    end;
    expectedData := PraxoParseJSON('"b"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 1, 'untyped enum reject');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"enum":[]}');
  try
    expectedData := PraxoParseJSON('"b"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'empty enum');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"type":"number","enum":[1]}');
  try
    expectedData := PraxoParseJSON('1.0');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'numeric enum');
    finally
      expectedData.Free;
    end;
    expectedData := PraxoParseJSON('true');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 1, 'bool enum reject');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"type":"object","enum":[{"x":1}]}');
  try
    expectedData := PraxoParseJSON('{"x":1.0}');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0, 'object enum');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"type":"null"}');
  try
    expectedData := PraxoParseJSON('null');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 1, 'unknown type rejects null');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"type":"string","pattern":"^a+$"}');
  try
    expectedData := PraxoParseJSON('"a\n"');
    try
      paths := PraxoValidateSchema(schemaNode, expectedData);
      Check(Length(paths) = 1, 'pattern newline');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"type":"string","pattern":"^(a|b)+$"}');
  try
    expectedData := PraxoParseJSON('"abab"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 0,
        'alternation pattern');
    finally
      expectedData.Free;
    end;
    expectedData := PraxoParseJSON('"abc"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, expectedData)) = 1,
        'alternation pattern reject');
    finally
      expectedData.Free;
    end;
  finally
    schemaNode.Free;
  end;
  try
    schemaNode := PraxoParseJSON('{"pattern":"("}');
    expectedData := PraxoParseJSON('"a"');
    try
      PraxoValidateSchema(schemaNode, expectedData);
      Check(False, 'invalid pattern accepted');
    except
      on E: EPraxoSchema do ;
    end;
    schemaNode.Free;
    expectedData.Free;
  except
    ;
  end;
  Writeln('test_schema passed');
end;

procedure TestPortablePattern;
const
  PathologicalPatterns: array[0..8] of UTF8String = (
    '(a+)+$',
    '(a*)*',
    '(a|a)+$',
    '(a|aa)+$',
    '(a?)+',
    '(\w+|\d+)+$',
    'a+a+a+a+b',
    '(a{2,3})+',
    '(a|b?)+'
  );
  UnsupportedPatterns: array[0..48] of UTF8String = (
    'a(?=b)',
    '(?!a)',
    '(?<=a)b',
    '(?<!a)b',
    '(a)\1',
    '(?i)a',
    '(?P<name>a)',
    '(?<name>a)',
    '[[:alpha:]]',
    'a++',
    'a*+',
    'a?+',
    'a{1,2}+',
    '\q',
    '\p{L}',
    '\P{L}',
    '\A',
    'a\z',
    '\v',
    '\a',
    '\1',
    '\x{41}',
    '\x4',
    '\xZZ',
    'a{1001}',
    'a{0,1001}',
    'a{2',
    'a{3,2}',
    'a{,2}',
    'a{}',
    'a**',
    '(?:a',
    'a)',
    '[abc',
    '[]',
    '[^]',
    '[z-a]',
    '[\d-a]',
    '[a-\d]',
    '(a|',
    '\',
    '[\D]',
    '[\W]',
    '[\S]',
    '[\b]',
    '?a',
    '*a',
    '{1}a',
    '^*'
  );
var
  pattern: UTF8String;
  EAcute, ChineseNi, GreekAlpha, GreekBeta, GreekOmega: UTF8String;
  Emoji, ArabicThree, Nbsp: UTF8String;
  i: Integer;
begin
  EAcute := UTF8Bytes([$C3, $A9]);
  ChineseNi := UTF8Bytes([$E4, $BD, $A0]);
  GreekAlpha := UTF8Bytes([$CE, $B1]);
  GreekBeta := UTF8Bytes([$CE, $B2]);
  GreekOmega := UTF8Bytes([$CF, $89]);
  Emoji := UTF8Bytes([$F0, $9F, $98, $80]);
  ArabicThree := UTF8Bytes([$D9, $A3]);
  Nbsp := UTF8Bytes([$C2, $A0]);
  CheckPattern('^a+$', 'aaa', True);
  CheckPattern('^a+$', 'b', False);
  CheckPattern('^a+$', 'aaa' + #10, False);
  CheckPattern('^a$', 'a', True);
  CheckPattern('^a$', 'a' + #10, False);
  CheckPattern('a$', 'ba', True);
  CheckPattern('a$', 'a' + #10, False);
  CheckPattern('^a', 'ab', True);
  CheckPattern('^a', 'ba', False);
  CheckPattern('a', 'ba', True);

  CheckPattern('^.$', Emoji, True);
  CheckPattern('^.$', #10, False);
  CheckPattern('^..$', EAcute + ChineseNi, True);
  CheckPattern('^..$', Emoji, False);

  CheckPattern('^\d+$', '123', True);
  CheckPattern('^\d+$', ArabicThree, False);
  CheckPattern('^\w+$', 'abc_1', True);
  CheckPattern('^\w+$', 'caf' + EAcute, False);
  CheckPattern('^\W+$', EAcute + ChineseNi, True);
  CheckPattern('^\W+$', 'a', False);
  CheckPattern('^\s+$', ' ' + #9#10#12#13, True);
  CheckPattern('^\s+$', Nbsp, False);
  CheckPattern('^\bfoo\b$', 'foo', True);
  CheckPattern('^\bfoo\b$', EAcute + 'foo', False);
  CheckPattern('\Boo\B', 'foobar', True);
  CheckPattern('\Boo\B', 'oo', False);

  CheckPattern('^' + EAcute + '$', EAcute, True);
  CheckPattern('^' + EAcute + '$', 'e', False);
  CheckPattern('^[' + EAcute + ']$', EAcute, True);
  CheckPattern('^[' + GreekAlpha + '-' + GreekOmega + ']$', GreekBeta, True);
  CheckPattern('^[' + GreekAlpha + '-' + GreekOmega + ']$', 'b', False);
  CheckPattern('^[^a]$', EAcute, True);
  CheckPattern('^[^a]$', 'a', False);
  CheckPattern('^\x41$', 'A', True);
  CheckPattern('^a\.b$', 'a.b', True);
  CheckPattern('^a\.b$', 'axb', False);
  CheckPattern('^a\nb$', 'a' + #10 + 'b', True);
  CheckPattern('^[\d]+$', '123', True);
  CheckPattern('^[\w]+$', 'abc_1', True);
  CheckPattern('^[\s]+$', ' ' + #9, True);
  CheckPattern('^[^\s]+$', 'abc', True);
  CheckPattern('^[^\s]+$', ' ', False);
  CheckPattern('^[\x41-\x5a]+$', 'ABC', True);

  CheckPattern('^a+?$', 'aaa', True);
  CheckPattern('^a{2,3}?$', 'aa', True);
  CheckPattern('^a{2,3}?$', 'aaaa', False);
  CheckPattern('^a{2,}$', 'aaaa', True);
  CheckPattern('^a{0}$', '', True);
  CheckPattern('^a{1,1000}$', StringOfChar('a', 1000), True);
  CheckPattern('^a{1,1000}$', StringOfChar('a', 1001), False);
  CheckPattern('^a+a+a+b$', 'aaab', True);
  pattern := '^';
  for i := 1 to 31 do
    pattern := pattern + '(';
  pattern := pattern + 'a';
  for i := 1 to 31 do
    pattern := pattern + ')';
  pattern := pattern + '$';
  CheckPattern(pattern, 'a', True);

  CheckPattern('^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$',
    'com.example.echo.v1', True);
  CheckPattern('^[0-9]+\.[0-9]+\.[0-9]+$', '1.2.3', True);
  CheckPattern('^[A-Za-z_][A-Za-z0-9_]*$', 'API_KEY_1', True);
  CheckPattern('^[a-z0-9][a-z0-9.-]*$', 'example.com', True);
  CheckPattern('^https?://', 'https://example.com', True);
  CheckPattern('^(foo|bar)+$', 'foobar', True);
  CheckPattern('^(ab+c)+$', 'abbcabc', True);
  CheckPattern('^[a-z]+([0-9]+)?$', 'abc123', True);
  CheckPattern('^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
    'a.b+tag@example.com', True);
  CheckPattern('^\d{4}-\d{2}-\d{2}$', '2026-12-18', True);
  CheckPattern('^(?:ab)+$', 'abab', True);
  CheckPattern('^(a|b)+$', 'abab', True);
  CheckPattern('^(a|b)+$', 'abc', False);

  for i := Low(PathologicalPatterns) to High(PathologicalPatterns) do
    CheckInvalidPattern(PathologicalPatterns[i]);
  CheckInvalidPattern(StringOfChar('(', 32) + 'a' + StringOfChar(')', 32));
  CheckInvalidPattern(StringOfChar('(', 40) + 'a' + StringOfChar(')', 40));
  for i := Low(UnsupportedPatterns) to High(UnsupportedPatterns) do
    CheckInvalidPattern(UnsupportedPatterns[i]);
  Writeln('test_portable_pattern passed');
end;

procedure TestSchemaShapeEdges;
var
  schemaNode, dataNode: TJSONData;
  paths: TPraxoStringArray;
const
  InvalidShapes: array[0..11] of UTF8String = (
    '[]',
    '{"type":42}',
    '{"required":true}',
    '{"properties":[]}',
    '{"items":false}',
    '{"minimum":"x"}',
    '{"minimum":true}',
    '{"maxLength":"x"}',
    '{"minLength":1.5}',
    '{"enum":{}}',
    '{"pattern":42}',
    '{"properties":{"absent":{"type":42}}}'
  );
var
  i: Integer;
begin
  for i := Low(InvalidShapes) to High(InvalidShapes) do
    CheckInvalidShape(InvalidShapes[i]);
  schemaNode := PraxoParseJSON('{"type":"number","maximum":0}');
  dataNode := PraxoParseJSON('5');
  try
    paths := PraxoValidateSchema(schemaNode, dataNode);
    Check(Length(paths) = 0, 'maximum zero unset');
  finally
    schemaNode.Free;
    dataNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"enum":["a"]}');
  try
    dataNode := PraxoParseJSON('"a"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, dataNode)) = 0, 'bare enum match');
    finally
      dataNode.Free;
    end;
    dataNode := PraxoParseJSON('"b"');
    try
      Check(Length(PraxoValidateSchema(schemaNode, dataNode)) = 1, 'bare enum reject');
    finally
      dataNode.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON('{"enum":[1]}');
  try
    dataNode := PraxoParseJSON('1.0');
    try
      Check(Length(PraxoValidateSchema(schemaNode, dataNode)) = 0,
        'numeric enum equality');
    finally
      dataNode.Free;
    end;
    dataNode := PraxoParseJSON('true');
    try
      Check(Length(PraxoValidateSchema(schemaNode, dataNode)) = 1,
        'numeric enum boolean distinct');
    finally
      dataNode.Free;
    end;
  finally
    schemaNode.Free;
  end;
  schemaNode := PraxoParseJSON(
    '{"type":"string","minLength":2,"maxLength":2}');
  try
    dataNode := PraxoParseJSON(JSONQuote(
      UTF8Bytes([$E4, $BD, $A0, $E5, $A5, $BD])));
    try
      Check(Length(PraxoValidateSchema(schemaNode, dataNode)) = 0,
        'unicode length two');
    finally
      dataNode.Free;
    end;
    dataNode := PraxoParseJSON(JSONQuote(
      UTF8Bytes([$F0, $9F, $98, $80])));
    try
      Check(Length(PraxoValidateSchema(schemaNode, dataNode)) = 1,
        'unicode length emoji one');
    finally
      dataNode.Free;
    end;
  finally
    schemaNode.Free;
  end;
  Writeln('test_schema_shape_edges passed');
end;

procedure TestManifest;
var
  document, vector, input, expect: TJSONObject;
  data, manifestData: TJSONData;
  arrayValue: TJSONArray;
  manifest: TJSONObject;
  raw: UTF8String;
  valid: Boolean;
  i: Integer;
begin
  data := PraxoParseJSON(ReadTextFile(SpecRoot + '/vectors/plugin.json'));
  try
    arrayValue := TJSONArray(LastField(TJSONObject(data), 'vectors'));
    for i := 0 to arrayValue.Count - 1 do
    begin
      vector := TJSONObject(arrayValue.Items[i]);
      input := TJSONObject(LastField(vector, 'input'));
      expect := TJSONObject(LastField(vector, 'expect'));
      if LastField(input, 'raw') <> nil then
        raw := StringField(input, 'raw')
      else
        raw := PraxoEncodeJSON(LastField(input, 'manifest'));
      valid := PraxoValidateManifest(raw, manifest);
      Check(valid = BoolField(expect, 'valid'), 'manifest validity ' + IntToStr(i));
      if valid then
      begin
        if LastField(expect, 'id') <> nil then
          Check(manifest.Find('id').AsString = StringField(expect, 'id'), 'manifest id');
        if LastField(expect, 'kind') <> nil then
          Check(manifest.Find('kind').AsString = StringField(expect, 'kind'), 'manifest kind');
        manifest.Free;
      end;
    end;
  finally
    data.Free;
  end;
  Check(not PraxoValidateManifest('{} {}', manifest), 'trailing manifest');
  Check(not PraxoValidateManifest('', manifest), 'empty manifest');
  Writeln('test_manifest passed');
end;

begin
  if ParamCount >= 1 then
    SpecRoot := ParamStr(1)
  else
    SpecRoot := '../../spec';
  TestJSON;
  TestToolCall;
  TestSchema;
  TestPortablePattern;
  TestSchemaShapeEdges;
  TestManifest;
  Writeln('All declared Delphi wire vector groups passed');
end.
