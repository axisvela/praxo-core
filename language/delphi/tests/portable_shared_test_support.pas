unit portable_shared_test_support;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, StrUtils, fpjson, praxo, praxo_agent,
  portable_shared_parse, portable_shared_config;

type
  TPortableObject = class(TObject)
  end;

  TTestHost = class(TPraxoAgentHost)
  public
    Script: TJSONArray;
    Next, ModelCalls, Invocations: Integer;
    constructor Create(const ScriptText: UTF8String);
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

var
  ModelFactoryCalls, ToolFactoryCalls, PolicyFactoryCalls, ExtensionFactoryCalls: Integer;
  McpFactoryCalls: Integer;
  GlobalPolicyHook: TPraxoAgentPolicyHook;
  ResolvedMcp: TPraxoPortableSharedMCPServerBinding;

function McpFactory(const Id,
  BindingName: UTF8String): TPraxoPortableSharedMCPServerBinding;
function AllowAll(const Kind: UTF8String): Boolean;
function DenyTool(const Kind: UTF8String): Boolean;
procedure Check(Condition: Boolean; const Detail: String);
function ReadText(const Path: UTF8String): UTF8String;
function ProposalPath(const SpecRoot, Relative: UTF8String): UTF8String;
procedure FillBindings(out Bindings: TPraxoPortableSharedBindings;
  AllowNoPolicy: Boolean; Ceiling: Integer);
procedure ResetFactories;
procedure ReleaseLoaded(var Loaded: TPraxoPortableSharedLoadResult);

implementation

constructor TTestHost.Create(const ScriptText: UTF8String);
begin
  inherited Create;
  Script := TJSONArray(PraxoParseJSON(ScriptText));
end;

destructor TTestHost.Destroy;
begin
  Script.Free;
  inherited Destroy;
end;

function TTestHost.Generate(Messages: TJSONArray): TJSONObject;
begin
  Inc(ModelCalls);
  if Next >= Script.Count then
    raise Exception.Create('script exhausted');
  Result := TJSONObject(Script.Items[Next].Clone);
  Inc(Next);
end;

function TTestHost.Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData;
begin
  Inc(Invocations);
  Result := Arguments.Clone;
end;

procedure TTestHost.Emit(const EventType: UTF8String);
begin
end;

function ModelFactory(const Adapter, ModelName: UTF8String;
  const Hints: TPraxoPortableSharedModelHints): TObject;
begin
  Inc(ModelFactoryCalls);
  Result := TPortableObject.Create;
end;

function ToolFactory(const Name, Binding: UTF8String): TObject;
begin
  Inc(ToolFactoryCalls);
  Result := TPortableObject.Create;
end;

function PolicyFactory(const Binding: UTF8String): TPraxoAgentPolicyHook;
begin
  Inc(PolicyFactoryCalls);
  Result := GlobalPolicyHook;
end;

function ExtensionResolver(const Id: UTF8String; Config: TJSONObject): Boolean;
begin
  Inc(ExtensionFactoryCalls);
  Result := True;
end;

function McpFactory(const Id,
  BindingName: UTF8String): TPraxoPortableSharedMCPServerBinding;
begin
  Inc(McpFactoryCalls);
  Result := ResolvedMcp;
end;

function AllowAll(const Kind: UTF8String): Boolean;
begin
  Result := True;
end;

function DenyTool(const Kind: UTF8String): Boolean;
begin
  Result := Kind <> 'tool.invoke';
end;

procedure Check(Condition: Boolean; const Detail: String);
begin
  if not Condition then
    raise Exception.Create('FAILED: ' + Detail);
end;

function ReadText(const Path: UTF8String): UTF8String;
var
  Stream: TFileStream;
begin
  Stream := TFileStream.Create(Path, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, Stream.Size);
    if Stream.Size > 0 then
      Stream.ReadBuffer(Result[1], Stream.Size);
  finally
    Stream.Free;
  end;
end;

function ProposalPath(const SpecRoot, Relative: UTF8String): UTF8String;
begin
  Result := SpecRoot + PathDelim + 'proposals' + PathDelim + 'portable-config' +
    PathDelim + StringReplace(Relative, '/', PathDelim, [rfReplaceAll]);
end;

procedure FillBindings(out Bindings: TPraxoPortableSharedBindings;
  AllowNoPolicy: Boolean; Ceiling: Integer);
begin
  Bindings.Model := @ModelFactory;
  Bindings.ModelWithHints := nil;
  Bindings.Tool := @ToolFactory;
  Bindings.Policy := @PolicyFactory;
  Bindings.ResolveExtension := @ExtensionResolver;
  Bindings.ExtensionPlan := nil;
  Bindings.ExtensionInstall := nil;
  Bindings.ExtensionActivate := nil;
  Bindings.ExtensionCleanup := nil;
  Bindings.McpServer := nil;
  SetLength(Bindings.Capabilities, 0);
  SetLength(Bindings.Extensions, 0);
  Bindings.HostAllowNoPolicy := AllowNoPolicy;
  Bindings.MaxStepsCeiling := Ceiling;
end;

procedure ResetFactories;
begin
  ModelFactoryCalls := 0;
  ToolFactoryCalls := 0;
  PolicyFactoryCalls := 0;
  ExtensionFactoryCalls := 0;
  McpFactoryCalls := 0;
end;

procedure ReleaseLoaded(var Loaded: TPraxoPortableSharedLoadResult);
var
  Index: Integer;
begin
  if Loaded.Model <> nil then
    FreeAndNil(Loaded.Model);
  for Index := 0 to High(Loaded.Tools) do
    Loaded.Tools[Index].Instance.Free;
  SetLength(Loaded.Tools, 0);
end;

end.
