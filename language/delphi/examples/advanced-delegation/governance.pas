program delegation_governance;

{$mode objfpc}{$H+}

uses SysUtils, fpjson, praxo, praxo_contract04_types, praxo_contract04_delegation;

function Names1(const A: UTF8String): TPraxoStringArray;
begin
  SetLength(Result, 1);
  Result[0] := A;
end;

function Names2(const A, B: UTF8String): TPraxoStringArray;
begin
  SetLength(Result, 2);
  Result[0] := A;
  Result[1] := B;
end;

procedure Require(Condition: Boolean; const Message: string);
begin
  if not Condition then
    raise Exception.Create('governance: ' + Message);
end;

function TargetOf(Arguments: TJSONObject): string;
var
  Data: TJSONData;
begin
  Result := '';
  if Arguments = nil then Exit;
  Data := Arguments.Find('target');
  if Data <> nil then Result := Data.AsString;
end;

function PermissiveRecord(const ActionKind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  Result.Reason := '';
  if ActionKind = 'model.generate' then
    Result.Allowed := True
  else if (ActionKind = 'tool.invoke') and (ToolName = 'record') then
    Result.Allowed := True
  else
  begin
    Result.Allowed := False;
    Result.Reason := 'child may only record';
  end;
end;

function ParentBlocked(const ActionKind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  Result.Reason := '';
  if ActionKind = 'model.generate' then
  begin
    Result.Allowed := True;
    Exit;
  end;
  if (ActionKind <> 'tool.invoke') or (ToolName <> 'record') then
  begin
    Result.Allowed := False;
    Result.Reason := 'parent tool is not allowed';
    Exit;
  end;
  if TargetOf(Arguments) = 'blocked' then
  begin
    Result.Allowed := False;
    Result.Reason := 'blocked target';
    Exit;
  end;
  Result.Allowed := True;
end;

function ParentDeniesTools(const ActionKind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  Result.Reason := '';
  if ActionKind = 'model.generate' then
    Result.Allowed := True
  else
  begin
    Result.Allowed := False;
    Result.Reason := 'parent denies tools';
  end;
end;

function Policies1(P: TPraxoContract04Policy): TPraxoContract04PolicyArray;
begin
  SetLength(Result, 1);
  Result[0] := P;
end;

function RecordAction(const Target: string): TPraxoContract04Action;
var
  Args: TJSONObject;
begin
  Args := TJSONObject.Create(['target', Target]);
  Result.Kind := 'tool.invoke';
  Result.SessionId := 'governance-child';
  Result.ToolName := 'record';
  Result.Arguments := Args;
  Result.HasArguments := True;
end;

function NewManager(Children, Models, ToolCalls: Integer;
  const Policies: TPraxoContract04PolicyArray): TPraxoContract04Delegation;
var
  Limits: TJSONObject;
  MaxDepth: TJSONData;
begin
  MaxDepth := TJSONInt64Number.Create(1);
  Limits := TJSONObject.Create;
  try
    Limits.Add('childRuns', Int64(Children));
    Limits.Add('modelCalls', Int64(Models));
    Limits.Add('toolCalls', Int64(ToolCalls));
    Result := TPraxoContract04Delegation.Create(MaxDepth, Limits,
      Names2('record', 'write'), Names1('record'), Names2('record', 'write'),
      nil, Policies);
  finally
    MaxDepth.Free;
    Limits.Free;
  end;
end;

var
  ScopeManager, Composed, Budget, Limited, Depth, CancelManager, Edited:
    TPraxoContract04Delegation;
  Admission, ComposedChild, First, Second, DepthChild, CancelChild, EditChild:
    TPraxoContract04Admission;

begin
  ScopeManager := NewManager(2, 2, 2, nil);
  try
    Require(ScopeManager.Admit(ScopeManager.Root, Names1('write'),
      'escape').Outcome = 'scope-denied', 'child scope narrowing');
    Admission := ScopeManager.Admit(ScopeManager.Root, Names1('record'),
      'child');
    Require((Admission.Outcome = 'admitted') and (Admission.Parent <> nil),
      'child admission');
    Require(ScopeManager.Effects = 0, 'scope denial has zero effects');
  finally
    ScopeManager.Free;
  end;

  Composed := NewManager(4, 4, 4, Policies1(@ParentDeniesTools));
  try
    ComposedChild := Composed.Admit(Composed.Root, Names1('record'), 'child',
      nil, @PermissiveRecord);
    Require((ComposedChild.Outcome = 'admitted') and
      (ComposedChild.Parent <> nil), 'composed child admission');
    Require(Composed.CallAction(ComposedChild.Parent, 'toolCalls', 'record',
      RecordAction('sibling'), True) = 'policy-denied',
      'parent/child policy composition');
    Require(Composed.Effects = 0, 'policy composition has zero effects');
  finally
    Composed.Free;
  end;

  Budget := NewManager(2, 2, 1, nil);
  try
    First := Budget.Admit(Budget.Root, Names1('record'), 'first');
    Second := Budget.Admit(Budget.Root, Names1('record'), 'second');
    Require((First.Outcome = 'admitted') and (Second.Outcome = 'admitted'),
      'sibling admissions');
    Require(Budget.CallAction(First.Parent, 'toolCalls', 'record',
      RecordAction('sibling'), True) = 'dispatched',
      'first sibling dispatch');
    Require(Budget.CallAction(Second.Parent, 'toolCalls', 'record',
      RecordAction('sibling'), True) = 'budget-denied',
      'shared sibling budget');
    Require((Budget.Effects = 1) and (Budget.Consumed('toolCalls') = 1),
      'sibling budget preserves single effect');
  finally
    Budget.Free;
  end;

  Limited := NewManager(1, 2, 2, nil);
  try
    Require(Limited.Admit(Limited.Root, Names1('record'), 'first').Outcome =
      'admitted', 'first child');
    Require(Limited.Admit(Limited.Root, Names1('record'), 'second').Outcome =
      'budget-denied', 'child count limit');
  finally
    Limited.Free;
  end;

  Depth := NewManager(4, 2, 2, nil);
  try
    DepthChild := Depth.Admit(Depth.Root, Names1('record'), 'child');
    Require((DepthChild.Outcome = 'admitted') and (DepthChild.Parent <> nil),
      'depth child');
    Require(Depth.Admit(DepthChild.Parent, Names1('record'),
      'grandchild').Outcome = 'depth-denied', 'depth limit');
  finally
    Depth.Free;
  end;

  CancelManager := NewManager(2, 2, 2, nil);
  try
    CancelChild := CancelManager.Admit(CancelManager.Root, Names1('record'),
      'child');
    Require((CancelChild.Outcome = 'admitted') and
      (CancelChild.Parent <> nil), 'cancel child');
    Require(CancelManager.Cancel(CancelChild.Parent) = 'cancelled',
      'cancellation');
    Require(CancelManager.CallAction(CancelChild.Parent, 'toolCalls', 'record',
      RecordAction('cancel'), True) = 'cancelled',
      'cancellation blocks later calls');
    Require(CancelManager.Effects = 0, 'cancellation has zero effects');
  finally
    CancelManager.Free;
  end;

  Edited := NewManager(4, 4, 4, Policies1(@ParentBlocked));
  try
    EditChild := Edited.Admit(Edited.Root, Names1('record'), 'edit', nil,
      @PermissiveRecord);
    Require((EditChild.Outcome = 'admitted') and (EditChild.Parent <> nil),
      'edit child');
    Require(Edited.CallAction(EditChild.Parent, 'toolCalls', 'record',
      RecordAction('blocked'), True) = 'policy-denied',
      'final-argument reauthorization');
    Require(Edited.Effects = 0,
      'final-argument reauthorization has zero effects');
  finally
    Edited.Free;
  end;

  WriteLn('Delphi advanced delegation governance: 6/6 passed');
end.
