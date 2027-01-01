unit praxo_candidate_runtime;
{$mode objfpc}{$H+}

interface

uses praxo_agent, praxo_candidate_types;

function PraxoCandidateRunEffective(Host: TPraxoAgentHost; const Prompt: UTF8String;
  Options: TPraxoCandidateOptions): TPraxoAgentResult;

implementation

uses SysUtils, fpjson, praxo, praxo_execution, praxo_candidate_errors, praxo_candidate_controls, praxo_candidate_model, praxo_candidate_context, praxo_lifecycle;

procedure FailCode(const Code, Category, Operation: UTF8String);
begin
  raise EPraxoCandidateFailure.CreateAt(Code, Category, Operation, Code);
end;

function ModelString(Obj: TJSONObject; const Name, Operation: UTF8String): UTF8String;
begin
  Result := PraxoCandidateModelString(Obj, Name, Operation);
end;

function ModelTokens(Obj: TJSONObject; const Name, Operation: UTF8String): Int64;
begin
  Result := PraxoCandidateModelTokens(Obj, Name, Operation);
end;

function AllowedTool(const Name: UTF8String; const Tools: TPraxoAgentStringArray): Boolean;
var
  I: Integer;
begin
  for I := Low(Tools) to High(Tools) do
    if Tools[I] = Name then
      Exit(True);
  Result := False;
end;


procedure RewriteHistoryCall(Assistant: TJSONObject; Index: Integer;
  Call: TPraxoEffectiveCall);
var
  Calls: TJSONArray;
  Obj: TJSONObject;
  V: TJSONData;
begin
  V := Assistant.Find('toolCalls');
  if (V = nil) or (V.JSONType <> jtArray) then
    Exit;
  Calls := TJSONArray(V);
  if (Index < 0) or (Index >= Calls.Count) then
    Exit;
  Obj := TJSONObject(Calls.Items[Index]);
  Obj.Strings['id'] := Call.Id;
  Obj.Strings['name'] := Call.Name;
  Obj.Delete('arguments');
  Obj.Add('arguments', Call.Arguments.Clone);
end;

procedure AddToolMessage(Messages: TJSONArray; const Id, Encoded: UTF8String);
var
  Message: TJSONObject;
begin
  Message := TJSONObject.Create;
  Message.Add('role', 'tool');
  Message.Add('toolId', Id);
  Message.Add('content', Encoded);
  Messages.Add(Message);
end;

procedure ExecuteBatch(Ctx: TRunContext; Calls: TJSONArray; Assistant: TJSONObject;
  Step: Integer);
var
  I, J: Integer;
  RawCall, RawArgs, StreamData: TJSONObject;
  Call: TPraxoEffectiveCall;
  V, ToolResult: TJSONData;
  Name, Id, Encoded, BeforeArgs, LocalCode: UTF8String;
  CallFailed: Boolean;
  Info: TPraxoCandidateClass;
  Scope: TPraxoLifecycleScope;
