unit spec04_suites;
{$mode objfpc}{$H+}

interface

function PraxoSpec04RunAll(const SpecRoot: UTF8String): Integer;

implementation

uses
  SysUtils, praxo, spec04_support, spec04_governance_tests,
  spec04_configuration_tests, spec04_lifecycle_tests,
  spec04_delegation_tests, spec04_delegation_agent_tests;

function PraxoSpec04RunAll(const SpecRoot: UTF8String): Integer;
begin
  IsMultiThread := True;
  if SpecRoot <> '' then
    SetSpecRoot04(SpecRoot);
  WriteLn('SPEC04 Delphi module=', SPEC04_SUPPORT_FILE,
    ' specRoot=', SpecRoot04, ' specVersion=', PraxoSpecVersion,
    ' sdkVersion=', PraxoSdkVersion);
  Flush(Output);
  RunSpec04GovernanceSuite;
  Flush(Output);
  RunSpec04ConfigurationSuite;
  Flush(Output);
  RunSpec04LifecycleSuite;
  Flush(Output);
  RunSpec04DelegationSuite;
  Flush(Output);
  RunSpec04DelegationAgentSuite;
  Flush(Output);
  WriteLn('SPEC04-DELPHI-PASS governance=11 manifest=40 scenarios=8 traces=17 ',
    'realAgent=11 config lifecycle/strictness tests=8 legacy-isolation=1 ',
    'token=spec04-delphi-all-suites-passed');
  Flush(Output);
  Result := 0;
end;

end.
