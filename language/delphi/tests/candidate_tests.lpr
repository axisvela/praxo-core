program candidate_tests;
{$mode objfpc}{$H+}

uses SysUtils, fpjson, praxo, praxo_agent, praxo_candidate, praxo_candidate_types,
  praxo_candidate_errors, praxo_candidate_runtime;

type
  TTestHost = class(TPraxoAgentHost)
  public
    Script: TJSONArray;
    Events: TJSONArray;
    FailedData: TJSONObject;
    Next, Invocations, GenerateCalls: Integer;
    FailModel, FailTool, FailCompleted, FailFailed: Boolean;
    ModelErrorCode, ToolErrorCode: UTF8String;
    constructor Create;
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
    procedure EmitEvent(const EventType: UTF8String; Data: TJSONObject); override;
  end;

  TDeltaConsumer = class
  public
    Fail: Boolean;
    procedure Deliver(const Delta: UTF8String);
  end;

  TOptionsMutator = class
  public
    Target: ^TPraxoCandidateOptions;
    RemovePolicy, WidenScope: Boolean;
    function Invoke(const Messages: TJSONArray; OnDelta: TPraxoAgentDeltaHook;
      const Next: TPraxoModelInvoke): TJSONObject;
  end;

  TFailureInfo = record
    Code, Category, Operation, Native: UTF8String;
    HasNative: Boolean;
  end;

  TBoundTool = class
  public
    Name, Version: UTF8String;
    Calls: Integer;
    constructor Create(const AName, AVersion: UTF8String);
  end;

  TBindingHost = class(TTestHost)
  public
    Current: TBoundTool;
    Original, Replacement: TBoundTool;
    ResolvedCalls: Integer;
    constructor Create;
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function ResolveTool(const Name: UTF8String): TObject; override;
    function InvokeTool(Instance: TObject; const Name: UTF8String;
      Arguments: TJSONObject): TJSONData; override;
  end;

constructor TTestHost.Create;
begin
  inherited Create;
  Events := TJSONArray.Create;
end;

destructor TTestHost.Destroy;
begin
  if FailedData <> nil then FailedData.Free;
  if Script <> nil then Script.Free;
  Events.Free;
  inherited Destroy;
end;

function TTestHost.Generate(Messages: TJSONArray): TJSONObject;
begin
  Inc(GenerateCalls);
  if ModelErrorCode <> '' then
    raise EPraxoAgent.CreateCode(ModelErrorCode, ModelErrorCode);
  if FailModel then
    raise Exception.Create('model failure');
  if Next >= Script.Count then
    raise Exception.Create('script exhausted');
  Result := TJSONObject(Script.Items[Next].Clone);
  Inc(Next);
end;

function TTestHost.Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
begin
  Inc(Invocations);
  if ToolErrorCode <> '' then
    raise EPraxoAgent.CreateCode(ToolErrorCode, ToolErrorCode);
  if FailTool then
    raise Exception.Create('tool failure');
  Result := Arguments.Clone;
end;

procedure TTestHost.Emit(const EventType: UTF8String);
begin
  Events.Add(EventType);
end;

procedure TTestHost.EmitEvent(const EventType: UTF8String; Data: TJSONObject);
begin
  Events.Add(EventType);
  if EventType = 'run.failed' then
  begin
    if FailedData <> nil then
      FailedData.Free;
    if Data <> nil then
      FailedData := TJSONObject(Data.Clone)
    else
      FailedData := nil;
    if FailFailed then
      raise Exception.Create('failed sink');
  end;
  if (EventType = 'run.completed') and FailCompleted then
    raise Exception.Create('completed sink');
end;

constructor TBoundTool.Create(const AName, AVersion: UTF8String);
begin
  inherited Create;
  Name := AName;
  Version := AVersion;
end;

constructor TBindingHost.Create;
begin
  inherited Create;
  Original := TBoundTool.Create('echo', 'original');
  Replacement := TBoundTool.Create('echo', 'replacement');
  Current := Original;
end;

destructor TBindingHost.Destroy;
begin
  Original.Free;
  Replacement.Free;
  inherited Destroy;
end;

function TBindingHost.Generate(Messages: TJSONArray): TJSONObject;
begin
  Result := inherited Generate(Messages);
  if GenerateCalls = 1 then
    Current := Replacement;
end;

function TBindingHost.ResolveTool(const Name: UTF8String): TObject;
begin
  Inc(ResolvedCalls);
  Result := Current;
end;

