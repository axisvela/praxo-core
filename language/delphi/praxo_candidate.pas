unit praxo_candidate;
{$mode objfpc}{$H+}

interface

uses praxo_agent, praxo_candidate_types;

function PraxoCandidateRun(Host: TPraxoAgentHost; const Prompt: UTF8String;
  const Options: TPraxoCandidateOptions): TPraxoAgentResult;

implementation

uses SysUtils, fpjson, praxo, praxo_candidate_errors, praxo_candidate_controls;

function RunEffective(Host: TPraxoAgentHost; const Prompt: UTF8String;
  const Options: TPraxoCandidateOptions): TPraxoAgentResult;
var
  Messages, Calls: TJSONArray;
  Response, Message, Call, Args, OwnedArgs, NewArgs: TJSONObject;
  V, ToolResult: TJSONData;
  Step, I, MaxSteps: Integer;
  InputCount, OutputCount: Int64;
  Name, ID, Content, Encoded, SessionId, RunId, Operation: UTF8String;
  Outcome: TPraxoCandidateInterruptOutcome;
  Attached, SuppressFailure: Boolean;
  Forward: TDeltaForward;
begin
  Result.Output := '';
  Result.Steps := 0;
  Result.InputTokens := 0;
  Result.OutputTokens := 0;
  Result.Messages := nil;
  if Host = nil then
    PraxoCandidateFailCode('AGENT_INVALID_OPTIONS', 'configuration', 'run.validate',
      'agent host required');
  if Options.MaxSteps <= 0 then
    MaxSteps := 8
  else
    MaxSteps := Options.MaxSteps;
  SessionId := Options.SessionId;
  if SessionId = '' then
    SessionId := 's1';
  RunId := 'run-1';
  Messages := TJSONArray.Create;
  Attached := False;
  SuppressFailure := False;
  try
    try
      Message := TJSONObject.Create;
      Message.Add('role', 'user');
      Message.Add('content', Prompt);
      Messages.Add(Message);
      PraxoCandidateEmitSink(Host, 'run.started', nil);
      for Step := 1 to MaxSteps do
      begin
        PraxoCandidateAuthorize(Options, 'model.generate', '', nil);
        Response := nil;
        if Assigned(Options.OnDelta) then
        begin
          Operation := 'model.stream';
          if not Options.StreamingSupported then
            PraxoCandidateFailCode('MODEL_OPERATION_UNSUPPORTED', 'model', 'model.stream',
              'streaming unsupported');
          Forward := TDeltaForward.Create;
          try
            Forward.Target := Options.OnDelta;
            try
              Response := Host.GenerateStream(Messages, @Forward.Deliver);
            except
              on E: Exception do
                if E is EPraxoCandidateFailure then
                  raise
                else
                  PraxoCandidateFailAt(E, 'model.stream');
            end;
          finally
            Forward.Free;
          end;
        end
        else
        begin
          Operation := 'model.generate';
          try
            Response := Host.Generate(Messages);
          except
            on E: Exception do
              if E is EPraxoCandidateFailure then
                raise
              else
                PraxoCandidateFailAt(E, 'model.generate');
          end;
        end;
        if Response = nil then
          PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation, 'invalid model response');
        try
          Content := PraxoCandidateModelString(Response, 'content', Operation);
          InputCount := PraxoCandidateModelTokens(Response, 'inputTokens', Operation);
          OutputCount := PraxoCandidateModelTokens(Response, 'outputTokens', Operation);
          if (InputCount > High(Int64) - Result.InputTokens) or
            (OutputCount > High(Int64) - Result.OutputTokens) then
            PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation, 'token count overflow');
          Inc(Result.InputTokens, InputCount);
          Inc(Result.OutputTokens, OutputCount);
          if (Options.MaxTokens > 0) and ((Result.InputTokens > Options.MaxTokens) or
            (Result.OutputTokens > Options.MaxTokens - Result.InputTokens)) then
            PraxoCandidateFailCode('AGENT_MAX_TOKENS', 'resource', 'run.execute',
              'token budget exceeded');
          V := Response.Find('toolCalls');
          if (V <> nil) and (V.JSONType <> jtArray) then
            PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation, 'toolCalls must be an array');
          if V <> nil then
            Calls := TJSONArray(V)
          else
            Calls := nil;
          Message := TJSONObject.Create;
          Message.Add('role', 'assistant');
          Message.Add('content', Content);
          if Calls <> nil then
            Message.Add('toolCalls', Calls.Clone);
          Messages.Add(Message);
          if (Calls = nil) or (Calls.Count = 0) then
          begin
            try
              PraxoCandidateEmitSink(Host, 'run.completed', nil);
            except
              on E: Exception do
              begin
                SuppressFailure := True;
                if E is EPraxoCandidateFailure then
                  raise
                else
                  PraxoCandidateFailAt(E, 'sink.emit');
              end;
            end;
            Result.Output := Content;
            Result.Steps := Step;
            Result.Messages := Messages;
            Attached := True;
            Exit;
          end;
          for I := 0 to Calls.Count - 1 do
          begin
            if Calls.Items[I].JSONType <> jtObject then
              PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation, 'invalid tool call');
            Call := TJSONObject(Calls.Items[I]);
            Name := PraxoCandidateModelString(Call, 'name', Operation);
            ID := PraxoCandidateModelString(Call, 'id', Operation);
            V := Call.Find('arguments');
            if (Name = '') or (V = nil) or (V.JSONType <> jtObject) then
              PraxoCandidateFailCode('MODEL_RESPONSE', 'model', Operation,
                'invalid tool arguments or name');
            Args := TJSONObject(V);
            OwnedArgs := nil;
            try
              if not PraxoCandidateInterruptEnabled(Name, Options.AllowedTools) then
                PraxoCandidateFailCode('AGENT_TOOL_NOT_ALLOWED', 'governance', 'tool.authorize',
                  'agent: tool ' + Name + ' is not allowed');
              PraxoCandidateAuthorize(Options, 'tool.invoke', Name, Args);
              Outcome.Skip := False;
              Outcome.Edited := False;
              Outcome.Content := '';
              if PraxoCandidateInterruptEnabled(Name, Options.InterruptOn) then
              begin
                NewArgs := nil;
                Outcome := PraxoCandidateApplyInterrupt(Host, Options, RunId, SessionId, ID,
                  Name, Args, NewArgs);
                if Outcome.Edited then
                begin
                  OwnedArgs := NewArgs;
                  Args := OwnedArgs;
                  PraxoCandidateAuthorize(Options, 'tool.invoke', Name, Args);
                end;
              end;
              if Outcome.Skip then
                Encoded := Outcome.Content
              else
              begin
                PraxoCandidateEmitToolData(Host, 'tool.call', Name, Args);
                ToolResult := nil;
                try
                  ToolResult := Host.Invoke(Name, Args);
                except
                  on E: Exception do
                    if E is EPraxoCandidateFailure then
                      raise
                    else
                      PraxoCandidateFailAt(E, 'tool.invoke');
                end;
                if ToolResult = nil then
                  PraxoCandidateFailCode('TOOL_INVOCATION_FAILED', 'tool', 'tool.invoke',
                    'tool returned nil');
                try
                  try
                    Encoded := PraxoEncodeJSON(ToolResult);
                  except
                    on E: Exception do
                      if E is EPraxoCandidateFailure then
                        raise
                      else
                        PraxoCandidateFailAt(E, 'tool.result');
                  end;
                finally
                  ToolResult.Free;
                end;
              end;
              Message := TJSONObject.Create;
              Message.Add('role', 'tool');
              Message.Add('toolId', ID);
              Message.Add('content', Encoded);
              Messages.Add(Message);
            finally
              OwnedArgs.Free;
            end;
          end;
        finally
          Response.Free;
        end;
      end;
      PraxoCandidateFailCode('AGENT_MAX_STEPS', 'resource', 'run.execute', 'step budget exceeded');
    except
      on E: Exception do
      begin
        if not SuppressFailure then
          PraxoCandidateEmitFailure(Host, E);
        raise;
      end;
    end;
  finally
    if not Attached then
      Messages.Free;
  end;
end;

function PraxoCandidateRun(Host: TPraxoAgentHost; const Prompt: UTF8String;
  const Options: TPraxoCandidateOptions): TPraxoAgentResult;
var
  Effective: TPraxoCandidateOptions;
  Code: UTF8String;
begin
  Code := PraxoCandidateEffectiveOptions(Options, Effective);
  if Code <> '' then
    raise EPraxoCandidateFailure.CreateAt(Code, 'configuration', 'run.validate', Code);
  Result := RunEffective(Host, Prompt, Effective);
end;

end.