begin
  for I := 0 to Calls.Count - 1 do
  begin
    Ctx.CheckDeadline('run.execute');
    if Calls.Items[I].JSONType <> jtObject then
      FailCode('MODEL_RESPONSE', 'model', Ctx.CurrentOperation);
    RawCall := TJSONObject(Calls.Items[I]);
    Name := ModelString(RawCall, 'name', Ctx.CurrentOperation);
    Id := ModelString(RawCall, 'id', Ctx.CurrentOperation);
    V := RawCall.Find('arguments');
    if (Name = '') or (V = nil) or (V.JSONType <> jtObject) then
      FailCode('MODEL_RESPONSE', 'model', Ctx.CurrentOperation);
    RawArgs := TJSONObject(V);
    Call := TPraxoEffectiveCall.Create(Id, Name, TJSONObject(RawArgs.Clone));
    CallFailed := False;
    Scope := TPraxoLifecycleScope.Create('tool.invoke');
    try
    try
      Ctx.CurrentOperation := 'tool.authorize';
      if not AllowedTool(Call.Name, Ctx.Options.AllowedTools) then
        FailCode('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
      PraxoCandidateAuthorize(Ctx.Options, 'tool.invoke', Call.Name, Call.Arguments);
      if PraxoCandidateApplyInterrupt(Ctx.Host, Ctx.Options, Ctx.RunId,
        Ctx.SessionId, Call) then
      begin
        Ctx.CurrentOperation := 'tool.authorize';
        if not AllowedTool(Call.Name, Ctx.Options.AllowedTools) then
          FailCode('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
        PraxoCandidateAuthorize(Ctx.Options, 'tool.invoke', Call.Name, Call.Arguments);
      end;
      Ctx.CurrentOperation := 'middleware.invoke';
      BeforeArgs := PraxoEncodeJSON(Call.Arguments);
      for J := Low(Ctx.Options.Middleware) to High(Ctx.Options.Middleware) do
        if Assigned(Ctx.Options.Middleware[J].BeforeTool) then
          Ctx.Options.Middleware[J].BeforeTool(Call);
      if (Call.Name <> Name) or (PraxoEncodeJSON(Call.Arguments) <> BeforeArgs) then
      begin
        Ctx.CurrentOperation := 'tool.authorize';
        if not AllowedTool(Call.Name, Ctx.Options.AllowedTools) then
          FailCode('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize');
        PraxoCandidateAuthorize(Ctx.Options, 'tool.invoke', Call.Name, Call.Arguments);
      end;
      RewriteHistoryCall(Assistant, I, Call);
      CallFailed := False;
      Encoded := '';
      LocalCode := '';
      if Call.Skip then
      begin
        Encoded := Call.SkipContent;
        StreamData := TJSONObject.Create;
        try
          StreamData.Add('status', 'end');
          StreamData.Add('name', Call.Name);
          StreamData.Add('result', PraxoParseJSON(Encoded));
          PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
            PraxoStreamKindTasks, Step, StreamData);
        finally
          StreamData.Free;
        end;
        if Assigned(Ctx.Options.OnToolResult) then
          Ctx.Options.OnToolResult(Call.Id, Call.Name, Encoded, False, '');
      end
      else
      begin
        Ctx.CurrentOperation := 'sink.emit';
        PraxoCandidateEmitToolData(Ctx.Host, 'tool.call', Call.Name,
          Call.Arguments);
        StreamData := TJSONObject.Create;
        try
          StreamData.Add('status', 'start');
          StreamData.Add('name', Call.Name);
          StreamData.Add('arguments', Call.Arguments.Clone);
          PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
            PraxoStreamKindTasks, Step, StreamData);
        finally
          StreamData.Free;
        end;
        ToolResult := nil;
        try
          try
            ToolResult := Ctx.InvokeTool(Call.Name, Call.Arguments);
            if ToolResult = nil then
            begin
              LocalCode := 'TOOL_INVOCATION_FAILED';
              Ctx.RecordCode(LocalCode, 'tool', 'tool.invoke');
              CallFailed := True;
            end
            else
              try
                Encoded := PraxoEncodeJSON(ToolResult);
              except
                on E: Exception do
                begin
                  Info := PraxoCandidateClassify(E, 'tool.result');
                  LocalCode := Info.Code;
                  Ctx.Captured(E, 'tool.result');
                  CallFailed := True;
                end;
              end;
          except
            on E: Exception do
            begin
              if PraxoExecutionDeadlineExpired then
              begin
                Ctx.OverrideCode('AGENT_DEADLINE_EXCEEDED', 'lifecycle',
                  'run.execute');
                raise EPraxoBatchAbort.Create('deadline');
              end;
              Info := PraxoCandidateClassify(E, 'tool.invoke');
              LocalCode := Info.Code;
              Ctx.Captured(E, 'tool.invoke');
              CallFailed := True;
            end;
          end;
        finally
          ToolResult.Free;
        end;
        Ctx.CheckDeadline('run.execute');
        StreamData := TJSONObject.Create;
        try
          StreamData.Add('status', 'end');
          StreamData.Add('name', Call.Name);
          if CallFailed then
          begin
            StreamData.Add('result', TJSONNull.Create);
            StreamData.Add('error', LocalCode);
          end
          else
            StreamData.Add('result', PraxoParseJSON(Encoded));
          PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
            PraxoStreamKindTasks, Step, StreamData);
        finally
          StreamData.Free;
        end;
        if Assigned(Ctx.Options.OnToolResult) then
        begin
          if CallFailed then
            Ctx.Options.OnToolResult(Call.Id, Call.Name, '', True, LocalCode)
          else
            Ctx.Options.OnToolResult(Call.Id, Call.Name, Encoded, False, '');
        end;
      end;
      if not CallFailed then
      begin
        AddToolMessage(Ctx.Messages, Call.Id, Encoded);
        StreamData := TJSONObject.Create;
        try
          StreamData.Add('messages', Ctx.Messages.Count);
          StreamData.Add('tool', Call.Name);
          PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
            PraxoStreamKindUpdates, Step, StreamData);
        finally
          StreamData.Free;
        end;
      end;
    except on E: Exception do begin Scope.Fail(E, Ctx.CurrentOperation); raise end end;
    finally
      if CallFailed then Scope.Finish(LocalCode, 'tool', 'tool.invoke');
      Scope.Free;
      Call.Free;
    end;
  end;
