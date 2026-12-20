unit praxo_candidate_errors;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson, praxo_agent, praxo_execution;

type
  TPraxoCandidateClass = record
    Code: UTF8String;
    Category: UTF8String;
    Operation: UTF8String;
  end;

  EPraxoCandidateFailure = class(EPraxoExecutionError)
  private
    FCategory: UTF8String;
    FOperation: UTF8String;
    FNativeCause: Exception;
  public
    constructor CreateAt(const ACode, ACategory, AOperation, AMessage: UTF8String;
      ANativeCause: Exception = nil);
    destructor Destroy; override;
    function Projection: TJSONObject;
    function DetachNativeCause: Exception;
    property Category: UTF8String read FCategory;
    property Operation: UTF8String read FOperation;
    property NativeCause: Exception read FNativeCause;
  end;

function PraxoCandidateProject(E: Exception): TJSONObject;
function PraxoCandidateClassify(E: Exception; const Operation: UTF8String): TPraxoCandidateClass;
procedure PraxoCandidateFailCode(const Code, Category, Operation, MessageText: UTF8String);
procedure PraxoCandidateFailAt(E: Exception; const Operation: UTF8String);
function PraxoCandidateAttachSecondary(Primary, Secondary: Exception): Exception;
function PraxoCandidateSecondaryCount(E: Exception): Integer;
function PraxoCandidateSecondaryError(E: Exception; Index: Integer): Exception;

implementation

type
  TKnownClass = record
    Code: UTF8String;
    Category: UTF8String;
    Operation: UTF8String;
  end;
  TMultiClass = record
    Code: UTF8String;
    Operations: UTF8String;
  end;
  TFallbackClass = record
    Operation: UTF8String;
    Code: UTF8String;
    Category: UTF8String;
  end;