function TBindingHost.InvokeTool(Instance: TObject; const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
var
  Tool: TBoundTool;
begin
  Tool := TBoundTool(Instance);
  Inc(Tool.Calls);
  Result := PraxoParseJSON('"' + Tool.Version + '"');
end;

procedure TDeltaConsumer.Deliver(const Delta: UTF8String);
begin
  if Fail then
    raise Exception.Create('consumer boom');
end;

function TOptionsMutator.Invoke(const Messages: TJSONArray;
  OnDelta: TPraxoAgentDeltaHook; const Next: TPraxoModelInvoke): TJSONObject;
begin
  if RemovePolicy then
  begin
    Target^.Policy := nil;
    Target^.AllowWithoutPolicy := True;
    Target^.RequirePolicy := False;
  end;
  if WidenScope then
  begin
    Target^.HasToolScope := False;
    Target^.AllowAllRegisteredTools := True;
    SetLength(Target^.RegisteredTools, 1);
    Target^.RegisteredTools[0] := 'evil';
  end;
  Result := Next(Messages, OnDelta);
end;

function AllowPolicy(const Kind: UTF8String): Boolean;
begin
  Result := True;
end;

function DenyPolicy(const Kind: UTF8String): Boolean;
begin
  Result := False;
end;

function DenyToolPolicy(const Kind: UTF8String): Boolean;
begin
  Result := Kind <> 'tool.invoke';
end;

function RaisePolicy(const Kind: UTF8String): Boolean;
begin
  Result := False;
  raise Exception.Create('policy boom');
end;

procedure Check(Condition: Boolean; const Detail: UTF8String);
begin
  if not Condition then
    raise Exception.Create(Detail);
end;

function NewHost(const ScriptText: UTF8String): TTestHost;
begin
  Result := TTestHost.Create;
  Result.Script := TJSONArray(PraxoParseJSON(ScriptText));
end;

procedure InitFailure(out Info: TFailureInfo);
begin
  Info.Code := '';
  Info.Category := '';
  Info.Operation := '';
  Info.Native := '';
  Info.HasNative := False;
end;

procedure InitResult(out R: TPraxoAgentResult);
begin
  R.Output := '';
  R.Steps := 0;
  R.InputTokens := 0;
  R.OutputTokens := 0;
  R.Messages := nil;
end;

procedure RunCandidate(Host: TTestHost; const Options: TPraxoCandidateOptions;
  out R: TPraxoAgentResult; out Info: TFailureInfo);
begin
  InitResult(R);
  InitFailure(Info);
  try
    R := PraxoCandidateRun(Host, 'test', Options);
  except
    on E: EPraxoCandidateFailure do
    begin
      Info.Code := E.Code;
      Info.Category := E.Category;
      Info.Operation := E.Operation;
      Info.HasNative := E.NativeCause <> nil;
      if Info.HasNative then
        Info.Native := E.NativeCause.Message;
    end;
    on E: Exception do
      Info.Code := 'UNCAUGHT:' + E.ClassName;
  end;
end;

procedure FreeResult(var R: TPraxoAgentResult);
begin
  if R.Messages <> nil then
    R.Messages.Free;
  R.Messages := nil;
end;

function EventPresent(Host: TTestHost; const Name: UTF8String): Boolean;
var
  I: Integer;
begin
  for I := 0 to Host.Events.Count - 1 do
    if Host.Events.Items[I].AsString = Name then
      Exit(True);
  Result := False;
end;

procedure SetScript(Host: TTestHost; const ScriptText: UTF8String);
begin
  if Host.Script <> nil then
    Host.Script.Free;
  Host.Script := TJSONArray(PraxoParseJSON(ScriptText));
  Host.Next := 0;
  Host.GenerateCalls := 0;
  Host.Invocations := 0;
end;

procedure TestMissingPolicy;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_REQUIRED', 'missing policy code: ' + Info.Code);
    Check(Info.Category = 'configuration', 'missing policy category');
    Check(Info.Operation = 'run.validate', 'missing policy operation');
    Check(Host.GenerateCalls = 0, 'missing policy must not call model');
    Check(Host.Events.Count = 0, 'missing policy must not emit events');
  finally
    Host.Free;
  end;
  Writeln('candidate missing policy passed');
end;

procedure TestEmptyScopeAllowed;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    Check(Info.Code = '', 'empty scope code: ' + Info.Code);
    Check(R.Output = 'ok', 'empty scope output');
    Check(Host.GenerateCalls = 1, 'empty scope model calls');
    Check(Host.Invocations = 0, 'empty scope invocations');
    Check(EventPresent(Host, 'run.completed'), 'empty scope completion');
    FreeResult(R);
    SetScript(Host, '[{"content":"ok"}]');
    Options.RequireToolScope := True;
    RunCandidate(Host, Options, R, Info);
    Check(Info.Code = '', 'required empty scope code: ' + Info.Code);
    Check(R.Output = 'ok', 'required empty scope output');
    FreeResult(R);
  finally
    Host.Free;
  end;
  Writeln('candidate explicit empty scope passed');
end;

procedure TestAllowAllRegisteredRun;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}}]},{"content":"done"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.AllowAllRegisteredTools := True;
    SetLength(Options.RegisteredTools, 1);
    Options.RegisteredTools[0] := 'a';
    RunCandidate(Host, Options, R, Info);
    Check(Info.Code = '', 'all-registered code: ' + Info.Code);
    Check(R.Output = 'done', 'all-registered output');
    Check(Host.Invocations = 1, 'all-registered invocation');
    FreeResult(R);
    SetScript(Host, '[{"content":"","toolCalls":[{"id":"1","name":"b","arguments":{}}]},{"content":"done"}]');
    SetLength(Options.RegisteredTools, 1);
    Options.RegisteredTools[0] := 'b';
    RunCandidate(Host, Options, R, Info);
    Check(Info.Code = '', 'all-registered refresh code: ' + Info.Code);
    Check(Host.Invocations = 1, 'all-registered refresh invocation');
    FreeResult(R);
  finally
    Host.Free;
  end;
  Writeln('candidate all-registered run passed');
end;

procedure TestOptOutOverrides;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.RequirePolicy := True;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_REQUIRED', 'require policy overrides opt-out: ' + Info.Code);

    Options := PraxoCandidateOptionsNew;
    Options.Policy := @AllowPolicy;
    Options.AllowAllRegisteredTools := True;
    Options.RequireToolScope := True;
    SetLength(Options.RegisteredTools, 1);
    Options.RegisteredTools[0] := 'a';
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_TOOL_SCOPE_REQUIRED', 'require scope overrides opt-out: ' + Info.Code);

    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.AllowAllRegisteredTools := True;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_INVALID_OPTIONS', 'scope conflict code: ' + Info.Code);
    Check(Host.GenerateCalls = 0, 'override paths must not call model');
  finally
    Host.Free;
  end;
  Writeln('candidate opt-out overrides passed');
end;

procedure TestRetainedGovernance;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  Mutator: TOptionsMutator;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}}]},{"content":"done"}]');
  Mutator := TOptionsMutator.Create;
  try
    Options := PraxoCandidateOptionsNew;
    Options.Policy := @DenyToolPolicy;
    Options.HasToolScope := True;
    SetLength(Options.AllowedTools, 1);
    Options.AllowedTools[0] := 'a';
    Mutator.Target := @Options;
    Mutator.RemovePolicy := True;
    SetLength(Options.ModelMiddleware, 1);
    Options.ModelMiddleware[0] := @Mutator.Invoke;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(not Assigned(Options.Policy), 'retained policy mutation applied');
    Check(Options.AllowWithoutPolicy, 'retained policy opt-out mutation applied');
    Check(Info.Code = 'AGENT_POLICY_DENIED', 'retained policy enforced: ' + Info.Code);
    Check(Info.Operation = 'policy.authorize', 'retained policy operation');
    Check(Host.Invocations = 0, 'retained policy must block tool');

    SetScript(Host, '[{"content":"","toolCalls":[{"id":"1","name":"evil","arguments":{}}]},{"content":"done"}]');
    Mutator.RemovePolicy := False;
    Mutator.WidenScope := True;
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    SetLength(Options.AllowedTools, 1);
    Options.AllowedTools[0] := 'a';
    SetLength(Options.RegisteredTools, 1);
    Options.RegisteredTools[0] := 'a';
    Mutator.Target := @Options;
    SetLength(Options.ModelMiddleware, 1);
    Options.ModelMiddleware[0] := @Mutator.Invoke;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(not Options.HasToolScope, 'retained scope mutation applied');
    Check(Options.AllowAllRegisteredTools, 'retained all-tools mutation applied');
    Check(Info.Code = 'AGENT_TOOL_NOT_ALLOWED', 'retained scope frozen: ' + Info.Code);
    Check(Info.Operation = 'tool.authorize', 'retained scope operation');
    Check(Host.Invocations = 0, 'retained scope must block widened tool');
  finally
    Mutator.Free;
    Host.Free;
  end;
  Writeln('candidate retained governance passed');