end;

function PraxoCandidateRunEffective(Host: TPraxoAgentHost; const Prompt: UTF8String;
  Options: TPraxoCandidateOptions): TPraxoAgentResult;
var
  Messages, Calls: TJSONArray;
  Response, Message, Assistant, StreamData: TJSONObject;
  V: TJSONData;
  Step, MaxSteps: Integer;
  InputCount, OutputCount: Int64;
  Content, Operation, SessionId, RunId, ValidationCode: UTF8String;
  Attached, DeadlineEntered: Boolean;
  Ctx: TRunContext;
  Forward: TDeltaForward;
  Validated: TPraxoCandidateOptions;
  DeadlineScope: TPraxoExecutionDeadlineScope;
  CorrelationScope: TPraxoExecutionCorrelationScope;
  Scope: TPraxoLifecycleScope;
begin
  Result.Output := '';
  Result.Steps := 0;
  Result.InputTokens := 0;
  Result.OutputTokens := 0;
  Result.Messages := nil;
  ValidationCode := PraxoCandidateEffectiveOptions(Options, Validated);
  if ValidationCode <> '' then
    PraxoCandidateFailCode(ValidationCode, 'configuration', 'run.validate', ValidationCode);
  Options := Validated;
  if Host = nil then
    PraxoCandidateFailCode('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate',
      'agent host required');
  if Options.HasDeadline and (Options.DeadlineMs <= 0) then
    PraxoCandidateFailCode('AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute',
      'agent: execution deadline exceeded');
  DeadlineEntered := False;
  if Options.HasDeadline then
  begin
    DeadlineScope := PraxoExecutionDeadlineEnter(Options.DeadlineMs);
    DeadlineEntered := True;
  end;
  if Options.MaxSteps <= 0 then
    MaxSteps := 8
  else
    MaxSteps := Options.MaxSteps;
  SessionId := Options.SessionId;
  if SessionId = '' then
    SessionId := 's1';
  RunId := PraxoExecutionNewRunId;
  CorrelationScope := PraxoExecutionCorrelationEnter(RunId, SessionId);
  try
  Messages := TJSONArray.Create;
  Attached := False;
  Forward := nil;
  if Assigned(Options.OnDelta) then
  begin
    Forward := TDeltaForward.Create;
    Forward.Target := Options.OnDelta;
  end;
  Ctx := TRunContext.Create(Host, Options, Messages, RunId, SessionId);
  try
    try
      Ctx.CheckDeadline('run.execute');
      Message := TJSONObject.Create;
      Message.Add('role', 'user');
      Message.Add('content', Prompt);
      Messages.Add(Message);
      Ctx.RunBeforeRun;
      StreamData := TJSONObject.Create;
      try
        StreamData.Add('prompt', Prompt);
        StreamData.Add('messages', Messages.Count);
        PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
          PraxoStreamKindValues, 0, StreamData);
      finally
        StreamData.Free;
      end;
      Ctx.CurrentOperation := 'sink.emit';
      Ctx.Emit('run.started', nil);
      for Step := 1 to MaxSteps do
      begin
        Ctx.CheckCancelled('run.execute');
        if Assigned(Options.OnDelta) then
          Operation := 'model.stream'
        else
          Operation := 'model.generate';
        Ctx.CurrentOperation := Operation;
        Scope := TPraxoLifecycleScope.Create('model.generate');
        try
        try
        PraxoCandidateAuthorize(Ctx.Options, 'model.generate', '', nil);
        if Assigned(Options.OnDelta) and (not Options.StreamingSupported) then
        begin
          Ctx.RecordCode('MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream');
          raise EPraxoBatchAbort.Create('unsupported');
        end;
        if Forward <> nil then
          Response := Ctx.Chain.Invoke(Messages, @Forward.Deliver)
        else
          Response := Ctx.Chain.Invoke(Messages, nil);
        except on E: Exception do begin Scope.Fail(E, Operation); raise end end;
        finally Scope.Free end;
        Ctx.CheckDeadline('run.execute');
        if Response = nil then
        begin
          Ctx.RecordCode('MODEL_RESPONSE', 'model', Operation);
          raise EPraxoBatchAbort.Create('response');
        end;
        try
          Content := ModelString(Response, 'content', Operation);
          InputCount := ModelTokens(Response, 'inputTokens', Operation);
          OutputCount := ModelTokens(Response, 'outputTokens', Operation);
          if (InputCount > High(Int64) - Result.InputTokens) or
            (OutputCount > High(Int64) - Result.OutputTokens) then
          begin
            Ctx.RecordCode('MODEL_RESPONSE', 'model', Operation);
            raise EPraxoBatchAbort.Create('overflow');
          end;
          Inc(Result.InputTokens, InputCount);
          Inc(Result.OutputTokens, OutputCount);
          if (Options.MaxTokens > 0) and ((Result.InputTokens > Options.MaxTokens) or
            (Result.OutputTokens > Options.MaxTokens - Result.InputTokens)) then
          begin
            Ctx.RecordCode('AGENT_MAX_TOKENS', 'resource', 'run.execute');
            raise EPraxoBatchAbort.Create('tokens');
          end;
          V := Response.Find('toolCalls');
          if (V <> nil) and (V.JSONType <> jtArray) then
          begin
            Ctx.RecordCode('MODEL_RESPONSE', 'model', Operation);
            raise EPraxoBatchAbort.Create('calls');
          end;
          if V <> nil then
            Calls := TJSONArray(V)
          else
            Calls := nil;
          Assistant := TJSONObject.Create;
          Assistant.Add('role', 'assistant');
          Assistant.Add('content', Content);
          if Calls <> nil then
            Assistant.Add('toolCalls', Calls.Clone);
          StreamData := TJSONObject(Assistant.Clone);
          try
            PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
              PraxoStreamKindMessages, Step, StreamData);
          finally
            StreamData.Free;
          end;
          Ctx.CurrentOperation := Operation;
          Messages.Add(Assistant);
          if (Calls = nil) or (Calls.Count = 0) then
          begin
            Ctx.CheckDeadline('run.execute');
            Result.Output := Content;
            Result.Steps := Step;
            Ctx.RunAfterRun(False, '');
            if Ctx.HasPrimary then
              raise EPraxoBatchAbort.Create('cleanup');
            Ctx.CheckCancelled('run.execute');
            StreamData := TJSONObject.Create;
            try
              StreamData.Add('runId', Ctx.RunId);
              StreamData.Add('output', Result.Output);
              StreamData.Add('steps', Result.Steps);
              StreamData.Add('inputTokens', Result.InputTokens);
              StreamData.Add('outputTokens', Result.OutputTokens);
              PraxoCandidateEmitStream(Ctx.Options, Ctx.RunId, Ctx.SessionId,
                PraxoStreamKindCheckpoint, Result.Steps, StreamData);
            finally
              StreamData.Free;
            end;
            Ctx.CurrentOperation := 'sink.emit';
            Ctx.TerminalAttempted := True;
            try
              Ctx.Emit('run.completed', nil);
            except
              on E: Exception do
              begin
                Ctx.CompletionDeliveryFailed := True;
                raise;
              end;
            end;
            Ctx.TerminalCommitted := True;
            Ctx.CheckCancelled('run.execute');
            Ctx.RecordOutcome('succeeded', 'OK', False);
            Result.Messages := Messages;
            Attached := True;
            Exit;
          end;
          ExecuteBatch(Ctx, Calls, Assistant, Step);
          if Ctx.HasPrimary then
            raise EPraxoBatchAbort.Create('batch');
        finally
          Response.Free;
        end;
      end;
      Ctx.RecordCode('AGENT_MAX_STEPS', 'resource', 'run.execute');
      raise EPraxoBatchAbort.Create('steps');
    except
      on E: Exception do
      begin
        if not Ctx.HasPrimary then
          Ctx.Captured(E, Ctx.CurrentOperation);
        if PraxoExecutionDeadlineExpired and
          ((Ctx.PrimaryCode = 'AGENT_CANCELLED') or (Ctx.PrimaryCode = 'AGENT_ABORTED')) then
          Ctx.OverrideCode('AGENT_DEADLINE_EXCEEDED', 'lifecycle', 'run.execute');
        Ctx.FinalizeFailure;
        raise Ctx.BuildFailure;
      end;
    end;
  finally
    if not Attached then
      Messages.Free;
    Ctx.Free;
    Forward.Free;
  end;
  finally
    PraxoExecutionCorrelationLeave(CorrelationScope);
    if DeadlineEntered then
      PraxoExecutionDeadlineLeave(DeadlineScope);
  end;
end;

end.
