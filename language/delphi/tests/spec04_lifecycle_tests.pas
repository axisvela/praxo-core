unit spec04_lifecycle_tests;
{$mode objfpc}{$H+}

interface

procedure RunSpec04LifecycleSuite;

implementation

uses
  SysUtils, Classes, Math, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_candidate_types, praxo_candidate_errors,
  praxo_contract04_json, praxo_contract04_schema, praxo_contract04_types,
  praxo_contract04_config, spec04_support;

type
  TMockMcp04 = class
  public
    LabelText: UTF8String;
    Log: TStringLog04;
    FailOpen: Boolean;
    FailClose: Boolean;
    OpenDelayMs: Integer;
    CloseDelayMs: Integer;
    OpenLogPrefix: UTF8String;
    CloseLogPrefix: UTF8String;
    OmitLabel: Boolean;
    constructor Create(const ALabel: UTF8String; ALog: TStringLog04;
      AFailOpen: Boolean = False; AFailClose: Boolean = False;
      AOpenDelayMs: Integer = 0; ACloseDelayMs: Integer = 0;
      const AOpenLogPrefix: UTF8String = 'open:';
      const ACloseLogPrefix: UTF8String = 'close:');
    function OpenResource: TObject;
    procedure CloseResource(Resource: TObject);
  end;

var
  LifecycleCurrentTool: TTool04;

constructor TMockMcp04.Create(const ALabel: UTF8String; ALog: TStringLog04;
  AFailOpen: Boolean; AFailClose: Boolean; AOpenDelayMs, ACloseDelayMs: Integer;
  const AOpenLogPrefix, ACloseLogPrefix: UTF8String);
begin
  inherited Create;
  LabelText := ALabel;
  Log := ALog;
  FailOpen := AFailOpen;
  FailClose := AFailClose;
  OpenDelayMs := AOpenDelayMs;
  CloseDelayMs := ACloseDelayMs;
  OpenLogPrefix := AOpenLogPrefix;
  CloseLogPrefix := ACloseLogPrefix;
  OmitLabel := False;
end;

function TMockMcp04.OpenResource: TObject;
begin
  if OpenDelayMs > 0 then
    Sleep(OpenDelayMs);
  if (Log <> nil) and (OpenLogPrefix <> '') then
    Log.Add(OpenLogPrefix + LabelText);
  if FailOpen then
    raise EPraxoContract04PartialResource.CreateResource(
      TResBox04.CreateLabel(LabelText));
  Result := TResBox04.CreateLabel(LabelText);
end;

procedure TMockMcp04.CloseResource(Resource: TObject);
var
  LabelValue: UTF8String;
begin
  if Resource is TResBox04 then
    LabelValue := TResBox04(Resource).LabelText
  else
    LabelValue := LabelText;
  if (Log <> nil) and (CloseLogPrefix <> '') then
  begin
    if OmitLabel then
      Log.Add(CloseLogPrefix)
    else
      Log.Add(CloseLogPrefix + LabelValue);
  end;
  if FailClose then
    raise Exception.Create('close failed');
  if CloseDelayMs > 0 then
    Sleep(CloseDelayMs);
end;

function WithServers04(const Ids: array of UTF8String): TJSONObject;
var
  Servers: TJSONArray;
  Server: TJSONObject;
  Index: Integer;
begin
  Result := Minimal04Document(nil);
  Servers := TJSONArray.Create;
  for Index := 0 to High(Ids) do
  begin
    Server := TJSONObject.Create;
    Server.Add('id', Ids[Index] + '.v1');
    Server.Add('binding', 'mcp.' + Ids[Index] + '.v1');
    Server.Add('transport', 'host-bound');
    Server.Add('capabilities', TJSONArray.Create);
    TJSONArray(Server.Find('capabilities')).Add('tools.list');
    TJSONArray(Server.Find('capabilities')).Add('tools.call');
    Servers.Add(Server);
  end;
  Result.Add('mcpServers', Servers);
end;

procedure AddExtension04(Doc: TJSONObject; const ExtensionId: UTF8String);
var
  Extensions, List: TJSONArray;
  Entry: TJSONObject;
begin
  List := TJSONArray.Create;
  Entry := TJSONObject.Create;
  Entry.Add('id', ExtensionId);
  List.Add(Entry);
  Extensions := PraxoContract04FieldArray(Doc, 'extensions');
  if Extensions <> nil then
    Doc.Delete('extensions');
  Doc.Add('extensions', List);