end;

procedure TestDirectRuntimeValidation;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    InitResult(R);
    InitFailure(Info);
    try
      R := PraxoCandidateRunEffective(Host, 'test', Options);
    except
      on E: EPraxoCandidateFailure do
      begin
        Info.Code := E.Code;
        Info.Category := E.Category;
        Info.Operation := E.Operation;
      end;
    end;
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_REQUIRED', 'direct runtime policy code: ' + Info.Code);
    Check(Info.Category = 'configuration', 'direct runtime policy category');
    Check(Info.Operation = 'run.validate', 'direct runtime policy operation');
    Check(Host.GenerateCalls = 0, 'direct runtime policy must not call model');
    Check(Host.Events.Count = 0, 'direct runtime policy must not emit events');
  finally
    Host.Free;
  end;
  Writeln('candidate direct runtime validation passed');
end;

procedure TestOmittedScope;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.Policy := @AllowPolicy;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_TOOL_SCOPE_REQUIRED', 'omitted scope code: ' + Info.Code);
    Check(Info.Category = 'configuration', 'omitted scope category');
    Check(Info.Operation = 'run.validate', 'omitted scope operation');
    Check(Host.GenerateCalls = 0, 'omitted scope must not call model');
  finally
    Host.Free;
  end;
  Writeln('candidate omitted scope passed');
