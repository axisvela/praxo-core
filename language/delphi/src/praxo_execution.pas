unit praxo_execution;
{$mode objfpc}{$H+}

interface

uses SysUtils, fpjson;

const
  PraxoExecutionSpecVersion = '0.3.0';

type
  TPraxoExecutionOutcome = record
    State: UTF8String;
    Reason: UTF8String;
    EffectCertainty: UTF8String;
    RetryAuthorized: Boolean;
  end;

procedure PraxoExecutionOutcomeInit(out Outcome: TPraxoExecutionOutcome);
function PraxoExecutionOutcomeSet(out Outcome: TPraxoExecutionOutcome;
  const State, Reason, EffectCertainty: UTF8String;
  EffectVerified, RetrySafe: Boolean): Boolean;
function PraxoMetricLabelAllowed(const LabelName: UTF8String): Boolean;
function PraxoMetricLabels(const Code, Category, Operation: UTF8String;
  Extra: TJSONObject; out Ok: Boolean): TJSONObject;

implementation

function ValidState(const State: UTF8String): Boolean;
begin
  Result := (State = 'succeeded') or (State = 'failed') or (State = 'cancelled');
end;

function ValidCertainty(const Certainty: UTF8String): Boolean;
begin
  Result := (Certainty = 'committed') or (Certainty = 'no-effect') or
    (Certainty = 'unknown');
end;

procedure PraxoExecutionOutcomeInit(out Outcome: TPraxoExecutionOutcome);
begin
  Outcome.State := 'failed';
  Outcome.Reason := '';
  Outcome.EffectCertainty := 'unknown';
  Outcome.RetryAuthorized := False;
end;

function PraxoExecutionOutcomeSet(out Outcome: TPraxoExecutionOutcome;
  const State, Reason, EffectCertainty: UTF8String;
  EffectVerified, RetrySafe: Boolean): Boolean;
var
  Certainty: UTF8String;
begin
  if (not ValidState(State)) or
    ((EffectCertainty <> '') and (not ValidCertainty(EffectCertainty))) then
    Exit(False);
  if EffectCertainty = '' then
    Certainty := 'unknown'
  else
    Certainty := EffectCertainty;
  Outcome.State := State;
  Outcome.Reason := Reason;
  Outcome.EffectCertainty := Certainty;
  Outcome.RetryAuthorized := EffectVerified and RetrySafe and
    (Certainty <> 'unknown');
  Result := True;
end;

function PraxoMetricLabelAllowed(const LabelName: UTF8String): Boolean;
begin
  Result := (LabelName = 'code') or (LabelName = 'category') or (LabelName = 'operation');
end;

function PraxoMetricLabels(const Code, Category, Operation: UTF8String;
  Extra: TJSONObject; out Ok: Boolean): TJSONObject;
var
  I: Integer;
  Key: UTF8String;
begin
  Ok := False;
  Result := nil;
  if Extra <> nil then
    for I := 0 to Extra.Count - 1 do
    begin
      Key := Extra.Names[I];
      if not PraxoMetricLabelAllowed(Key) then
        Exit;
    end;
  Result := TJSONObject.Create;
  Result.Add('code', Code);
  Result.Add('category', Category);
  Result.Add('operation', Operation);
  if Extra <> nil then
    for I := 0 to Extra.Count - 1 do
    begin
      Key := Extra.Names[I];
      if Result.Find(Key) = nil then
        Result.Add(Key, Extra.Items[I].Clone)
      else
        Result.Strings[Key] := Extra.Items[I].AsString;
    end;
  Ok := True;
end;

end.
