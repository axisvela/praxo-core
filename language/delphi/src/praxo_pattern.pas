unit praxo_pattern;
{$mode objfpc}{$H+}

interface

function PraxoPortablePatternValidate(const Pattern: UTF8String;
  out ErrorText: UTF8String): Boolean;
function PraxoPortablePatternMatches(const Pattern, Value: UTF8String;
  out ErrorText: UTF8String): Boolean;

implementation

uses
  SysUtils;

const
  PortableMaxRepeat = 1000;
  PortableMaxDepth = 32;
  PortableMaxOverlaps = 3;

type
  EPortablePatternError = class(Exception);

  TCodepointArray = array of Integer;

  TPatternCharSet = record
    Bits: array[0..255] of Boolean;
    NonAscii: Boolean;
  end;

  TPatternRange = record
    Low: Integer;
    High: Integer;
  end;

  TPatternRangeArray = array of TPatternRange;

  TPatternCharMatcher = record
    Negated: Boolean;
    Dot: Boolean;
    Ranges: TPatternRangeArray;
  end;

  TPatternAtomInfo = record
    CharSet: TPatternCharSet;
    First: TPatternCharSet;
    Nullable: Boolean;
    HasVariable: Boolean;
    InnerOverlap: Boolean;
    Ambiguous: Boolean;
    HasActive: Boolean;
    Active: TPatternCharSet;
    OverlapCount: Integer;
    IsGroup: Boolean;
  end;

  TPatternGroupState = record
    First: TPatternCharSet;
    BranchFirst: TPatternCharSet;
    AllChars: TPatternCharSet;
    Nullable: Boolean;
    AnyNullable: Boolean;
    HasAlternation: Boolean;
    Ambiguous: Boolean;
    HasVariable: Boolean;
    InnerOverlap: Boolean;
    Active: TPatternCharSet;
    OverlapCount: Integer;
  end;

  TPatternNodeKind = (pnEmpty, pnChar, pnStartAnchor, pnEndAnchor,
    pnBoundary, pnNotBoundary, pnConcat, pnAlternation, pnRepeat);

  TPatternNode = class;

  TPatternNodeArray = array of TPatternNode;

  TPatternNode = class
  public
    Id: Integer;
    Kind: TPatternNodeKind;
    Matcher: TPatternCharMatcher;
    Children: TPatternNodeArray;
    Child: TPatternNode;
    MinCount: Integer;
    MaxCount: Integer;
  end;

  TPortablePattern = class
  public
    Root: TPatternNode;
    Nodes: TPatternNodeArray;
    destructor Destroy; override;
  end;

  TPatternEscape = record
    NextIndex: Integer;
    CharSet: TPatternCharSet;
    Matcher: TPatternCharMatcher;
    IsSingle: Boolean;
    Single: Integer;
    IsBoundary: Boolean;
    BoundaryNegated: Boolean;
  end;

  TPatternClassResult = record
    NextIndex: Integer;
    CharSet: TPatternCharSet;
    Matcher: TPatternCharMatcher;
  end;

  TPatternFrame = record
    Group: TPatternGroupState;
    Current: TPatternNodeArray;
    Branches: TPatternNodeArray;
  end;

  TPatternParser = class
  private
    FChars: TCodepointArray;
    FLen: Integer;
    FIndex: Integer;
    FStackLen: Integer;
    FNodeCount: Integer;
    FFrames: array[0..PortableMaxDepth - 1] of TPatternFrame;
    FNodes: TPatternNodeArray;
    FLastNode: TPatternNode;
    FLastInfo: TPatternAtomInfo;
    FHasLast: Boolean;
    procedure FlushAtom;
    function NewNode(Kind: TPatternNodeKind): TPatternNode;
    function MakeSequence(const Nodes: TPatternNodeArray): TPatternNode;
    procedure AppendNode(var Arr: TPatternNodeArray; Node: TPatternNode);
    function ParseEscape(StartIndex: Integer; InClass: Boolean): TPatternEscape;
    function ParseClass(StartIndex: Integer): TPatternClassResult;
    function ParseQuantifier(StartIndex: Integer;
      out MinCount, MaxCount: Integer): Integer;
    procedure ConsumeQuantifierSuffix(var NextIndex: Integer);
    procedure PushGroup(Advance: Integer);
    procedure CloseGroup;
  public
    constructor Create(const Pattern: UTF8String);
    destructor Destroy; override;
    function Build: TPortablePattern;
  end;

  TPatternPositionSet = array of Integer;

  TMemoSlot = record
    Key: Int64;
    Positions: TPatternPositionSet;
    Occupied: Boolean;
  end;

  TMemoTable = record
    Slots: array of TMemoSlot;
    Used: Integer;
  end;

  TPatternMatcher = class
  private
    Root: TPatternNode;
    Cps: TCodepointArray;
    Len: Integer;
    Memo: TMemoTable;
    procedure MemoGrow(NewCapacity: Integer);
    procedure MemoPut(Key: Int64; const Positions: TPatternPositionSet);
    function MemoGet(Key: Int64; out Found: Boolean): TPatternPositionSet;
    function MatchNode(Node: TPatternNode; Pos: Integer): TPatternPositionSet;
  public
    constructor Create(ARoot: TPatternNode; const ACps: TCodepointArray);
    function Matches: Boolean;
  end;

procedure PatternFail(const MessageText: UTF8String);
begin
  raise EPortablePatternError.Create(MessageText);
end;

function DecodeUTF8Codepoints(const S: UTF8String;
  out Cps: TCodepointArray): Boolean;
var
  i, n, cp, extra, j, minimum, b: Integer;