end;

procedure TestEmptyScopeBlocksTools;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}}]}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_TOOL_NOT_ALLOWED', 'empty scope tool code: ' + Info.Code);
    Check(Info.Category = 'governance', 'empty scope tool category');
    Check(Info.Operation = 'tool.authorize', 'empty scope tool operation');
    Check(Host.Invocations = 0, 'empty scope must not invoke tool');
  finally
    Host.Free;
  end;
  Writeln('candidate empty scope blocks tools passed');
end;

procedure TestAllRegisteredSnapshot;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  Registered, Scope: TPraxoAgentStringArray;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  SetLength(Registered, 2);
  Registered[0] := 'a';
  Registered[1] := 'b';
  PraxoCandidateAllRegisteredTools(Registered, Scope);
  SetLength(Registered, 3);
  Registered[0] := 'a';
  Registered[1] := 'b';
  Registered[2] := 'c';
  Host := NewHost('[{"content":"","toolCalls":[{"id":"1","name":"c","arguments":{}}]}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    Options.AllowedTools := Scope;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Length(Scope) = 2, 'snapshot length');
    Check(Info.Code = 'AGENT_TOOL_NOT_ALLOWED', 'snapshot excludes later registration: ' + Info.Code);
    Check(Host.Invocations = 0, 'snapshot must not invoke later registration');
  finally
    Host.Free;
  end;
  SetLength(Registered, 0);
  PraxoCandidateAllRegisteredTools(Registered, Scope);
  Check(Length(Scope) = 0, 'empty snapshot length');
  Writeln('candidate all-registered snapshot passed');
end;

procedure TestRunEntryRevalidation;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    Check(Info.Code = '', 'first run code: ' + Info.Code);
    FreeResult(R);
    Options.AllowWithoutPolicy := False;
    SetScript(Host, '[{"content":"ok"}]');
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_REQUIRED', 'second run revalidation: ' + Info.Code);
    Check(Host.GenerateCalls = 0, 'revalidated run must not call model');
  finally
    Host.Free;
  end;
  Writeln('candidate run-entry revalidation passed');
end;

procedure TestEffectiveCopy;
var
  Source, Effective: TPraxoCandidateOptions;
  Code: UTF8String;
begin
  Source := PraxoCandidateOptionsNew;
  Source.AllowWithoutPolicy := True;
  Source.HasToolScope := True;
  SetLength(Source.AllowedTools, 2);
  Source.AllowedTools[0] := 'a';
  Source.AllowedTools[1] := 'b';
  Code := PraxoCandidateEffectiveOptions(Source, Effective);
  Check(Code = '', 'effective copy code: ' + Code);
  Check(Length(Effective.AllowedTools) = 2, 'effective scope length');
  Source.AllowedTools[0] := 'z';
  SetLength(Source.AllowedTools, 3);
  Source.AllowedTools[2] := 'c';
  Check(Length(Effective.AllowedTools) = 2, 'effective scope isolated length');
  Check(Effective.AllowedTools[0] = 'a', 'effective scope isolated name');
  Check(Effective.AllowedTools[1] = 'b', 'effective scope isolated second');
  Writeln('candidate effective copy passed');
end;

procedure TestIndependentOptOuts;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_TOOL_SCOPE_REQUIRED', 'policy opt-out must not disable scope: ' + Info.Code);
    Options := PraxoCandidateOptionsNew;
    Options.AllowAllRegisteredTools := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_REQUIRED', 'scope opt-out must not disable policy: ' + Info.Code);
    Check(Host.GenerateCalls = 0, 'independent opt-outs must not call model');
  finally
    Host.Free;
  end;
  Writeln('candidate independent opt-outs passed');
end;

procedure TestModelFailure;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    Host.FailModel := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_MODEL_FAILED', 'model failure code: ' + Info.Code);
    Check(Info.Category = 'model', 'model failure category');
    Check(Info.Operation = 'model.generate', 'model failure operation');
    Check(Info.HasNative and (Info.Native = 'model failure'), 'model native cause');
    Check(Host.FailedData <> nil, 'model failure projection');
    Check(Host.FailedData.Count = 3, 'model failure projection field count');
    Check(Host.FailedData.Find('message') = nil, 'model failure projection excludes message');
    Check(Host.FailedData.Get('code', '') = 'AGENT_MODEL_FAILED', 'model failure projection code');
    Check(Host.FailedData.Get('category', '') = 'model', 'model failure projection category');
    Check(Host.FailedData.Get('operation', '') = 'model.generate', 'model failure projection operation');
  finally
    Host.Free;
  end;
  Writeln('candidate model failure passed');
end;

procedure TestPolicyBoundaries;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.Policy := @RaisePolicy;
    Options.HasToolScope := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_FAILED', 'policy failure code: ' + Info.Code);
    Check(Info.Category = 'governance', 'policy failure category');
    Check(Info.Operation = 'policy.authorize', 'policy failure operation');
    Check(Info.HasNative and (Info.Native = 'policy boom'), 'policy native cause');

    SetScript(Host, '[{"content":"ok"}]');
    Options.Policy := @DenyPolicy;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_POLICY_DENIED', 'policy denial code: ' + Info.Code);
    Check(Info.Category = 'governance', 'policy denial category');
    Check(Info.Operation = 'policy.authorize', 'policy denial operation');
    Check(Host.GenerateCalls = 0, 'policy denial must not call model');
  finally
    Host.Free;
  end;
  Writeln('candidate policy boundaries passed');
end;

procedure TestToolFailures;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}}]}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    SetLength(Options.AllowedTools, 1);
    Options.AllowedTools[0] := 'a';
    Host.FailTool := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'TOOL_INVOCATION_FAILED', 'tool failure code: ' + Info.Code);
    Check(Info.Category = 'tool', 'tool failure category');
    Check(Info.Operation = 'tool.invoke', 'tool failure operation');
    Check(Info.HasNative and (Info.Native = 'tool failure'), 'tool native cause');

    SetScript(Host, '[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}}]}]');
    Host.FailTool := False;
    Host.ToolErrorCode := 'AGENT_CANCELLED';
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_CANCELLED', 'trusted identity code: ' + Info.Code);
    Check(Info.Category = 'lifecycle', 'trusted identity category');
    Check(Info.Operation = 'tool.invoke', 'trusted identity operation');

    SetScript(Host, '[{"content":"","toolCalls":[{"id":"1","name":"a","arguments":{}}]}]');
    Host.ToolErrorCode := 'SMOKE_UNKNOWN';
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'TOOL_INVOCATION_FAILED', 'unknown remote fallback: ' + Info.Code);
  finally
    Host.Free;
  end;
  Writeln('candidate tool failures passed');