const
  KnownClasses: array[0..62] of TKnownClass = (
    (Code: 'AGENT_MODEL_REQUIRED'; Category: 'configuration'; Operation: 'run.validate'),
    (Code: 'AGENT_POLICY_REQUIRED'; Category: 'configuration'; Operation: 'run.validate'),
    (Code: 'AGENT_TOOL_SCOPE_REQUIRED'; Category: 'configuration'; Operation: 'run.validate'),
    (Code: 'AGENT_INVALID_OPTIONS'; Category: 'configuration'; Operation: 'run.validate'),
    (Code: 'AGENT_POLICY_DENIED'; Category: 'governance'; Operation: 'policy.authorize'),
    (Code: 'AGENT_TOOL_NOT_ALLOWED'; Category: 'governance'; Operation: 'tool.authorize'),
    (Code: 'AGENT_TOOL_NOT_SELECTED'; Category: 'governance'; Operation: 'tool.authorize'),
    (Code: 'AGENT_INTERRUPT_UNHANDLED'; Category: 'configuration'; Operation: 'approval.decide'),
    (Code: 'AGENT_INTERRUPT_DECISION_INVALID'; Category: 'governance'; Operation: 'approval.decide'),
    (Code: 'TOOL_NOT_FOUND'; Category: 'tool'; Operation: 'tool.resolve'),
    (Code: 'TOOL_RESULT'; Category: 'tool'; Operation: 'tool.result'),
    (Code: 'AGENT_MAX_STEPS'; Category: 'resource'; Operation: 'run.execute'),
    (Code: 'AGENT_MAX_TOKENS'; Category: 'resource'; Operation: 'run.execute'),
    (Code: 'AGENT_CONTEXT_BUDGET'; Category: 'resource'; Operation: 'context.prepare'),
    (Code: 'AGENT_TOOL_CALL_LIMIT'; Category: 'resource'; Operation: 'tool.invoke'),
    (Code: 'AGENT_SUBAGENT_UPDATE_UNSUPPORTED'; Category: 'lifecycle'; Operation: 'subagent.update'),
    (Code: 'AGENT_RUBRIC_FAILED'; Category: 'governance'; Operation: 'evaluation.grade'),
    (Code: 'CHECKPOINT_TYPE_NOT_ALLOWED'; Category: 'governance'; Operation: 'checkpoint.decode'),
    (Code: 'HTTP_BODY_TOO_LARGE'; Category: 'resource'; Operation: 'http.read'),
    (Code: 'PLUGIN_NOT_ACTIVE'; Category: 'lifecycle'; Operation: 'plugin.transition'),
    (Code: 'PLUGIN_INVALID_TRANSITION'; Category: 'lifecycle'; Operation: 'plugin.transition'),
    (Code: 'PLUGIN_DRAIN_TIMEOUT'; Category: 'lifecycle'; Operation: 'plugin.drain'),
    (Code: 'PLUGIN_DRAIN_CANCELED'; Category: 'lifecycle'; Operation: 'plugin.drain'),
    (Code: 'PLUGIN_INFLIGHT_UNDERFLOW'; Category: 'internal'; Operation: 'plugin.release'),
    (Code: 'AGENT_ABORTED'; Category: 'lifecycle'; Operation: 'run.execute'),
    (Code: 'AGENT_MIDDLEWARE'; Category: 'internal'; Operation: 'middleware.invoke'),
    (Code: 'AGENT_OFFLOAD'; Category: 'internal'; Operation: 'tool.result'),
    (Code: 'PRAXO_ERROR'; Category: 'internal'; Operation: 'run.execute'),
    (Code: 'CHECKPOINT_ERROR'; Category: 'lifecycle'; Operation: 'checkpoint.store'),
    (Code: 'PLUGIN_INVALID_MANIFEST'; Category: 'configuration'; Operation: 'plugin.validate'),
    (Code: 'MCP_ERROR'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_PROTOCOL'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_TRANSPORT'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_HANDSHAKE'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_PAGINATION'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_DUPLICATE_TOOL'; Category: 'configuration'; Operation: 'mcp.call'),
    (Code: 'MCP_TOOL_ERROR'; Category: 'tool'; Operation: 'mcp.call'),
    (Code: 'MCP_RPC'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_TIMEOUT'; Category: 'transport'; Operation: 'mcp.call'),
    (Code: 'MCP_CLOSED'; Category: 'lifecycle'; Operation: 'mcp.call'),
    (Code: 'MCP_CANCELLED'; Category: 'lifecycle'; Operation: 'mcp.call'),
    (Code: 'AGENT_POLICY_FAILED'; Category: 'governance'; Operation: 'policy.authorize'),
    (Code: 'TOOL_ARGUMENTS_INVALID'; Category: 'tool'; Operation: 'tool.validate'),
    (Code: 'TOOL_INVOCATION_FAILED'; Category: 'tool'; Operation: 'tool.invoke'),
    (Code: 'MIDDLEWARE_FAILED'; Category: 'internal'; Operation: 'middleware.invoke'),
    (Code: 'HOOK_FAILED'; Category: 'internal'; Operation: 'hook.invoke'),
    (Code: 'SINK_DELIVERY_FAILED'; Category: 'transport'; Operation: 'sink.emit'),
    (Code: 'STREAM_DELIVERY_FAILED'; Category: 'transport'; Operation: 'stream.deliver'),
    (Code: 'EXECUTION_CLEANUP_FAILED'; Category: 'lifecycle'; Operation: 'run.cleanup'),
    (Code: 'EXECUTION_INTERNAL'; Category: 'internal'; Operation: 'run.execute'),
    (Code: 'MODEL_CONFIG'; Category: 'configuration'; Operation: 'run.validate'),
    (Code: 'MODEL_STREAM'; Category: 'model'; Operation: 'model.stream'),
    (Code: 'AGENT_STREAM'; Category: 'lifecycle'; Operation: ''),
    (Code: 'AGENT_MODEL_FAILED'; Category: 'model'; Operation: ''),
    (Code: 'AGENT_DEADLINE_EXCEEDED'; Category: 'lifecycle'; Operation: ''),
    (Code: 'AGENT_MODEL_CALL_LIMIT'; Category: 'resource'; Operation: ''),
    (Code: 'AGENT_STRUCTURED_OUTPUT'; Category: 'model'; Operation: ''),
    (Code: 'AGENT_CANCELLED'; Category: 'lifecycle'; Operation: ''),
    (Code: 'POLICY_ERROR'; Category: 'governance'; Operation: ''),
    (Code: 'AGENT_APPROVAL_DENIED'; Category: 'governance'; Operation: ''),
    (Code: 'MODEL_HTTP'; Category: 'transport'; Operation: ''),
    (Code: 'MODEL_RESPONSE'; Category: 'model'; Operation: ''),
    (Code: 'MODEL_OPERATION_UNSUPPORTED'; Category: 'model'; Operation: '')
  );
  MultiClasses: array[0..10] of TMultiClass = (
    (Code: 'AGENT_STREAM'; Operations: 'model.stream;stream.deliver'),
    (Code: 'AGENT_MODEL_FAILED'; Operations: 'model.generate;model.stream'),
    (Code: 'AGENT_DEADLINE_EXCEEDED'; Operations: 'run.execute;model.generate;model.stream;tool.invoke'),
    (Code: 'AGENT_MODEL_CALL_LIMIT'; Operations: 'model.generate;model.stream'),
    (Code: 'AGENT_STRUCTURED_OUTPUT'; Operations: 'model.generate;model.stream;middleware.invoke'),
    (Code: 'AGENT_CANCELLED'; Operations: 'run.execute;model.generate;model.stream;tool.invoke'),
    (Code: 'POLICY_ERROR'; Operations: 'policy.authorize;run.validate'),
    (Code: 'AGENT_APPROVAL_DENIED'; Operations: 'approval.decide;tool.authorize'),
    (Code: 'MODEL_HTTP'; Operations: 'model.generate;model.stream'),
    (Code: 'MODEL_RESPONSE'; Operations: 'model.generate;model.stream'),
    (Code: 'MODEL_OPERATION_UNSUPPORTED'; Operations: 'model.generate;model.stream')
  );
  FallbackClasses: array[0..10] of TFallbackClass = (
    (Operation: 'run.validate'; Code: 'AGENT_INVALID_OPTIONS'; Category: 'configuration'),
    (Operation: 'policy.authorize'; Code: 'AGENT_POLICY_FAILED'; Category: 'governance'),
    (Operation: 'model.generate'; Code: 'AGENT_MODEL_FAILED'; Category: 'model'),
    (Operation: 'model.stream'; Code: 'AGENT_MODEL_FAILED'; Category: 'model'),
    (Operation: 'tool.resolve'; Code: 'TOOL_NOT_FOUND'; Category: 'tool'),
    (Operation: 'tool.invoke'; Code: 'TOOL_INVOCATION_FAILED'; Category: 'tool'),
    (Operation: 'tool.result'; Code: 'TOOL_RESULT'; Category: 'tool'),
    (Operation: 'middleware.invoke'; Code: 'MIDDLEWARE_FAILED'; Category: 'internal'),
    (Operation: 'hook.invoke'; Code: 'HOOK_FAILED'; Category: 'internal'),
    (Operation: 'sink.emit'; Code: 'SINK_DELIVERY_FAILED'; Category: 'transport'),
    (Operation: 'stream.deliver'; Code: 'STREAM_DELIVERY_FAILED'; Category: 'transport')
  );

constructor EPraxoCandidateFailure.CreateAt(const ACode, ACategory, AOperation, AMessage: UTF8String;
  ANativeCause: Exception);
begin
  inherited CreateCode(ACode, AMessage);
  FCategory := ACategory;
  FOperation := AOperation;
  FNativeCause := ANativeCause;
end;

destructor EPraxoCandidateFailure.Destroy;
begin
  if FNativeCause <> nil then
    FNativeCause.Free;
  inherited Destroy;
end;

function EPraxoCandidateFailure.Projection: TJSONObject;
begin
  Result := TJSONObject.Create;
  Result.Add('code', Code);
  Result.Add('category', FCategory);
  Result.Add('operation', FOperation);
end;

function EPraxoCandidateFailure.DetachNativeCause: Exception;
begin
  Result := FNativeCause;
  FNativeCause := nil;
end;

function FindKnown(const Code: UTF8String; out Category, Operation: UTF8String): Boolean;
var
  I: Integer;
begin
  for I := Low(KnownClasses) to High(KnownClasses) do
    if KnownClasses[I].Code = Code then
    begin
      Category := KnownClasses[I].Category;
      Operation := KnownClasses[I].Operation;
      Exit(True);
    end;
  Category := '';
  Operation := '';
  Result := False;
end;

function MultiAllows(const Code, Operation: UTF8String): Boolean;
var
  I: Integer;
begin
  for I := Low(MultiClasses) to High(MultiClasses) do
    if MultiClasses[I].Code = Code then
      Exit(Pos(';' + Operation + ';', ';' + MultiClasses[I].Operations + ';') > 0);
  Result := False;
end;

function FindFallback(const Operation: UTF8String; out Code, Category: UTF8String): Boolean;
var
  I: Integer;
begin
  for I := Low(FallbackClasses) to High(FallbackClasses) do
    if FallbackClasses[I].Operation = Operation then
    begin
      Code := FallbackClasses[I].Code;
      Category := FallbackClasses[I].Category;
      Exit(True);
    end;
  Code := '';
  Category := '';
  Result := False;
end;

function ClassifyError(E: Exception; const Operation: UTF8String;
  NativeCause: Exception): EPraxoCandidateFailure;
var
  Code, Category, Owner: UTF8String;
begin
  if E is EPraxoAgent then
  begin
    Code := EPraxoAgent(E).Code;
    if FindKnown(Code, Category, Owner) then
    begin
      if Owner <> '' then
        Exit(EPraxoCandidateFailure.CreateAt(Code, Category, Owner, Code, NativeCause));
      if MultiAllows(Code, Operation) then
        Exit(EPraxoCandidateFailure.CreateAt(Code, Category, Operation, Code, NativeCause));
    end;
  end;
  if FindFallback(Operation, Code, Category) then
    Result := EPraxoCandidateFailure.CreateAt(Code, Category, Operation, Code, NativeCause)
  else
    Result := EPraxoCandidateFailure.CreateAt('EXECUTION_INTERNAL', 'internal', 'run.execute',
      'EXECUTION_INTERNAL', NativeCause);
end;

function PraxoCandidateClassify(E: Exception; const Operation: UTF8String): TPraxoCandidateClass;
var
  Code, Category, Owner: UTF8String;
  Failure: EPraxoCandidateFailure;
begin
  if E is EPraxoCandidateFailure then
  begin
    Failure := EPraxoCandidateFailure(E);
    Result.Code := Failure.Code;
    Result.Category := Failure.Category;
    Result.Operation := Failure.Operation;
    Exit;
  end;
  if E is EPraxoAgent then
  begin
    Code := EPraxoAgent(E).Code;
    if FindKnown(Code, Category, Owner) then
    begin
      if Owner <> '' then
      begin
        Result.Code := Code;
        Result.Category := Category;
        Result.Operation := Owner;
        Exit;
      end;
      if MultiAllows(Code, Operation) then
      begin
        Result.Code := Code;
        Result.Category := Category;
        Result.Operation := Operation;
        Exit;
      end;
    end;
  end;
  if FindFallback(Operation, Code, Category) then
  begin
    Result.Code := Code;
    Result.Category := Category;
    Result.Operation := Operation;
    Exit;
  end;
  Result.Code := 'EXECUTION_INTERNAL';
  Result.Category := 'internal';
  Result.Operation := 'run.execute';
end;

procedure PraxoCandidateFailCode(const Code, Category, Operation, MessageText: UTF8String);
begin
  raise EPraxoCandidateFailure.CreateAt(Code, Category, Operation, MessageText);
end;

procedure PraxoCandidateFailAt(E: Exception; const Operation: UTF8String);
var
  Held: Exception;
  Classified: EPraxoCandidateFailure;
begin
  Held := Exception(AcquireExceptionObject);
  try
    Classified := ClassifyError(E, Operation, Held);
  except
    Held.Free;
    raise;
  end;
  raise Classified;
end;

function PraxoCandidateProject(E: Exception): TJSONObject;
var
  Code, Category, Owner: UTF8String;
begin
  if E is EPraxoCandidateFailure then
    Exit(EPraxoCandidateFailure(E).Projection);
  if E is EPraxoAgent then
  begin
    Code := EPraxoAgent(E).Code;
    if FindKnown(Code, Category, Owner) and (Owner <> '') then
    begin
      Result := TJSONObject.Create;
      Result.Add('code', Code);
      Result.Add('category', Category);
      Result.Add('operation', Owner);
      Exit;
    end;
  end;
  Result := TJSONObject.Create;
  Result.Add('code', 'EXECUTION_INTERNAL');
  Result.Add('category', 'internal');
  Result.Add('operation', 'run.execute');
end;

function PraxoCandidateAttachSecondary(Primary, Secondary: Exception): Exception;
begin
  Result := PraxoExecutionAttachSecondary(Primary, Secondary);
end;

function PraxoCandidateSecondaryCount(E: Exception): Integer;
begin
  Result := PraxoExecutionSecondaryCount(E);
end;

function PraxoCandidateSecondaryError(E: Exception; Index: Integer): Exception;
begin
  Result := PraxoExecutionSecondaryError(E, Index);
end;

end.