begin
  Result := False;
  SetLength(Cps, 0);
  i := 1;
  n := Length(S);
  while i <= n do
  begin
    b := Ord(S[i]);
    if b < 128 then
    begin
      extra := 0;
      cp := b;
      minimum := 0;
    end
    else if (b >= 194) and (b <= 223) then
    begin
      extra := 1;
      cp := b and $1F;
      minimum := 128;
    end
    else if (b >= 224) and (b <= 239) then
    begin
      extra := 2;
      cp := b and $0F;
      minimum := 2048;
    end
    else if (b >= 240) and (b <= 244) then
    begin
      extra := 3;
      cp := b and $07;
      minimum := 65536;
    end
    else
    begin
      SetLength(Cps, 0);
      Exit;
    end;
    if i + extra > n then
    begin
      SetLength(Cps, 0);
      Exit;
    end;
    for j := 1 to extra do
    begin
      if (Ord(S[i + j]) and $C0) <> $80 then
      begin
        SetLength(Cps, 0);
        Exit;
      end;
      cp := (cp shl 6) or (Ord(S[i + j]) and $3F);
    end;
    if (cp < minimum) or (cp > 1114111) or
      ((cp >= 55296) and (cp <= 57343)) then
    begin
      SetLength(Cps, 0);
      Exit;
    end;
    SetLength(Cps, Length(Cps) + 1);
    Cps[High(Cps)] := cp;
    Inc(i, extra + 1);
  end;
  Result := True;
end;

function EmptyCharSet: TPatternCharSet;
begin
  FillChar(Result, SizeOf(Result), 0);
end;

function SingleCharSet(CodePoint: Integer): TPatternCharSet;
begin
  Result := EmptyCharSet;
  if CodePoint < 256 then
    Result.Bits[CodePoint] := True
  else
    Result.NonAscii := True;
end;

function PredicateCharSet(const Chars: UTF8String;
  Negated: Boolean): TPatternCharSet;
var
  i: Integer;
begin
  Result := EmptyCharSet;
  for i := 1 to Length(Chars) do
    Result.Bits[Ord(Chars[i])] := True;
  if Negated then
  begin
    for i := 0 to 255 do
      Result.Bits[i] := not Result.Bits[i];
    Result.NonAscii := True;
  end;
end;

function DotCharSet: TPatternCharSet;
var
  i: Integer;
begin
  Result := EmptyCharSet;
  for i := 0 to 255 do
    Result.Bits[i] := i <> 10;
  Result.NonAscii := True;
end;

procedure UnionCharSet(var Target: TPatternCharSet;
  const Source: TPatternCharSet);
var
  i: Integer;
begin
  for i := 0 to 255 do
    if Source.Bits[i] then
      Target.Bits[i] := True;
  Target.NonAscii := Target.NonAscii or Source.NonAscii;
end;

function OverlapsCharSet(const Left, Right: TPatternCharSet): Boolean;
var
  i: Integer;
begin
  if Left.NonAscii and Right.NonAscii then
    Exit(True);
  for i := 0 to 255 do
    if Left.Bits[i] and Right.Bits[i] then
      Exit(True);
  Result := False;
end;

function IsEmptyCharSet(const CharSet: TPatternCharSet): Boolean;
var
  i: Integer;
begin
  if CharSet.NonAscii then
    Exit(False);
  for i := 0 to 255 do
    if CharSet.Bits[i] then
      Exit(False);
  Result := True;
end;

procedure AddRangeCharSet(var CharSet: TPatternCharSet;
  Low, High: Integer);
var
  code, finishCode: Integer;
begin
  if High < Low then
    PatternFail('invalid character class range');
  if Low < 256 then
  begin
    finishCode := High;
    if finishCode > 255 then
      finishCode := 255;
    for code := Low to finishCode do
      CharSet.Bits[code] := True;
  end;
  if High >= 256 then
    CharSet.NonAscii := True;
end;

function NegateCharSet(const CharSet: TPatternCharSet): TPatternCharSet;
var
  i: Integer;
begin
  Result := CharSet;
  for i := 0 to 255 do
    Result.Bits[i] := not Result.Bits[i];
  Result.NonAscii := True;
end;

function EmptyMatcher: TPatternCharMatcher;
begin
  Result.Negated := False;
  Result.Dot := False;
  Result.Ranges := nil;
end;

function SingleMatcher(CodePoint: Integer): TPatternCharMatcher;
begin
  Result := EmptyMatcher;
  SetLength(Result.Ranges, 1);
  Result.Ranges[0].Low := CodePoint;
  Result.Ranges[0].High := CodePoint;
end;

function DigitMatcher(Negated: Boolean): TPatternCharMatcher;
begin
  Result := EmptyMatcher;
  Result.Negated := Negated;
  SetLength(Result.Ranges, 1);
  Result.Ranges[0].Low := 48;
  Result.Ranges[0].High := 57;
end;

function WordMatcher(Negated: Boolean): TPatternCharMatcher;
begin
  Result := EmptyMatcher;
  Result.Negated := Negated;
  SetLength(Result.Ranges, 4);
  Result.Ranges[0].Low := 48;
  Result.Ranges[0].High := 57;
  Result.Ranges[1].Low := 65;
  Result.Ranges[1].High := 90;
  Result.Ranges[2].Low := 95;
  Result.Ranges[2].High := 95;
  Result.Ranges[3].Low := 97;
  Result.Ranges[3].High := 122;
end;

function SpaceMatcher(Negated: Boolean): TPatternCharMatcher;
begin
  Result := EmptyMatcher;
  Result.Negated := Negated;
  SetLength(Result.Ranges, 5);
  Result.Ranges[0].Low := 32;
  Result.Ranges[0].High := 32;
  Result.Ranges[1].Low := 9;
  Result.Ranges[1].High := 9;
  Result.Ranges[2].Low := 10;
  Result.Ranges[2].High := 10;
  Result.Ranges[3].Low := 12;
  Result.Ranges[3].High := 12;
  Result.Ranges[4].Low := 13;
  Result.Ranges[4].High := 13;
end;

procedure AppendRange(var Ranges: TPatternRangeArray; Low, High: Integer);
var
  n: Integer;
begin
  n := Length(Ranges);
  SetLength(Ranges, n + 1);
  Ranges[n].Low := Low;
  Ranges[n].High := High;
end;

procedure AppendRanges(var Target: TPatternRangeArray;
  const Source: TPatternRangeArray);
var
  i: Integer;
begin
  for i := 0 to High(Source) do
    AppendRange(Target, Source[i].Low, Source[i].High);
end;

function MatcherMatches(const Matcher: TPatternCharMatcher;
  CodePoint: Integer): Boolean;
var
  i: Integer;
  inside: Boolean;