end;

procedure TestStreamingBoundaries;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  Consumer: TDeltaConsumer;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Consumer := TDeltaConsumer.Create;
  Host := NewHost('[{"content":"hello"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    Options.StreamingSupported := False;
    Options.OnDelta := @Consumer.Deliver;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'MODEL_OPERATION_UNSUPPORTED', 'unsupported streaming code: ' + Info.Code);
    Check(Info.Category = 'model', 'unsupported streaming category');
    Check(Info.Operation = 'model.stream', 'unsupported streaming operation');
    Check(Host.GenerateCalls = 0, 'unsupported streaming must not call model');

    SetScript(Host, '[{"content":"hello"}]');
    Consumer.Fail := True;
    Options.StreamingSupported := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'STREAM_DELIVERY_FAILED', 'stream delivery code: ' + Info.Code);
    Check(Info.Category = 'transport', 'stream delivery category');
    Check(Info.Operation = 'stream.deliver', 'stream delivery operation');
    Check(Info.HasNative and (Info.Native = 'consumer boom'), 'stream delivery native cause');
    Check(Host.GenerateCalls = 1, 'stream delivery provider call');
    Check(Info.Code <> 'MODEL_OPERATION_UNSUPPORTED', 'delivery is not unsupported streaming');
  finally
    Host.Free;
    Consumer.Free;
  end;
  Writeln('candidate streaming boundaries passed');
