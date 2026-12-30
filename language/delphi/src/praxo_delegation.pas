unit praxo_delegation;
{$mode objfpc}{$H+}

interface

type
  TPraxoSubagentRequest = record
    ParentSessionId, AgentId, Prompt, Mode: UTF8String;
  end;

  TPraxoSubagentResult = record
    TaskId, AgentId, Output: UTF8String;
  end;

  TPraxoSubagentTask = record
    Id, ParentSessionId, AgentId, Mode, Status, Output, Error,
      CreatedAt, UpdatedAt: UTF8String;
  end;

  TPraxoSubagentRunner = function(const Request: TPraxoSubagentRequest):
    TPraxoSubagentResult;

implementation

end.