begin
  if Matcher.Dot then
    Exit(CodePoint <> 10);
  inside := False;
  for i := 0 to High(Matcher.Ranges) do
    if (CodePoint >= Matcher.Ranges[i].Low) and
      (CodePoint <= Matcher.Ranges[i].High) then
    begin
      inside := True;
      Break;
    end;
  if Matcher.Negated then
    Result := not inside
  else
    Result := inside;
end;

function NewGroupState: TPatternGroupState;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.First := EmptyCharSet;
  Result.BranchFirst := EmptyCharSet;
  Result.AllChars := EmptyCharSet;
  Result.Active := EmptyCharSet;
  Result.Nullable := True;
end;

function NewAtomInfo(const CharSet: TPatternCharSet): TPatternAtomInfo;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.CharSet := CharSet;
  Result.First := CharSet;
end;

procedure NoteBranchFirst(var State: TPatternGroupState;
  const Chars: TPatternCharSet);
begin
  if State.Nullable then
  begin
    if State.HasAlternation and OverlapsCharSet(State.First, Chars) then
      State.Ambiguous := True;
    UnionCharSet(State.BranchFirst, Chars);
  end;
end;

procedure EndBranch(var State: TPatternGroupState);
begin
  if State.Nullable then
    State.AnyNullable := True;
  UnionCharSet(State.First, State.BranchFirst);
end;

procedure AddUnquantified(var State: TPatternGroupState;
  const Atom: TPatternAtomInfo);
begin
  NoteBranchFirst(State, Atom.First);
  UnionCharSet(State.AllChars, Atom.CharSet);
  State.HasVariable := State.HasVariable or Atom.HasVariable;
  if Atom.HasActive then
  begin
    if (not Atom.Nullable) and
      (not OverlapsCharSet(State.Active, Atom.First)) then
    begin
      State.Active := Atom.Active;
      State.OverlapCount := Atom.OverlapCount;
    end
    else if OverlapsCharSet(State.Active, Atom.Active) then
    begin
      UnionCharSet(State.Active, Atom.Active);
      if Atom.OverlapCount > State.OverlapCount then
        State.OverlapCount := Atom.OverlapCount;
    end
    else if not IsEmptyCharSet(Atom.Active) then
    begin
      State.Active := Atom.Active;
      State.OverlapCount := Atom.OverlapCount;
    end;
    if State.OverlapCount > PortableMaxOverlaps then
      PatternFail('excessive overlapping variable quantifiers');
  end;
  State.Nullable := Atom.Nullable;
end;

procedure AddVariable(var State: TPatternGroupState;
  const Atom: TPatternAtomInfo);
var
  Chars: TPatternCharSet;
begin
  if Atom.IsGroup then
  begin
    if Atom.Nullable then
      PatternFail('quantified group can match empty');
    if Atom.HasVariable and Atom.InnerOverlap then
      PatternFail('nested overlapping variable quantifiers are unsupported');
    if Atom.Ambiguous then
      PatternFail('ambiguous quantified alternation is unsupported');
  end;
  if Atom.IsGroup and Atom.HasVariable then
    Chars := Atom.First
  else
    Chars := Atom.CharSet;
  NoteBranchFirst(State, Chars);
  UnionCharSet(State.AllChars, Atom.CharSet);
  State.HasVariable := True;
  if OverlapsCharSet(State.BranchFirst, Chars) then
    State.InnerOverlap := True;
  if Atom.IsGroup and Atom.HasVariable and
    (not OverlapsCharSet(State.Active, Chars)) then
  begin
    State.Active := EmptyCharSet;
    State.OverlapCount := 0;
  end;
  if OverlapsCharSet(State.Active, Chars) then
  begin
    UnionCharSet(State.Active, Chars);
    Inc(State.OverlapCount);
  end
  else
  begin
    State.Active := Chars;
    State.OverlapCount := 1;
  end;
  if State.OverlapCount > PortableMaxOverlaps then
    PatternFail('excessive overlapping variable quantifiers');
  State.Nullable := False;
end;

function FinishGroup(var State: TPatternGroupState): TPatternAtomInfo;
begin
  EndBranch(State);
  Result := NewAtomInfo(State.AllChars);
  Result.First := State.First;
  Result.Nullable := State.AnyNullable;
  Result.HasVariable := State.HasVariable;
  Result.InnerOverlap := State.InnerOverlap;
  Result.Ambiguous := State.Ambiguous;
  Result.HasActive := True;
  Result.Active := State.Active;
  Result.OverlapCount := State.OverlapCount;
  Result.IsGroup := True;
end;

function IsEscapeAlnum(CodePoint: Integer): Boolean;
begin
  if CodePoint < 128 then
  begin
    Result := ((CodePoint >= 48) and (CodePoint <= 57)) or
      ((CodePoint >= 65) and (CodePoint <= 90)) or
      ((CodePoint >= 97) and (CodePoint <= 122));
    Exit;
  end;
  Result := ((CodePoint >= $00C0) and (CodePoint <= $02FF)) or
    ((CodePoint >= $0370) and (CodePoint <= $1FFF)) or
    ((CodePoint >= $2C00) and (CodePoint <= $2FFF)) or
    ((CodePoint >= $3040) and (CodePoint <= $30FF)) or
    ((CodePoint >= $3400) and (CodePoint <= $9FFF)) or
    ((CodePoint >= $AC00) and (CodePoint <= $D7AF)) or
    ((CodePoint >= $F900) and (CodePoint <= $FAFF)) or
    ((CodePoint >= $20000) and (CodePoint <= $2FA1F));
end;

function HexValue(CodePoint: Integer): Integer;
begin
  if (CodePoint >= 48) and (CodePoint <= 57) then
    Result := CodePoint - 48
  else if (CodePoint >= 97) and (CodePoint <= 102) then
    Result := CodePoint - 87
  else if (CodePoint >= 65) and (CodePoint <= 70) then
    Result := CodePoint - 55
  else
    Result := -1;
end;

function IsAsciiDigitCode(CodePoint: Integer): Boolean; inline;
begin
  Result := (CodePoint >= 48) and (CodePoint <= 57);
end;

function IsAsciiWord(CodePoint: Integer): Boolean; inline;
begin
  Result := ((CodePoint >= 48) and (CodePoint <= 57)) or
    ((CodePoint >= 65) and (CodePoint <= 90)) or
    ((CodePoint >= 97) and (CodePoint <= 122)) or (CodePoint = 95);