end;

function MockPlan04(LabelText, BindingLabel: UTF8String; Mock: TMockMcp04;
  const BindingName: UTF8String; const Caps: array of UTF8String):
  TPraxoContract04McpPlan;
var
  Binding: TPraxoContract04McpServerBinding;
begin
  Binding := TPraxoContract04McpServerBinding.Create(LabelText +
    '.v1', BindingName, Caps);
  Result := TPraxoContract04McpPlan.Create(Binding, @Mock.OpenResource,
    @Mock.CloseResource);
end;

function SupportsNone04(const Id: UTF8String): Boolean;
begin
  Result := False;
end;

procedure CheckLogEquals(Log: TStringLog04; const Expected: array of UTF8String;
  const LabelText: UTF8String);
var
  Actual: TPraxoStringArray;
  Index: Integer;
begin
  Actual := Log.Snapshot;
  Check04(Length(Actual) = Length(Expected), LabelText + ' event count: ' +
    IntToStr(Length(Actual)));
  for Index := 0 to High(Expected) do
    Check04(Actual[Index] = Expected[Index], LabelText + ' event ' +
      IntToStr(Index) + ': ' + Actual[Index]);
end;

procedure TestPartialRollback;
var
  Log: TStringLog04;
  MockA, MockB: TMockMcp04;
  Plans: TPraxoContract04McpPlanMap;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
  CleanupFailed: Boolean;
  Index: Integer;
begin
  Log := TStringLog04.Create;
  MockA := TMockMcp04.Create('a', Log);
  MockB := TMockMcp04.Create('b', Log, True, True);
  Plans := TPraxoContract04McpPlanMap.Create;
  Plans.Add('mcp.a.v1', MockPlan04('a', 'a', MockA, 'mcp.a.v1',
    ['tools.list', 'tools.call']));
  Plans.Add('mcp.b.v1', MockPlan04('b', 'b', MockB, 'mcp.b.v1',
    ['tools.list', 'tools.call']));
  Bindings := DefaultBindings04;
  Bindings.McpPlanner := nil;
  Bindings.McpServers := Plans;
  Doc := WithServers04(['a', 'b']);
  try
    try
      PraxoContract04Assemble(Doc.AsJSON, Bindings);
      Check04(False, 'partial assembly escaped');
    except
      on E: EPraxoContract04Config do
      begin
        Check04(E.PrimaryCode = 'CONFIG_BINDING_UNRESOLVED',
          'partial primary code');
        CleanupFailed := False;
        for Index := 0 to High(E.CleanupDiagnostics) do
          if E.CleanupDiagnostics[Index].Code = 'CONFIG_CLEANUP_FAILED' then
            CleanupFailed := True;
        Check04(CleanupFailed, 'primary preserved through rollback failure');
      end;
    end;
    CheckLogEquals(Log, ['open:a', 'open:b', 'close:b', 'close:a'],
      'partial rollback');
  finally
    Doc.Free;
  end;
end;

procedure TestExtensionActivationCleanup;
var
  Log: TStringLog04;
  MockA, MockB: TMockMcp04;
  Plans: TPraxoContract04McpPlanMap;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
  Installer: TPraxoContract04ExtensionInstaller;
begin
  Log := TStringLog04.Create;
  MockA := TMockMcp04.Create('a', Log);
  MockB := TMockMcp04.Create('b', Log);
  Plans := TPraxoContract04McpPlanMap.Create;
  Plans.Add('mcp.a.v1', MockPlan04('a', 'a', MockA, 'mcp.a.v1',
    ['tools.list', 'tools.call']));
  Plans.Add('mcp.b.v1', MockPlan04('b', 'b', MockB, 'mcp.b.v1',
    ['tools.list', 'tools.call']));
  Installer := MockInstaller04(Log, True, False);
  Bindings := DefaultBindings04;
  Bindings.McpPlanner := nil;
  Bindings.McpServers := Plans;
  Bindings.ExtensionInstaller := Installer;
  Doc := WithServers04(['a', 'b']);
  try
    AddExtension04(Doc, 'middleware.test.v1');
    try
      PraxoContract04Assemble(Doc.AsJSON, Bindings);
      Check04(False, 'extension activation failure escaped');
    except
      on E: EPraxoContract04Config do
        Check04(E.PrimaryCode = 'CONFIG_EXTENSION_UNRESOLVED',
          'activation primary code: ' + E.PrimaryCode);
    end;
    CheckLogEquals(Log, ['plan:middleware.test.v1',
      'verify:middleware.test.v1', 'open:a', 'open:b',
      'install:middleware.test.v1', 'activate:middleware.test.v1',
      'cleanup:middleware.test.v1', 'close:b', 'close:a'],
      'extension activation cleanup');
  finally
    Doc.Free;
  end;
