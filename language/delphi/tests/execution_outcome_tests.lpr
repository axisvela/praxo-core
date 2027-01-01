program execution_outcome_tests;
{$mode objfpc}{$H+}

uses {$IFDEF UNIX}cthreads,{$ENDIF} SysUtils, fpjson, praxo_execution, execution_test_support;

procedure TestErr03;
var
  Outcome: TPraxoExecutionOutcome;
begin
  PraxoExecutionOutcomeInit(Outcome);
  Check(Outcome.State = 'failed', 'err-03 initial state');
  Check(Outcome.EffectCertainty = 'unknown', 'err-03 initial certainty');
  Check(not Outcome.RetryAuthorized, 'err-03 initial retry');

  Check(PraxoExecutionOutcomeSet(Outcome, 'failed', 'AGENT_CANCELLED',
    'unknown', False, False), 'err-03 cancel accepted');
  Check(Outcome.EffectCertainty = 'unknown', 'err-03 cancel certainty');
  Check(not Outcome.RetryAuthorized, 'err-03 cancel retry');

  Check(PraxoExecutionOutcomeSet(Outcome, 'failed', 'AGENT_DEADLINE_EXCEEDED',
    'unknown', True, True), 'err-03 deadline accepted');
  Check(not Outcome.RetryAuthorized, 'err-03 deadline retry');

  Check(PraxoExecutionOutcomeSet(Outcome, 'failed', 'TOOL_INVOCATION_FAILED',
    'no-effect', True, True), 'err-03 no-effect accepted');
  Check(Outcome.RetryAuthorized, 'err-03 no-effect retry');

  Check(PraxoExecutionOutcomeSet(Outcome, 'succeeded', '', 'committed',
    False, False), 'err-03 success accepted');
  Check(not Outcome.RetryAuthorized, 'err-03 success retry');

  Check(PraxoExecutionOutcomeSet(Outcome, 'failed', 'X', 'no-effect',
    True, False), 'err-03 unsafe retry accepted');
  Check(not Outcome.RetryAuthorized, 'err-03 unsafe retry denied');

  Check(not PraxoExecutionOutcomeSet(Outcome, 'bogus', '', 'unknown',
    False, False), 'err-03 bogus state rejected');
  Check(not PraxoExecutionOutcomeSet(Outcome, 'failed', '', 'bogus',
    False, False), 'err-03 bogus certainty rejected');
  Writeln('err-03 passed');
end;

procedure TestObs01;
var
  Extra, Labels, Bad: TJSONObject;
  Ok: Boolean;
  Rejected: array[0..6] of UTF8String;
  I: Integer;
begin
  Check(PraxoMetricLabelAllowed('code'), 'obs-01 code label');
  Check(PraxoMetricLabelAllowed('category'), 'obs-01 category label');
  Check(PraxoMetricLabelAllowed('operation'), 'obs-01 operation label');
  Rejected[0] := 'run_id';
  Rejected[1] := 'session_id';
  Rejected[2] := 'message';
  Rejected[3] := 'tool_name';
  Rejected[4] := 'url';
  Rejected[5] := 'arguments';
  Rejected[6] := 'cause';
  for I := Low(Rejected) to High(Rejected) do
    Check(not PraxoMetricLabelAllowed(Rejected[I]), 'obs-01 rejected label');

  Bad := TJSONObject.Create;
  try
    Bad.Add('run_id', 'run-1');
    Labels := PraxoMetricLabels('C', 'tool', 'tool.invoke', Bad, Ok);
    Check(Labels = nil, 'obs-01 bad labels rejected');
    Check(not Ok, 'obs-01 bad labels status');
  finally
    Bad.Free;
  end;

  Extra := TJSONObject.Create;
  try
    Extra.Add('code', 'TOOL_INVOCATION_FAILED');
    Ok := False;
    Labels := PraxoMetricLabels('C', 'tool', 'tool.invoke', Extra, Ok);
    try
      Check(Ok, 'obs-01 good labels accepted');
      Check(Labels <> nil, 'obs-01 labels result');
      Check(Labels.Get('code', '') = 'TOOL_INVOCATION_FAILED', 'obs-01 code value');
      Check(Labels.Get('category', '') = 'tool', 'obs-01 category value');
      Check(Labels.Get('operation', '') = 'tool.invoke', 'obs-01 operation value');
      Check(Labels.Find('run_id') = nil, 'obs-01 no run id');
      Check(Labels.Find('message') = nil, 'obs-01 no message');
      Check(Labels.Find('tool_name') = nil, 'obs-01 no tool name');
      Check(Labels.Find('url') = nil, 'obs-01 no url');
      Check(Labels.Find('arguments') = nil, 'obs-01 no arguments');
      Check(Labels.Find('cause') = nil, 'obs-01 no cause');
    finally
      Labels.Free;
    end;
  finally
    Extra.Free;
  end;
  Writeln('obs-01 passed');
end;

begin
  TestErr03;
  TestObs01;
  Writeln('Delphi execution outcome tests passed');
end.