end;

function SingleEscapeResult(CodePoint, NextIndex: Integer): TPatternEscape;
begin
  Result.NextIndex := NextIndex;
  Result.CharSet := SingleCharSet(CodePoint);
  Result.Matcher := SingleMatcher(CodePoint);
  Result.IsSingle := True;
  Result.Single := CodePoint;
  Result.IsBoundary := False;
  Result.BoundaryNegated := False;
end;

destructor TPortablePattern.Destroy;
var
  i: Integer;
begin
  for i := 0 to High(Nodes) do
    Nodes[i].Free;
  Nodes := nil;
  inherited Destroy;
end;

constructor TPatternParser.Create(const Pattern: UTF8String);
begin
  inherited Create;
  if not DecodeUTF8Codepoints(Pattern, FChars) then
    PatternFail('invalid UTF-8 pattern');
  FLen := Length(FChars);
  FIndex := 0;
  FStackLen := 1;
  FNodeCount := 0;
  FNodes := nil;
  FLastNode := nil;
  FHasLast := False;
  FFrames[0].Group := NewGroupState;
  FFrames[0].Current := nil;
  FFrames[0].Branches := nil;
end;

destructor TPatternParser.Destroy;
var
  i: Integer;
begin
  if Length(FNodes) > 0 then
    for i := 0 to High(FNodes) do
      FNodes[i].Free;
  FNodes := nil;
  inherited Destroy;
end;

function TPatternParser.NewNode(Kind: TPatternNodeKind): TPatternNode;
begin
  Inc(FNodeCount);
  Result := TPatternNode.Create;
  Result.Id := FNodeCount;
  Result.Kind := Kind;
  Result.Matcher := EmptyMatcher;
  Result.Children := nil;
  Result.Child := nil;
  Result.MinCount := 0;
  Result.MaxCount := -1;
  SetLength(FNodes, FNodeCount);
  FNodes[FNodeCount - 1] := Result;
end;

procedure TPatternParser.AppendNode(var Arr: TPatternNodeArray;
  Node: TPatternNode);
var
  n: Integer;
begin
  n := Length(Arr);
  SetLength(Arr, n + 1);
  Arr[n] := Node;
end;

function TPatternParser.MakeSequence(const Nodes: TPatternNodeArray): TPatternNode;
var
  i: Integer;
begin
  if Length(Nodes) = 0 then
    Exit(NewNode(pnEmpty));
  if Length(Nodes) = 1 then
    Exit(Nodes[0]);
  Result := NewNode(pnConcat);
  SetLength(Result.Children, Length(Nodes));
  for i := 0 to High(Nodes) do
    Result.Children[i] := Nodes[i];
end;

procedure TPatternParser.FlushAtom;
begin
  if not FHasLast then
    Exit;
  AddUnquantified(FFrames[FStackLen - 1].Group, FLastInfo);
  AppendNode(FFrames[FStackLen - 1].Current, FLastNode);
  FLastNode := nil;
  FHasLast := False;
end;

function TPatternParser.ParseEscape(StartIndex: Integer;
  InClass: Boolean): TPatternEscape;
var
  ch, high, low, codePoint: Integer;
  cs: TPatternCharSet;
  m: TPatternCharMatcher;