end;

procedure TestUnsupportedExtensionPreflight;
var
  Log: TStringLog04;
  MockA, MockB: TMockMcp04;
  Plans: TPraxoContract04McpPlanMap;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
begin
  Log := TStringLog04.Create;
  MockA := TMockMcp04.Create('a', Log);
  MockB := TMockMcp04.Create('b', Log);
  Plans := TPraxoContract04McpPlanMap.Create;
  Plans.Add('mcp.a.v1', MockPlan04('a', 'a', MockA, 'mcp.a.v1',
    ['tools.list', 'tools.call']));
  Plans.Add('mcp.b.v1', MockPlan04('b', 'b', MockB, 'mcp.b.v1',
    ['tools.list', 'tools.call']));
  Bindings := DefaultBindings04;
  Bindings.McpPlanner := nil;
  Bindings.McpServers := Plans;
  Bindings.SupportsExtension := @SupportsNone04;
  Doc := WithServers04(['a', 'b']);
  try
    AddExtension04(Doc, 'middleware.test.v1');
    try
      PraxoContract04Assemble(Doc.AsJSON, Bindings);
      Check04(False, 'missing extension not rejected');
    except
      on E: EPraxoContract04Config do
        Check04(E.PrimaryCode = 'CONFIG_EXTENSION_UNSUPPORTED',
          'preflight missing extension: ' + E.PrimaryCode);
    end;
    Check04(Log.Count = 0, 'no transports opened before complete preflight');
  finally
    Doc.Free;
  end;
end;

procedure TestBorrowedAndRepeatedRelease;
var
  Log: TStringLog04;
  MockA: TMockMcp04;
  Plans: TPraxoContract04McpPlanMap;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
  Handle: TPraxoContract04AssemblyHandle;
  RunResult: TPraxoAgentResult;
  ClosedRejected: Boolean;
begin
  Log := TStringLog04.Create;
  MockA := TMockMcp04.Create('a', Log);
  Plans := TPraxoContract04McpPlanMap.Create;
  Plans.Add('mcp.a.v1', MockPlan04('a', 'a', MockA, 'mcp.a.v1',
    ['tools.list', 'tools.call']));
  Plans.Add('mcp.b.v1', TPraxoContract04McpPlan.Create(
    TPraxoContract04McpServerBinding.Create('b.v1', 'mcp.b.v1',
      ['tools.list', 'tools.call'], TObject.Create)));
  Bindings := DefaultBindings04;
  Bindings.McpPlanner := nil;
  Bindings.McpServers := Plans;
  Doc := WithServers04(['a', 'b']);
  try
    Handle := PraxoContract04Assemble(Doc.AsJSON, Bindings);
    Check04(Length(Handle.Revision) = 64,
      'run revision pinned');
    Check04(Length(Handle.DefinitionDigest) = 64,
      'definition digest pinned');
    RunResult := Handle.Run('revision', 'go');
    Check04(RunResult.Output = 'done', 'assembly runs');
    if RunResult.Messages <> nil then
      RunResult.Messages.Free;
    Handle.Close;
    Handle.Release;
    Handle.Dispose;
    CheckLogEquals(Log, ['open:a', 'close:a'],
      'borrowed untouched; repeated release closes once');
    ClosedRejected := False;
    try
      RunResult := Handle.Run('closed', 'go');
      if RunResult.Messages <> nil then
        RunResult.Messages.Free;
    except
      on E: EPraxoExecutionError do
        ClosedRejected := E.Code = 'AGENT_INVALID_OPTIONS';
    end;
    Check04(ClosedRejected, 'released handle cannot run');
  finally
    Doc.Free;
  end;
end;