end;

procedure TestCompletionDelivery;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    Host.FailCompleted := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'SINK_DELIVERY_FAILED', 'completion delivery code: ' + Info.Code);
    Check(Info.Category = 'transport', 'completion delivery category');
    Check(Info.Operation = 'sink.emit', 'completion delivery operation');
    Check(not EventPresent(Host, 'run.failed'), 'completion delivery must not emit run.failed');
  finally
    Host.Free;
  end;
  Writeln('candidate completion delivery passed');
end;

procedure TestFailedSinkPrecedence;
var
  Host: TTestHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := NewHost('[{"content":"ok"}]');
  try
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    Host.FailModel := True;
    Host.FailFailed := True;
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = 'AGENT_MODEL_FAILED', 'primary failure preserved: ' + Info.Code);
    Check(Info.HasNative and (Info.Native = 'model failure'), 'primary native cause preserved');
    Check(Host.FailedData <> nil, 'primary projection retained');
    Check(Host.FailedData.Get('code', '') = 'AGENT_MODEL_FAILED', 'primary projection code');
  finally
    Host.Free;
  end;
  Writeln('candidate failed sink precedence passed');
end;

procedure TestToolBinding;
var
  Host: TBindingHost;
  Options: TPraxoCandidateOptions;
  R: TPraxoAgentResult;
  Info: TFailureInfo;
begin
  Host := TBindingHost.Create;
  try
    SetScript(Host, '[{"content":"","toolCalls":[{"id":"1","name":"echo","arguments":{}}]},{"content":"done"}]');
    Options := PraxoCandidateOptionsNew;
    Options.AllowWithoutPolicy := True;
    Options.HasToolScope := True;
    SetLength(Options.AllowedTools, 1);
    Options.AllowedTools[0] := 'echo';
    RunCandidate(Host, Options, R, Info);
    FreeResult(R);
    Check(Info.Code = '', 'tool binding code: ' + Info.Code);
    Check(R.Output = 'done', 'tool binding output');
    Check(Host.ResolvedCalls = 1, 'tool binding resolve calls');
    Check(Host.Original.Calls = 1, 'tool binding original calls');
    Check(Host.Replacement.Calls = 0, 'tool binding replacement calls');
  finally
    Host.Free;
  end;
  Writeln('candidate tool binding passed');
end;

procedure TestProjectionUnknown;
var
  E: Exception;
  Data: TJSONObject;
begin
  E := Exception.Create('opaque');
  try
    Data := PraxoCandidateProject(E);
    try
      Check(Data.Get('code', '') = 'EXECUTION_INTERNAL', 'unknown projection code');
      Check(Data.Get('category', '') = 'internal', 'unknown projection category');
      Check(Data.Get('operation', '') = 'run.execute', 'unknown projection operation');
      Check(Data.Count = 3, 'unknown projection field count');
    finally
      Data.Free;
    end;
  finally
    E.Free;
  end;
  Writeln('candidate unknown projection passed');
end;

begin
  TestMissingPolicy;
  TestEmptyScopeAllowed;
  TestOmittedScope;
  TestEmptyScopeBlocksTools;
  TestAllRegisteredSnapshot;
  TestAllowAllRegisteredRun;
  TestRunEntryRevalidation;
  TestEffectiveCopy;
  TestIndependentOptOuts;
  TestOptOutOverrides;
  TestRetainedGovernance;
  TestDirectRuntimeValidation;
  TestModelFailure;
  TestPolicyBoundaries;
  TestToolFailures;
  TestStreamingBoundaries;
  TestCompletionDelivery;
  TestFailedSinkPrecedence;
  TestToolBinding;
  TestProjectionUnknown;
  Writeln('Delphi candidate tests passed');
end.