begin
  if StartIndex + 1 >= FLen then
    PatternFail('trailing backslash');
  ch := FChars[StartIndex + 1];
  if (ch = Ord('d')) or (ch = Ord('D')) then
  begin
    if (ch = Ord('D')) and InClass then
      PatternFail('unsupported negated shorthand inside character class');
    cs := PredicateCharSet('0123456789', ch = Ord('D'));
    m := DigitMatcher(ch = Ord('D'));
    Result.NextIndex := StartIndex + 2;
    Result.CharSet := cs;
    Result.Matcher := m;
    Result.IsSingle := False;
    Result.Single := 0;
    Result.IsBoundary := False;
    Result.BoundaryNegated := False;
    Exit;
  end;
  if (ch = Ord('w')) or (ch = Ord('W')) then
  begin
    if (ch = Ord('W')) and InClass then
      PatternFail('unsupported negated shorthand inside character class');
    cs := PredicateCharSet(
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_',
      ch = Ord('W'));
    m := WordMatcher(ch = Ord('W'));
    Result.NextIndex := StartIndex + 2;
    Result.CharSet := cs;
    Result.Matcher := m;
    Result.IsSingle := False;
    Result.Single := 0;
    Result.IsBoundary := False;
    Result.BoundaryNegated := False;
    Exit;
  end;
  if (ch = Ord('s')) or (ch = Ord('S')) then
  begin
    if (ch = Ord('S')) and InClass then
      PatternFail('unsupported negated shorthand inside character class');
    cs := PredicateCharSet(' ' + #9#10#12#13, ch = Ord('S'));
    m := SpaceMatcher(ch = Ord('S'));
    Result.NextIndex := StartIndex + 2;
    Result.CharSet := cs;
    Result.Matcher := m;
    Result.IsSingle := False;
    Result.Single := 0;
    Result.IsBoundary := False;
    Result.BoundaryNegated := False;
    Exit;
  end;
  if (ch = Ord('b')) or (ch = Ord('B')) then
  begin
    if InClass then
      PatternFail('unsupported word boundary inside character class');
    Result.NextIndex := StartIndex + 2;
    Result.CharSet := EmptyCharSet;
    Result.Matcher := EmptyMatcher;
    Result.IsSingle := False;
    Result.Single := 0;
    Result.IsBoundary := True;
    Result.BoundaryNegated := ch = Ord('B');
    Exit;
  end;
  if ch = Ord('n') then
    Exit(SingleEscapeResult(10, StartIndex + 2));
  if ch = Ord('r') then
    Exit(SingleEscapeResult(13, StartIndex + 2));
  if ch = Ord('t') then
    Exit(SingleEscapeResult(9, StartIndex + 2));
  if ch = Ord('f') then
    Exit(SingleEscapeResult(12, StartIndex + 2));
  if ch = Ord('x') then
  begin
    if StartIndex + 3 >= FLen then
      PatternFail('invalid hex escape');
    high := HexValue(FChars[StartIndex + 2]);
    low := HexValue(FChars[StartIndex + 3]);
    if (high < 0) or (low < 0) then
      PatternFail('invalid hex escape');
    codePoint := (high shl 4) or low;
    Exit(SingleEscapeResult(codePoint, StartIndex + 4));
  end;
  if IsEscapeAlnum(ch) or (ch = 95) then
    PatternFail('unsupported regex escape');
  Result := SingleEscapeResult(ch, StartIndex + 2);
end;

function TPatternParser.ParseClass(StartIndex: Integer): TPatternClassResult;
var
  cursor, ch, high, low: Integer;
  negated, content, hasPrevious, previousSingle: Boolean;
  accumulated: TPatternCharSet;
  ranges: TPatternRangeArray;
  previousCode: Integer;
  esc: TPatternEscape;
  matcher: TPatternCharMatcher;
begin
  cursor := StartIndex + 1;
  negated := (cursor < FLen) and (FChars[cursor] = Ord('^'));
  if negated then
    Inc(cursor);
  content := False;
  hasPrevious := False;
  previousSingle := False;
  previousCode := 0;
  accumulated := EmptyCharSet;
  SetLength(ranges, 0);
  while cursor < FLen do
  begin
    ch := FChars[cursor];
    if ch = Ord(']') then
    begin
      if not content then
        PatternFail('empty character class or unescaped '']''');
      if negated then
        accumulated := NegateCharSet(accumulated);
      matcher := EmptyMatcher;
      matcher.Negated := negated;
      matcher.Ranges := ranges;
      Result.NextIndex := cursor + 1;
      Result.CharSet := accumulated;
      Result.Matcher := matcher;
      Exit;
    end;
    if (ch = Ord('-')) and hasPrevious and (cursor + 1 < FLen) and
      (FChars[cursor + 1] <> Ord(']')) then
    begin
      if not previousSingle then
        PatternFail('unsupported character class range');
      if FChars[cursor + 1] = Ord('\') then
      begin
        esc := ParseEscape(cursor + 1, True);
        if not esc.IsSingle then
          PatternFail('unsupported character class range');
        high := esc.Single;
        cursor := esc.NextIndex;
      end
      else
      begin
        high := FChars[cursor + 1];
        Inc(cursor, 2);
      end;
      low := previousCode;
      if high < low then
        PatternFail('invalid character class range');
      AddRangeCharSet(accumulated, low, high);
      AppendRange(ranges, low, high);
      hasPrevious := False;
      previousSingle := False;
      previousCode := 0;
      content := True;
      Continue;
    end;
    if ch = Ord('\') then
    begin
      esc := ParseEscape(cursor, True);
      cursor := esc.NextIndex;
      UnionCharSet(accumulated, esc.CharSet);
      AppendRanges(ranges, esc.Matcher.Ranges);
      hasPrevious := True;
      previousSingle := esc.IsSingle;
      previousCode := esc.Single;
    end
    else if ch = Ord('[') then
    begin
      UnionCharSet(accumulated, SingleCharSet(91));
      AppendRange(ranges, 91, 91);
      Inc(cursor);
      hasPrevious := True;
      previousSingle := True;
      previousCode := 91;
    end
    else
    begin
      UnionCharSet(accumulated, SingleCharSet(ch));
      AppendRange(ranges, ch, ch);
      Inc(cursor);
      hasPrevious := True;
      previousSingle := True;
      previousCode := ch;
    end;
    content := True;
  end;
  PatternFail('unterminated character class');
end;

function TPatternParser.ParseQuantifier(StartIndex: Integer;
  out MinCount, MaxCount: Integer): Integer;
var
  cursor, startDigits, value, i: Integer;
begin
  cursor := StartIndex + 1;
  startDigits := cursor;
  while (cursor < FLen) and IsAsciiDigitCode(FChars[cursor]) do
    Inc(cursor);
  if cursor = startDigits then
    PatternFail('invalid ''{'' quantifier');
  value := 0;
  for i := startDigits to cursor - 1 do
  begin
    value := value * 10 + (FChars[i] - 48);
    if value > PortableMaxRepeat then
      value := PortableMaxRepeat + 1;
  end;
  MinCount := value;
  MaxCount := value;
  if (cursor < FLen) and (FChars[cursor] = Ord(',')) then
  begin
    Inc(cursor);
    startDigits := cursor;
    while (cursor < FLen) and IsAsciiDigitCode(FChars[cursor]) do
      Inc(cursor);
    if cursor > startDigits then
    begin
      value := 0;
      for i := startDigits to cursor - 1 do
      begin
        value := value * 10 + (FChars[i] - 48);
        if value > PortableMaxRepeat then
          value := PortableMaxRepeat + 1;
      end;
      MaxCount := value;
    end
    else
      MaxCount := -1;
  end;
  if (cursor >= FLen) or (FChars[cursor] <> Ord('}')) then
    PatternFail('unterminated ''{'' quantifier');
  if (MinCount > PortableMaxRepeat) or
    ((MaxCount >= 0) and (MaxCount > PortableMaxRepeat)) then
    PatternFail('repeat count exceeds 1000');
  if (MaxCount >= 0) and (MaxCount < MinCount) then
    PatternFail('invalid repeat range');
  Result := cursor + 1;
end;

procedure TPatternParser.ConsumeQuantifierSuffix(var NextIndex: Integer);
begin
  if NextIndex < FLen then
  begin
    if FChars[NextIndex] = Ord('?') then
      Inc(NextIndex)
    else if FChars[NextIndex] = Ord('+') then
      PatternFail('possessive quantifiers are unsupported');
  end;
end;

procedure TPatternParser.PushGroup(Advance: Integer);
begin
  FlushAtom;
  if FStackLen >= PortableMaxDepth then
    PatternFail('group nesting exceeds 32');
  FFrames[FStackLen].Group := NewGroupState;
  FFrames[FStackLen].Current := nil;
  FFrames[FStackLen].Branches := nil;
  Inc(FStackLen);
  Inc(FIndex, Advance);
end;

procedure TPatternParser.CloseGroup;
var
  Frame: TPatternFrame;
  GroupNode: TPatternNode;
  Seq: TPatternNode;
  Info: TPatternAtomInfo;
begin
  FlushAtom;
  Dec(FStackLen);
  Frame := FFrames[FStackLen];
  FFrames[FStackLen].Current := nil;
  FFrames[FStackLen].Branches := nil;
  Seq := MakeSequence(Frame.Current);
  if Length(Frame.Branches) = 0 then
    GroupNode := Seq
  else
  begin
    AppendNode(Frame.Branches, Seq);
    GroupNode := NewNode(pnAlternation);
    GroupNode.Children := Frame.Branches;
    Frame.Branches := nil;
  end;
  Info := FinishGroup(Frame.Group);
  FLastNode := GroupNode;
  FLastInfo := Info;
  FHasLast := True;
  Inc(FIndex);
end;

function TPatternParser.Build: TPortablePattern;
var
  cp, minCount, maxCount, nextIndex: Integer;
  esc: TPatternEscape;
  cls: TPatternClassResult;
  node, repeated, anchor, seq: TPatternNode;
  info: TPatternAtomInfo;
  top: Integer;
  frame: TPatternFrame;
  rootNode: TPatternNode;
begin
  while FIndex < FLen do
  begin
    cp := FChars[FIndex];
    if cp = Ord('\') then
    begin
      FlushAtom;
      esc := ParseEscape(FIndex, False);
      if esc.IsBoundary then
      begin
        if esc.BoundaryNegated then
          node := NewNode(pnNotBoundary)
        else
          node := NewNode(pnBoundary);
        info := NewAtomInfo(EmptyCharSet);
        info.Nullable := True;
      end
      else
      begin
        node := NewNode(pnChar);
        node.Matcher := esc.Matcher;
        info := NewAtomInfo(esc.CharSet);
      end;
      FIndex := esc.NextIndex;
      FLastNode := node;
      FLastInfo := info;
      FHasLast := True;
    end
    else if cp = Ord('[') then
    begin
      FlushAtom;
      cls := ParseClass(FIndex);
      node := NewNode(pnChar);
      node.Matcher := cls.Matcher;
      FIndex := cls.NextIndex;
      FLastNode := node;
      FLastInfo := NewAtomInfo(cls.CharSet);
      FHasLast := True;
    end
    else if cp = Ord('(') then
    begin
      FlushAtom;
      if (FIndex + 2 < FLen) and (FChars[FIndex + 1] = Ord('?')) and
        (FChars[FIndex + 2] = Ord(':')) then
        PushGroup(3)
      else if (FIndex + 1 < FLen) and (FChars[FIndex + 1] = Ord('?')) then
        PatternFail('unsupported regex syntax')
      else
        PushGroup(1);
    end
    else if cp = Ord(')') then
    begin
      if FStackLen = 1 then
        PatternFail('unbalanced '')''');
      CloseGroup;
    end
    else if cp = Ord('|') then
    begin
      FlushAtom;
      top := FStackLen - 1;
      EndBranch(FFrames[top].Group);
      FFrames[top].Group.HasAlternation := True;
      if FFrames[top].Group.Nullable then
        FFrames[top].Group.Ambiguous := True;
      FFrames[top].Group.BranchFirst := EmptyCharSet;
      FFrames[top].Group.Nullable := True;
      FFrames[top].Group.Active := EmptyCharSet;
      FFrames[top].Group.OverlapCount := 0;
      AppendNode(FFrames[top].Branches,
        MakeSequence(FFrames[top].Current));
      FFrames[top].Current := nil;
      Inc(FIndex);
    end
    else if (cp = Ord('*')) or (cp = Ord('+')) or (cp = Ord('?')) then
    begin
      if not FHasLast then
        PatternFail('quantifier has no target');
      node := FLastNode;
      info := FLastInfo;
      FHasLast := False;
      FLastNode := nil;
      if cp = Ord('*') then
      begin
        minCount := 0;
        maxCount := -1;
      end
      else if cp = Ord('+') then
      begin
        minCount := 1;
        maxCount := -1;
      end
      else
      begin
        minCount := 0;
        maxCount := 1;
      end;
      Inc(FIndex);
      ConsumeQuantifierSuffix(FIndex);
      repeated := NewNode(pnRepeat);
      repeated.Child := node;
      repeated.MinCount := minCount;
      repeated.MaxCount := maxCount;
      top := FStackLen - 1;
      AppendNode(FFrames[top].Current, repeated);
      if cp = Ord('?') then
      begin
        info.Nullable := True;
        AddUnquantified(FFrames[top].Group, info);
      end
      else
        AddVariable(FFrames[top].Group, info);
    end
    else if cp = Ord('{') then
    begin
      if not FHasLast then
        PatternFail('quantifier has no target');
      node := FLastNode;
      info := FLastInfo;
      FHasLast := False;
      FLastNode := nil;
      nextIndex := ParseQuantifier(FIndex, minCount, maxCount);
      ConsumeQuantifierSuffix(nextIndex);
      FIndex := nextIndex;
      repeated := NewNode(pnRepeat);
      repeated.Child := node;
      repeated.MinCount := minCount;
      repeated.MaxCount := maxCount;
      top := FStackLen - 1;
      AppendNode(FFrames[top].Current, repeated);
      if (maxCount >= 0) and (maxCount <= 1) then
      begin
        if minCount = 0 then
          info.Nullable := True;
        AddUnquantified(FFrames[top].Group, info);
      end
      else
        AddVariable(FFrames[top].Group, info);
    end
    else if cp = Ord('^') then
    begin
      FlushAtom;
      anchor := NewNode(pnStartAnchor);
      AppendNode(FFrames[FStackLen - 1].Current, anchor);
      Inc(FIndex);
    end
    else if cp = Ord('$') then
    begin
      FlushAtom;
      anchor := NewNode(pnEndAnchor);
      AppendNode(FFrames[FStackLen - 1].Current, anchor);
      Inc(FIndex);
    end
    else if cp = Ord('.') then
    begin
      FlushAtom;
      node := NewNode(pnChar);
      node.Matcher := EmptyMatcher;
      node.Matcher.Dot := True;
      FLastNode := node;
      FLastInfo := NewAtomInfo(DotCharSet);
      FHasLast := True;
      Inc(FIndex);
    end
    else if cp = Ord(']') then
      PatternFail('unmatched '']''')
    else
    begin
      FlushAtom;
      node := NewNode(pnChar);
      node.Matcher := SingleMatcher(cp);
      FLastNode := node;
      FLastInfo := NewAtomInfo(SingleCharSet(cp));
      FHasLast := True;
      Inc(FIndex);
    end;
  end;
  FlushAtom;
  if FStackLen <> 1 then
    PatternFail('unbalanced ''(''');
  frame := FFrames[0];
  FFrames[0].Current := nil;
  FFrames[0].Branches := nil;
  seq := MakeSequence(frame.Current);
  if Length(frame.Branches) = 0 then
    rootNode := seq
  else
  begin
    AppendNode(frame.Branches, seq);
    rootNode := NewNode(pnAlternation);
    rootNode.Children := frame.Branches;
    frame.Branches := nil;
  end;
  Result := TPortablePattern.Create;
  Result.Root := rootNode;
  Result.Nodes := FNodes;
  FNodes := nil;
end;

function HashMemoKey(Key: Int64; Mask: Cardinal): Cardinal; inline;
var
  h: Cardinal;
begin
  h := Cardinal(Key and $FFFFFFFF) xor
    Cardinal((Key shr 32) and $FFFFFFFF);
  h := h * 2654435761;
  Result := h and Mask;
end;

function TPatternMatcher.MemoGet(Key: Int64;
  out Found: Boolean): TPatternPositionSet;
var
  idx, mask: Integer;
begin
  Found := False;
  Result := nil;
  if Length(Memo.Slots) = 0 then
    Exit;
  mask := Length(Memo.Slots) - 1;
  idx := HashMemoKey(Key, mask);
  while Memo.Slots[idx].Occupied do
  begin
    if Memo.Slots[idx].Key = Key then
    begin
      Found := True;
      Exit(Memo.Slots[idx].Positions);
    end;
    idx := (idx + 1) and mask;
  end;
end;

procedure TPatternMatcher.MemoGrow(NewCapacity: Integer);
var
  oldSlots: array of TMemoSlot;
  oldLen, i, idx, mask: Integer;
begin
  oldSlots := Memo.Slots;
  Memo.Slots := nil;
  Memo.Used := 0;
  SetLength(Memo.Slots, NewCapacity);
  mask := NewCapacity - 1;
  oldLen := Length(oldSlots);
  for i := 0 to oldLen - 1 do
  begin
    if oldSlots[i].Occupied then
    begin
      idx := HashMemoKey(oldSlots[i].Key, mask);
      while Memo.Slots[idx].Occupied do
        idx := (idx + 1) and mask;
      Memo.Slots[idx].Key := oldSlots[i].Key;
      Memo.Slots[idx].Positions := oldSlots[i].Positions;
      Memo.Slots[idx].Occupied := True;
      Inc(Memo.Used);
    end;
  end;
end;

procedure TPatternMatcher.MemoPut(Key: Int64;
  const Positions: TPatternPositionSet);
var
  idx, mask: Integer;
begin
  if Length(Memo.Slots) = 0 then
    MemoGrow(256)
  else if (Memo.Used + 1) * 4 >= Length(Memo.Slots) * 3 then
    MemoGrow(Length(Memo.Slots) * 2);
  mask := Length(Memo.Slots) - 1;
  idx := HashMemoKey(Key, mask);
  while Memo.Slots[idx].Occupied do
  begin
    if Memo.Slots[idx].Key = Key then
    begin
      Memo.Slots[idx].Positions := Positions;
      Exit;
    end;
    idx := (idx + 1) and mask;
  end;
  Memo.Slots[idx].Key := Key;
  Memo.Slots[idx].Positions := Positions;
  Memo.Slots[idx].Occupied := True;
  Inc(Memo.Used);
end;

function MakeSinglePosition(Pos: Integer): TPatternPositionSet;
begin
  Result := nil;
  SetLength(Result, 1);
  Result[0] := Pos;
end;

procedure QuickSortPositions(var A: TPatternPositionSet; Lo, Hi: Integer);
var
  i, j, pivot, tmp: Integer;
begin
  if Lo >= Hi then
    Exit;
  pivot := A[(Lo + Hi) div 2];
  i := Lo;
  j := Hi;
  while i <= j do
  begin
    while A[i] < pivot do
      Inc(i);
    while A[j] > pivot do
      Dec(j);
    if i <= j then
    begin
      tmp := A[i];
      A[i] := A[j];
      A[j] := tmp;
      Inc(i);
      Dec(j);
    end;
  end;
  if Lo < j then
    QuickSortPositions(A, Lo, j);
  if i < Hi then
    QuickSortPositions(A, i, Hi);
end;

procedure NormalizePositions(var A: TPatternPositionSet);
var
  i, w: Integer;
begin
  if Length(A) <= 1 then
    Exit;
  QuickSortPositions(A, 0, High(A));
  w := 0;
  for i := 1 to High(A) do
    if A[i] <> A[w] then
    begin
      Inc(w);
      A[w] := A[i];
    end;
  SetLength(A, w + 1);
end;

function SortedUnion(const A, B: TPatternPositionSet): TPatternPositionSet;
var
  i, j, k, value, lenA, lenB: Integer;
begin
  lenA := Length(A);
  lenB := Length(B);
  if lenA = 0 then
    Exit(B);
  if lenB = 0 then
    Exit(A);
  SetLength(Result, lenA + lenB);
  i := 0;
  j := 0;
  k := 0;
  while (i < lenA) or (j < lenB) do
  begin
    if j >= lenB then
    begin
      value := A[i];
      Inc(i);
    end
    else if i >= lenA then
    begin
      value := B[j];
      Inc(j);
    end
    else if A[i] < B[j] then
    begin
      value := A[i];
      Inc(i);
    end
    else if A[i] > B[j] then
    begin
      value := B[j];
      Inc(j);
    end
    else
    begin
      value := A[i];
      Inc(i);
      Inc(j);
    end;
    if (k = 0) or (Result[k - 1] <> value) then
    begin
      Result[k] := value;
      Inc(k);
    end;
  end;
  SetLength(Result, k);
end;

procedure AppendPositions(var Target: TPatternPositionSet;
  const Source: TPatternPositionSet);
var
  oldLen, i: Integer;
begin
  oldLen := Length(Target);
  SetLength(Target, oldLen + Length(Source));
  for i := 0 to High(Source) do
    Target[oldLen + i] := Source[i];
end;

function SamePositions(const A, B: TPatternPositionSet): Boolean;
var
  i: Integer;
begin
  if Length(A) <> Length(B) then
    Exit(False);
  for i := 0 to High(A) do
    if A[i] <> B[i] then
      Exit(False);
  Result := True;
end;

constructor TPatternMatcher.Create(ARoot: TPatternNode;
  const ACps: TCodepointArray);
begin
  inherited Create;
  Root := ARoot;
  Cps := ACps;
  Len := Length(ACps);
  Memo.Used := 0;
  Memo.Slots := nil;
end;

function TPatternMatcher.MatchNode(Node: TPatternNode;
  Pos: Integer): TPatternPositionSet;
var
  key: Int64;
  cached: TPatternPositionSet;
  cachedFound: Boolean;
  next: TPatternPositionSet;
  results, currentSet: TPatternPositionSet;
  i, j, count, minCount, maxCount: Integer;
  childPositions: TPatternPositionSet;
  done, withinMax, before, after, isBoundary: Boolean;
  child: TPatternNode;
begin
  key := (Int64(Node.Id) shl 32) or Int64(Pos);
  cached := MemoGet(key, cachedFound);
  if cachedFound then
    Exit(cached);
  SetLength(Result, 0);
  case Node.Kind of
    pnEmpty:
      Result := MakeSinglePosition(Pos);
    pnChar:
      if (Pos < Len) and MatcherMatches(Node.Matcher, Cps[Pos]) then
        Result := MakeSinglePosition(Pos + 1);
    pnStartAnchor:
      if Pos = 0 then
        Result := MakeSinglePosition(Pos);
    pnEndAnchor:
      if Pos = Len then
        Result := MakeSinglePosition(Pos);
    pnBoundary, pnNotBoundary:
      begin
        before := (Pos > 0) and IsAsciiWord(Cps[Pos - 1]);
        after := (Pos < Len) and IsAsciiWord(Cps[Pos]);
        isBoundary := before <> after;
        if ((Node.Kind = pnBoundary) and isBoundary) or
          ((Node.Kind = pnNotBoundary) and not isBoundary) then
          Result := MakeSinglePosition(Pos);
      end;
    pnConcat:
      begin
        currentSet := MakeSinglePosition(Pos);
        for i := 0 to High(Node.Children) do
        begin
          next := nil;
          for j := 0 to High(currentSet) do
          begin
            childPositions := MatchNode(Node.Children[i], currentSet[j]);
            AppendPositions(next, childPositions);
          end;
          NormalizePositions(next);
          currentSet := next;
          if Length(currentSet) = 0 then
            Break;
        end;
        Result := currentSet;
      end;
    pnAlternation:
      begin
        next := nil;
        for i := 0 to High(Node.Children) do
        begin
          childPositions := MatchNode(Node.Children[i], Pos);
          AppendPositions(next, childPositions);
        end;
        NormalizePositions(next);
        Result := next;
      end;
    pnRepeat:
      begin
        child := Node.Child;
        minCount := Node.MinCount;
        maxCount := Node.MaxCount;
        results := nil;
        if minCount = 0 then
          results := MakeSinglePosition(Pos);
        currentSet := MakeSinglePosition(Pos);
        count := 0;
        done := False;
        while not done do
        begin
          withinMax := (maxCount < 0) or (count < maxCount);
          if not withinMax then
            done := True
          else
          begin
            next := nil;
            for i := 0 to High(currentSet) do
            begin
              childPositions := MatchNode(child, currentSet[i]);
              AppendPositions(next, childPositions);
            end;
            NormalizePositions(next);
            if Length(next) = 0 then
              done := True
            else
            begin
              Inc(count);
              if count >= minCount then
                results := SortedUnion(results, next);
              if (maxCount >= 0) and (count >= maxCount) then
                done := True
              else if SamePositions(next, currentSet) then
              begin
                if count < minCount then
                  results := SortedUnion(results, next);
                done := True;
              end
              else
                currentSet := next;
            end;
          end;
        end;
        Result := results;
      end;
  end;
  MemoPut(key, Result);
end;

function TPatternMatcher.Matches: Boolean;
var
  start: Integer;
begin
  Result := False;
  for start := 0 to Len do
  begin
    if Length(MatchNode(Root, start)) > 0 then
      Exit(True);
  end;
end;

function PraxoPortablePatternValidate(const Pattern: UTF8String;
  out ErrorText: UTF8String): Boolean;
var
  parser: TPatternParser;
  patternObject: TPortablePattern;
begin
  ErrorText := '';
  patternObject := nil;
  parser := nil;
  try
    parser := TPatternParser.Create(Pattern);
    patternObject := parser.Build;
    Result := True;
  except
    on E: Exception do
    begin
      ErrorText := E.Message;
      if ErrorText = '' then
        ErrorText := 'invalid pattern';
      Result := False;
    end;
  end;
  patternObject.Free;
  parser.Free;
end;

function PraxoPortablePatternMatches(const Pattern, Value: UTF8String;
  out ErrorText: UTF8String): Boolean;
var
  parser: TPatternParser;
  patternObject: TPortablePattern;
  inputCps: TCodepointArray;
  matcher: TPatternMatcher;
  inputOk: Boolean;
begin
  ErrorText := '';
  Result := False;
  patternObject := nil;
  parser := nil;
  matcher := nil;
  inputOk := False;
  try
    parser := TPatternParser.Create(Pattern);
    patternObject := parser.Build;
    inputOk := DecodeUTF8Codepoints(Value, inputCps);
    if not inputOk then
      Exit;
    matcher := TPatternMatcher.Create(patternObject.Root, inputCps);
    Result := matcher.Matches;
  except
    on E: Exception do
    begin
      ErrorText := E.Message;
      if ErrorText = '' then
        ErrorText := 'invalid pattern';
      Result := False;
    end;
  end;
  matcher.Free;
  patternObject.Free;
  parser.Free;
end;

end.
