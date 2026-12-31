unit correlation_scenarios;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_types;

function RunCorrelationScenarios(const SpecRoot: UTF8String): Integer;

implementation

uses
  praxo_correlation_json, correlation_test_support, correlation_scenarios_core,
  correlation_scenarios_model, correlation_scenarios_world;

function RunScenario(const Scenario: UTF8String;
  Input: TJSONObject): TJSONObject;
begin
  Result := RunCoreScenario(Scenario, Input);
  if Result <> nil then Exit;
  Result := RunModelScenario(Scenario, Input);
  if Result <> nil then Exit;
  Result := RunWorldScenario(Scenario, Input);
  if Result <> nil then Exit;
  raise Exception.Create('unknown cor scenario: ' + Scenario);
end;

function RunCorrelationScenarios(const SpecRoot: UTF8String): Integer;
var
  Fixture: TJSONObject;
  Cases: TJSONArray;
  CaseObj, Input, Expected, Actual: TJSONObject;
  i: Integer;
  OwnInput: Boolean;
begin
  Fixture := CorrelationFixture('cor.json');
  try
    if CorrelationRequiredString(Fixture, 'specVersion') <> '0.5.0' then
      raise Exception.Create('cor.json: specVersion mismatch');
    if not PraxoCorrelationTryArray(PraxoCorrelationField(Fixture, 'cases'),
      Cases) or (Cases.Count = 0) then
      raise Exception.Create('cor.json: empty cases');
    for i := 0 to Cases.Count - 1 do
    begin
      CaseObj := TJSONObject(Cases.Items[i]);
      OwnInput := not PraxoCorrelationTryObject(
        PraxoCorrelationField(CaseObj, 'input'), Input);
      if OwnInput then
        Input := TJSONObject.Create;
      Expected := TJSONObject(PraxoCorrelationField(CaseObj, 'expect'));
      try
        Actual := RunScenario(CorrelationRequiredString(CaseObj, 'scenario'),
          Input);
        try
          if not CorrelationCanonicalEqual(Actual, Expected) then
            raise Exception.Create('cor.json: ' +
              CorrelationRequiredString(CaseObj, 'id') + ' expected ' +
              PraxoCorrelationCanonicalJSON(Expected) + ' got ' +
              PraxoCorrelationCanonicalJSON(Actual));
        finally
          Actual.Free;
        end;
      finally
        if OwnInput then
          Input.Free;
      end;
    end;
    Result := Cases.Count;
  finally
    Fixture.Free;
  end;
end;

end.
