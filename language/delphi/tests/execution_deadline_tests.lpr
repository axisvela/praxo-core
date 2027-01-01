program execution_deadline_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo, praxo_execution, praxo_agent, praxo_candidate,
  praxo_candidate_types, praxo_candidate_errors, execution_test_support;

type
  TFailingLedger = class(TPraxoOutcomeLedger)
  public
    Calls: Integer;
    procedure RecordOutcome(const Item: TPraxoOutcomeRecord); override;
  end;

procedure TFailingLedger.RecordOutcome(const Item: TPraxoOutcomeRecord);
begin
  Inc(Calls);
  raise Exception.Create('ledger failed');
end;

procedure RunExpectFailure(Host: TExecHost; const Options: TPraxoCandidateOptions;
  out Info: TPraxoCandidateClass; out SecondaryCount: Integer;
  out SecondaryCode: UTF8String);
var
  R: TPraxoAgentResult;
  Secondary: Exception;
begin
  Info.Code := '';
  Info.Category := '';
  Info.Operation := '';
  SecondaryCount := 0;
  SecondaryCode := '';
  R.Output := '';
  R.Steps := 0;
  R.InputTokens := 0;
  R.OutputTokens := 0;
  R.Messages := nil;
  try
    R := PraxoCandidateRun(Host, 'go', Options);
    FreeResult(R);
  except
    on E: EPraxoCandidateFailure do
    begin
      Info.Code := E.Code;
      Info.Category := E.Category;
      Info.Operation := E.Operation;
      SecondaryCount := PraxoCandidateSecondaryCount(E);
      if SecondaryCount > 0 then
      begin
        Secondary := PraxoCandidateSecondaryError(E, 0);
        if Secondary is EPraxoCandidateFailure then
          SecondaryCode := EPraxoCandidateFailure(Secondary).Code
        else
          SecondaryCode := Secondary.Message;
      end;
    end;
    on E: Exception do
      Info.Code := 'UNCAUGHT:' + E.ClassName;
  end;
end;

procedure TestDeadlineSuccessLedger;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  R: TPraxoAgentResult;
  Ledger: TPraxoMemoryOutcomeLedger;
  Records: TPraxoOutcomeRecordArray;
  Loaded: TPraxoOutcomeRecord;
begin
  Host := NewHost('[{"content":"done"}]');
  Ledger := TPraxoMemoryOutcomeLedger.Create;
  try
    BaseOptions(Options, []);
    Options.HasDeadline := True;
    Options.DeadlineMs := 5000;
    Options.OutcomeLedger := Ledger;
    Check(RunOptions(Host, Options, Info, R), 'deadline success run');
    try
      Check(Info.Code = '', 'deadline success code ' + Info.Code);
      Check(R.Output = 'done', 'deadline success output');
      Check(Host.ObservedRemaining > 0, 'deadline remaining propagated');
      Check(Host.ObservedOwned, 'deadline owned propagated');
      Check(not PraxoExecutionDeadlineActive, 'deadline context cleared after run');
      Records := Ledger.AllRecords;
      Check(Length(Records) = 1, 'deadline success ledger count');
      Check(Records[0].State = 'succeeded', 'deadline success state');
      Check(Records[0].Reason = 'OK', 'deadline success reason');
      Check(Records[0].EffectCertainty = 'unknown', 'deadline success certainty');
      Check(not Records[0].RetryAuthorized, 'deadline success retry');
      Check(Ledger.LoadOutcome(Records[0].RunId, Loaded) and
        (Loaded.State = 'succeeded'), 'deadline success load');
    finally
      FreeResult(R);
    end;
  finally
    Ledger.Free;
    Host.Free;
  end;
  Writeln('deadline-success-ledger passed');
end;

procedure TestDeadlineExpired;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  SecondaryCount: Integer;
  SecondaryCode: UTF8String;
  Ledger: TPraxoMemoryOutcomeLedger;
  Records: TPraxoOutcomeRecordArray;
begin
  Host := NewHost('[{"content":"late"}]');
  Host.DelayMs := 80;
  Ledger := TPraxoMemoryOutcomeLedger.Create;
  try
    BaseOptions(Options, []);
    Options.HasDeadline := True;
    Options.DeadlineMs := 15;
    Options.OutcomeLedger := Ledger;
    RunExpectFailure(Host, Options, Info, SecondaryCount, SecondaryCode);
    Check(Info.Code = 'AGENT_DEADLINE_EXCEEDED', 'deadline expired code ' + Info.Code);
    Check(Info.Category = 'lifecycle', 'deadline expired category ' + Info.Category);
    Check(Info.Operation = 'run.execute', 'deadline expired operation ' + Info.Operation);
    Check(not PraxoExecutionDeadlineActive, 'deadline expired context cleared');
    Records := Ledger.AllRecords;
    Check(Length(Records) = 1, 'deadline expired ledger count');
    Check(Records[0].State = 'failed', 'deadline expired state');
    Check(Records[0].Reason = 'AGENT_DEADLINE_EXCEEDED', 'deadline expired reason');
    Check(Records[0].EffectCertainty = 'unknown', 'deadline expired certainty');
  finally
    Ledger.Free;
    Host.Free;
  end;
  Writeln('deadline-expired passed');
