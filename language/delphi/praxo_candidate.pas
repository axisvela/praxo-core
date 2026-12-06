unit praxo_candidate;
{$mode objfpc}{$H+}

interface

uses praxo_agent, praxo_candidate_types;

function PraxoCandidateRun(Host: TPraxoAgentHost; const Prompt: UTF8String;
  const Options: TPraxoCandidateOptions): TPraxoAgentResult;

implementation

uses praxo_candidate_errors, praxo_candidate_runtime;

function PraxoCandidateRun(Host: TPraxoAgentHost; const Prompt: UTF8String;
  const Options: TPraxoCandidateOptions): TPraxoAgentResult;
var
  Effective: TPraxoCandidateOptions;
  Code: UTF8String;
begin
  Code := PraxoCandidateEffectiveOptions(Options, Effective);
  if Code <> '' then
    raise EPraxoCandidateFailure.CreateAt(Code, 'configuration', 'run.validate', Code);
  Result := PraxoCandidateRunEffective(Host, Prompt, Effective);
end;

end.