procedure TestBoundedOpenTimeout;
var
  Log: TStringLog04;
  MockA: TMockMcp04;
  Plans: TPraxoContract04McpPlanMap;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
  Incomplete: Boolean;
  Index: Integer;
  Events: TPraxoStringArray;
begin
  Log := TStringLog04.Create;
  MockA := TMockMcp04.Create('late', Log, False, False, 40, 0, '',
    'late-close:');
  Plans := TPraxoContract04McpPlanMap.Create;
  Plans.Add('mcp.a.v1', MockPlan04('a', 'a', MockA, 'mcp.a.v1',
    ['tools.list', 'tools.call']));
  Bindings := DefaultBindings04;
  Bindings.McpPlanner := nil;
  Bindings.McpServers := Plans;
  Doc := WithServers04(['a']);
  try
    try
      PraxoContract04Assemble(Doc.AsJSON, Bindings, False, False, '',
        0, 5, 5);
      Check04(False, 'unbounded open not rejected');
    except
      on E: EPraxoContract04Config do
      begin
        Check04(E.PrimaryCode = 'CONFIG_BINDING_UNRESOLVED',
          'open timeout primary');
        Incomplete := False;
        for Index := 0 to High(E.CleanupDiagnostics) do
          if E.CleanupDiagnostics[Index].Code = 'CONFIG_CLEANUP_INCOMPLETE' then
            Incomplete := True;
        Check04(Incomplete, 'bounded open and cleanup timeout');
      end;
    end;
    Sleep(90);
    Events := Log.Snapshot;
    Check04((Length(Events) = 1) and (Events[0] = 'late-close:late'),
      'late owned resource reaped once');
  finally
    Doc.Free;
  end;
end;

procedure TestBoundedTeardown;
var
  Log: TStringLog04;
  MockA: TMockMcp04;
  Plans: TPraxoContract04McpPlanMap;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
  Handle: TPraxoContract04AssemblyHandle;
  Diagnostics: TPraxoContract04Diagnostics;
  TeardownIncomplete: Boolean;
  Index: Integer;
  Events: TPraxoStringArray;
begin
  Log := TStringLog04.Create;
  MockA := TMockMcp04.Create('a', Log, False, False, 0, 40, '', 'close');
  MockA.OmitLabel := True;
  Plans := TPraxoContract04McpPlanMap.Create;
  Plans.Add('mcp.a.v1', MockPlan04('a', 'a', MockA, 'mcp.a.v1',
    ['tools.list', 'tools.call']));
  Bindings := DefaultBindings04;
  Bindings.McpPlanner := nil;
  Bindings.McpServers := Plans;
  Doc := WithServers04(['a']);
  try
    Handle := PraxoContract04Assemble(Doc.AsJSON, Bindings, False, False,
      '', 0, 1000, 5);
    Diagnostics := Handle.Close;
    TeardownIncomplete := False;
    for Index := 0 to High(Diagnostics) do
      if Diagnostics[Index].Code = 'CONFIG_CLEANUP_INCOMPLETE' then
        TeardownIncomplete := True;
    Check04(TeardownIncomplete, 'bounded teardown diagnostics');
    Diagnostics := Handle.Close;
    Sleep(90);
    Events := Log.Snapshot;
    Check04((Length(Events) = 1) and (Events[0] = 'close'),
      'timed out close never duplicated');
  finally
    Doc.Free;
  end;
end;

function LifecycleToolFactory(const Name, Binding: UTF8String):
  TPraxoContract04Tool;
begin
  Result := LifecycleCurrentTool;
end;

procedure TestAssemblyToolIdentitySnapshot;
var
  OriginalBox, ReplacedBox: TEffectsBox04;
  OriginalTool, ReplacedTool: TTool04;
  Bindings: TPraxoContract04Bindings;
  Doc: TJSONObject;
  Handle: TPraxoContract04AssemblyHandle;
  RunResult: TPraxoAgentResult;