end;

procedure TestDeadlineNonPositive;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  SecondaryCount: Integer;
  SecondaryCode: UTF8String;
begin
  Host := NewHost('[{"content":"never"}]');
  try
    BaseOptions(Options, []);
    Options.HasDeadline := True;
    Options.DeadlineMs := 0;
    RunExpectFailure(Host, Options, Info, SecondaryCount, SecondaryCode);
    Check(Info.Code = 'AGENT_DEADLINE_EXCEEDED', 'zero deadline rejected ' + Info.Code);
    Check(Info.Category = 'lifecycle', 'zero deadline category ' + Info.Category);
    Check(Info.Operation = 'run.execute', 'zero deadline operation ' + Info.Operation);
    Check(Host.Next = 0, 'zero deadline does not call model');
    Options.DeadlineMs := -5;
    RunExpectFailure(Host, Options, Info, SecondaryCount, SecondaryCode);
    Check(Info.Code = 'AGENT_DEADLINE_EXCEEDED', 'negative deadline rejected ' + Info.Code);
  finally
    Host.Free;
  end;
  Writeln('deadline-non-positive passed');
end;

procedure TestCancellationLedger;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  SecondaryCount: Integer;
  SecondaryCode: UTF8String;
  State: TCancelState;
  Ledger: TPraxoMemoryOutcomeLedger;
  Records: TPraxoOutcomeRecordArray;
begin
  Host := NewHost('[{"content":"never"}]');
  State := TCancelState.Create;
  Ledger := TPraxoMemoryOutcomeLedger.Create;
  try
    State.Cancelled := True;
    BaseOptions(Options, []);
    Options.Cancelled := @State.IsCancelled;
    Options.OutcomeLedger := Ledger;
    RunExpectFailure(Host, Options, Info, SecondaryCount, SecondaryCode);
    Check(Info.Code = 'AGENT_CANCELLED', 'cancellation code ' + Info.Code);
    Records := Ledger.AllRecords;
    Check(Length(Records) = 1, 'cancellation ledger count');
    Check(Records[0].State = 'cancelled', 'cancellation state');
    Check(Records[0].Reason = 'AGENT_CANCELLED', 'cancellation reason');
    Check(Records[0].EffectCertainty = 'unknown', 'cancellation certainty');
  finally
    Ledger.Free;
    State.Free;
    Host.Free;
  end;
  Writeln('cancellation-ledger passed');
end;

procedure TestLedgerFailurePreservesPrimary;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  SecondaryCount: Integer;
  SecondaryCode: UTF8String;
  Ledger: TFailingLedger;
begin
  Host := NewHost('[]');
  Ledger := TFailingLedger.Create;
  try
    BaseOptions(Options, []);
    Options.OutcomeLedger := Ledger;
    RunExpectFailure(Host, Options, Info, SecondaryCount, SecondaryCode);
    Check(Info.Code = 'AGENT_MODEL_FAILED', 'ledger primary preserved ' + Info.Code);
    Check(Ledger.Calls = 1, 'ledger called once');
    Check(SecondaryCount = 1, 'ledger secondary retained');
    Check(SecondaryCode = 'ledger failed', 'ledger secondary detail ' + SecondaryCode);
  finally
    Ledger.Free;
    Host.Free;
  end;
  Writeln('ledger-failure-secondary passed');
end;

procedure TestAfterRunFailurePreservesSecondary;
var
  Host: TExecHost;
  Options: TPraxoCandidateOptions;
  Info: TPraxoCandidateClass;
  SecondaryCount: Integer;
  SecondaryCode: UTF8String;
  Cleanup: TFailingCleanup;
  Middleware: TPraxoMiddleware;
begin
  Host := NewHost('[]');
  Cleanup := TFailingCleanup.Create;
  try
    BaseOptions(Options, []);
    Middleware.BeforeRun := nil;
    Middleware.BeforeTool := nil;
    Middleware.AfterRun := @Cleanup.AfterRun;
    SetLength(Options.Middleware, 1);
    Options.Middleware[0] := Middleware;
    RunExpectFailure(Host, Options, Info, SecondaryCount, SecondaryCode);
    Check(Info.Code = 'AGENT_MODEL_FAILED', 'cleanup primary preserved ' + Info.Code);
    Check(Cleanup.Calls = 1, 'cleanup ran');
    Check(SecondaryCount = 1, 'cleanup secondary retained');
    Check(SecondaryCode = 'EXECUTION_CLEANUP_FAILED',
      'cleanup secondary code ' + SecondaryCode);
  finally
    Cleanup.Free;
    Host.Free;
  end;
  Writeln('after-run-secondary passed');
end;

procedure TestLegacyAgentDeadline;
var
  Host: TExecHost;
  Options: TPraxoAgentOptions;
  R: TPraxoAgentResult;
  Ledger: TPraxoMemoryOutcomeLedger;
  Records: TPraxoOutcomeRecordArray;
  Code: UTF8String;
begin
  Host := NewHost('[{"content":"legacy"}]');
  Ledger := TPraxoMemoryOutcomeLedger.Create;
  try
    Options := PraxoAgentOptionsNew;
    Options.HasDeadline := True;
    Options.DeadlineMs := 5000;
    Options.OutcomeLedger := Ledger;
    R := PraxoRunAgentSession(Host, nil, 'go', Options);
    try
      Check(R.Output = 'legacy', 'legacy deadline output');
    finally
      FreeResult(R);
    end;
    Check(Host.ObservedRemaining > 0, 'legacy deadline propagated');
    Check(Host.ObservedOwned, 'legacy deadline owned');
    Records := Ledger.AllRecords;
    Check(Length(Records) = 1, 'legacy deadline ledger count');
    Check((Records[0].State = 'succeeded') and (Records[0].Reason = 'OK'),
      'legacy deadline ledger success');
  finally
    Ledger.Free;
    Host.Free;
  end;
  Host := NewHost('[{"content":"late"}]');
  Host.DelayMs := 80;
  Ledger := TPraxoMemoryOutcomeLedger.Create;
  try
    Options := PraxoAgentOptionsNew;
    Options.HasDeadline := True;
    Options.DeadlineMs := 15;
    Options.OutcomeLedger := Ledger;
    Code := '';
    try
      R := PraxoRunAgentSession(Host, nil, 'go', Options);
      FreeResult(R);
    except
      on E: EPraxoAgent do
        Code := E.Code;
    end;
    Check(Code = 'AGENT_DEADLINE_EXCEEDED', 'legacy deadline code ' + Code);
    Records := Ledger.AllRecords;
    Check((Length(Records) = 1) and (Records[0].State = 'failed') and
      (Records[0].Reason = 'AGENT_DEADLINE_EXCEEDED'),
      'legacy deadline ledger failure');
    Options.HasDeadline := True;
    Options.DeadlineMs := 0;
    Code := '';
    try
      R := PraxoRunAgentSession(Host, nil, 'go', Options);
      FreeResult(R);
    except
      on E: EPraxoAgent do
        Code := E.Code;
    end;
    Check(Code = 'AGENT_DEADLINE_EXCEEDED', 'legacy zero deadline ' + Code);
  finally
    Ledger.Free;
    Host.Free;
  end;
  Writeln('legacy-agent-deadline passed');
end;

procedure TestOutcomeValidation;
var
  Ledger: TPraxoMemoryOutcomeLedger;
  Item: TPraxoOutcomeRecord;
  Records: TPraxoOutcomeRecordArray;
  MessageText: UTF8String;
  Raised: Boolean;
begin
  Check(PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('r1', 's1', 'succeeded', 'OK', 'unknown', False),
    MessageText), 'valid unknown outcome');
  Check(not PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('', 's1', 'succeeded', 'OK', 'unknown', False),
    MessageText), 'missing run id rejected');
  Check(not PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('r1', 's1', 'bogus', 'OK', 'unknown', False),
    MessageText), 'invalid state rejected');
  Check(not PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('r1', 's1', 'failed', '', 'unknown', False),
    MessageText), 'missing reason rejected');
  Check(not PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('r1', 's1', 'failed', 'X', 'maybe', False),
    MessageText), 'invalid certainty rejected');
  Check(not PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('r1', 's1', 'failed', 'X', 'unknown', True),
    MessageText), 'retry with unknown rejected');
  Check(PraxoExecutionValidateOutcome(
    PraxoExecutionOutcomeRecordInit('r1', 's1', 'failed', 'X', 'committed', True),
    MessageText), 'retry with committed accepted');
  Ledger := TPraxoMemoryOutcomeLedger.Create;
  try
    Ledger.RecordOutcome(PraxoExecutionOutcomeRecordInit(
      'r1', 's1', 'succeeded', 'OK', 'unknown', False));
    Ledger.RecordOutcome(PraxoExecutionOutcomeRecordInit(
      'r1', 's2', 'failed', 'AGENT_MODEL_FAILED', 'no-effect', False));
    Records := Ledger.AllRecords;
    Check(Length(Records) = 1, 'ledger updates by run id');
    Check(Records[0].SessionId = 's2', 'ledger updated session');
    Check(Ledger.LoadOutcome('r1', Item) and (Item.State = 'failed'),
      'ledger load');
    Raised := False;
    try
      Ledger.RecordOutcome(PraxoExecutionOutcomeRecordInit(
        'r2', 's1', 'failed', 'X', 'unknown', True));
    except
      on E: EPraxoExecutionError do
        Raised := E.Code = 'AGENT_INVALID_OPTIONS';
    end;
    Check(Raised, 'ledger rejects invalid record');
  finally
    Ledger.Free;
  end;
  Writeln('outcome-validation passed');
end;

begin
  TestDeadlineSuccessLedger;
  TestDeadlineExpired;
  TestDeadlineNonPositive;
  TestCancellationLedger;
  TestLedgerFailurePreservesPrimary;
  TestAfterRunFailurePreservesSecondary;
  TestLegacyAgentDeadline;
  TestOutcomeValidation;
  Writeln('Delphi execution deadline tests passed');
end.