begin
  ResetBindings04;
  OriginalBox := TEffectsBox04.Create;
  ReplacedBox := TEffectsBox04.Create;
  OriginalTool := TTool04.CreateTool('read');
  OriginalTool.Effects := OriginalBox;
  LifecycleCurrentTool := OriginalTool;
  TestToolFactory04 := @LifecycleToolFactory;
  TestModel04 := OneToolModel04('read');
  TestPolicyHook04 := @AllowDecision04;
  Bindings := DefaultBindings04;
  Doc := Minimal04Document(Names04(['read']));
  try
    Handle := PraxoContract04Assemble(Doc.AsJSON, Bindings);
    ReplacedTool := TTool04.CreateTool('read');
    ReplacedTool.Effects := ReplacedBox;
    LifecycleCurrentTool := ReplacedTool;
    RunResult := Handle.Run('frozen', 'go');
    if RunResult.Messages <> nil then
      RunResult.Messages.Free;
    Check04((OriginalBox.Value = 1) and (ReplacedBox.Value = 0),
      'assembly-time tool identity snapshot');
    Handle.Close;
  finally
    Doc.Free;
    ResetBindings04;
  end;
end;

procedure TestStrictNumeric;
const
  Fields: array[0..1] of UTF8String = ('maxSteps', 'timeoutMs');
  NumericTokens: array[0..4] of UTF8String = (
    'true', '0', '-1', '1.5', '2147483648');
  NonFiniteTokens: array[0..4] of UTF8String = (
    'NaN', 'Infinity', '-Infinity', '1e999', '999999999999999999999999');
var
  FieldIndex, TokenIndex: Integer;
  Definition: TJSONObject;
  Raw: UTF8String;
  Diagnostics: TPraxoContract04Diagnostics;
  Injected, OversizedText: UTF8String;
  Found: Boolean;
begin
  for FieldIndex := 0 to High(Fields) do
    for TokenIndex := 0 to High(NumericTokens) do
    begin
      Definition := Minimal04Document(nil);
      Raw := Definition.AsJSON;
      Definition.Free;
      if Fields[FieldIndex] = 'maxSteps' then
        Raw := StringReplace(Raw, '"governance" :',
          '"limits":{"maxSteps":' + NumericTokens[TokenIndex] +
          '},"governance" :', [rfReplaceAll])
      else
        Raw := StringReplace(Raw, '"adapter" :',
          '"timeoutMs":' + NumericTokens[TokenIndex] + ',"adapter" :',
          [rfReplaceAll]);
      Check04(not PraxoContract04ConfigValidate(Raw, False, Diagnostics),
        'strict numeric via config validate');
      Check04(PraxoContract04HasDiagnostic(Diagnostics, 'schema',
        'CONFIG_SCHEMA_INVALID'), 'strict numeric ' + Fields[FieldIndex] +
        '/' + NumericTokens[TokenIndex]);
    end;
  for TokenIndex := 0 to High(NonFiniteTokens) do
  begin
    Definition := Minimal04Document(nil);
    Raw := Definition.AsJSON;
    Definition.Free;
    Injected := '"extensions":[{"id":"middleware.test.v1",' +
      '"config":{"nested":[' + NonFiniteTokens[TokenIndex] + ']}}],"agent":';
    Raw := StringReplace(Raw, '"agent" :', Injected, [rfReplaceAll]);
    Check04(not PraxoContract04ConfigValidate(Raw, False, Diagnostics),
      'nested invalid numeric rejected');
    Found := PraxoContract04HasDiagnostic(Diagnostics, 'parse',
      'CONFIG_JSON_INVALID');
    Check04(Found, 'nested invalid numeric token ' +
      NonFiniteTokens[TokenIndex]);
  end;
  OversizedText := StringOfChar(' ', 1 shl 20) + ' ';
  Check04(not PraxoContract04ConfigValidate(OversizedText, False,
    Diagnostics), 'oversized input rejected');
  Check04(PraxoContract04HasDiagnostic(Diagnostics, 'parse',
    'CONFIG_JSON_TOO_LARGE'), 'bounded UTF-8 input');
end;

procedure RunSpec04LifecycleSuite;
var
  Tests: Integer;
begin
  Tests := 0;
  TestPartialRollback;
  Inc(Tests);
  TestExtensionActivationCleanup;
  Inc(Tests);
  TestUnsupportedExtensionPreflight;
  Inc(Tests);
  TestBorrowedAndRepeatedRelease;
  Inc(Tests);
  TestBoundedOpenTimeout;
  Inc(Tests);
  TestBoundedTeardown;
  Inc(Tests);
  TestAssemblyToolIdentitySnapshot;
  Inc(Tests);
  TestStrictNumeric;
  Inc(Tests);
  WriteLn('SPEC04 config lifecycle/strictness tests=', Tests, ' passed');
end;

end.
