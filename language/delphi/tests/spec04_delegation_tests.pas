unit spec04_delegation_tests;
{$mode objfpc}{$H+}

interface

procedure RunSpec04DelegationSuite;

implementation

uses
  SysUtils, Classes, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_contract04_json, praxo_contract04_schema, praxo_contract04_types,
  praxo_contract04_delegation, spec04_support;

function SnapshotPolicy04(const Kind, SessionId, ToolName: UTF8String;
  Arguments: TJSONObject): TPraxoContract04PolicyDecision;
begin
  Result.Allowed := (Arguments <> nil) and
    (PraxoContract04FieldText(Arguments, 'value') = 'original');
  Result.Reason := '';
end;

function FindNode04(Nodes: TStringList;
  const Id: UTF8String): TPraxoContract04Parent;
var
  Index: Integer;
begin
  Result := nil;
  if (Nodes = nil) or (Id = '') then
    Exit;
  Index := Nodes.IndexOf(Id);
  if Index >= 0 then
    Result := TPraxoContract04Parent(Nodes.Objects[Index]);
end;

function FindReservation04(Reservations: TStringList;
  const Id: UTF8String): TPraxoContract04Reservation;
var
  Index: Integer;
begin
  Result := nil;
  if (Reservations = nil) or (Id = '') then
    Exit;
  Index := Reservations.IndexOf(Id);
  if Index >= 0 then
    Result := TPraxoContract04Reservation(Reservations.Objects[Index]);
end;

procedure TestDelegationTraces;
var
  Fixture: TJSONData;
  Cases: TJSONArray;
  Index, StepIndex, Traces, Steps: Integer;
  Item, StepObj, RootSource, Expect, ConsumedObj: TJSONObject;
  Root: TJSONObject;
  RootData: TJSONData;
  Manager: TPraxoContract04Delegation;
  Nodes, Reservations: TStringList;
  ParentNode: TPraxoContract04Parent;
  Reservation: TPraxoContract04Reservation;
  Outcome, Op, IdText, ReservationId, ParentId: UTF8String;
  Admission: TPraxoContract04Admission;
  Reserved: TPraxoContract04ReservationResult;
  StepsArray: TJSONArray;
  Tools, DeniedTools: TPraxoStringArray;
  ConsumedData: TJSONData;
begin
  Fixture := DelegationFixture04();
  try
    Cases := TJSONArray(TJSONObject(Fixture).Find('cases'));
    Traces := 0;
    Steps := 0;
    for Index := 0 to Cases.Count - 1 do
    begin
      Item := TJSONObject(Cases.Items[Index]);
      RootData := TJSONObject(Fixture).Find('root');
      Root := TJSONObject(Copy04(RootData));
      if (Item.Find('root') <> nil) and
        (Item.Find('root').JSONType = jtObject) then
      begin
        RootSource := TJSONObject(Item.Find('root'));
        PraxoContract04MergeJsonObject(Root, RootSource);
      end;
      Manager := TPraxoContract04Delegation.Create(
        PraxoContract04FieldOf(Root, 'maxDepth'),
        TJSONObject(PraxoContract04FieldOf(Root, 'limits')),
        GetStrArray04(Root, 'tools'), GetStrArray04(Root, 'delegable'),
        GetStrArray04(Root, 'ceiling'), nil, nil,
        GetStrArray04(Root, 'deniedTools'),
        PraxoContract04FieldBool(Root, 'policyError', False));
      Root.Free;
      Nodes := TStringList.Create;
      Nodes.CaseSensitive := True;
      Nodes.AddObject('root', Manager.Root);
      Reservations := TStringList.Create;
      Reservations.CaseSensitive := True;
      try
        StepsArray := TJSONArray(Item.Find('steps'));
        for StepIndex := 0 to StepsArray.Count - 1 do
        begin
          StepObj := TJSONObject(StepsArray.Items[StepIndex]);
          IdText := OptString04(StepObj, 'id');
          ReservationId := OptString04(StepObj, 'reservation');
          Op := OptString04(StepObj, 'op');
          Outcome := '';
          if Op = 'launch' then
          begin
            ParentId := OptString04(StepObj, 'parent');
            ParentNode := FindNode04(Nodes, ParentId);
            Tools := GetStrArray04(StepObj, 'tools');
            DeniedTools := GetStrArray04(StepObj, 'deniedTools');
            Admission := Manager.Admit(ParentNode, Tools, IdText, DeniedTools,
              nil, StepObj);
            Outcome := Admission.Outcome;
            if (Admission.Parent <> nil) and (IdText <> '') then
              Nodes.AddObject(IdText, Admission.Parent);
          end
          else if Op = 'reserve' then
          begin
            ParentNode := FindNode04(Nodes, IdText);
            Reserved := Manager.Reserve(ParentNode, OptString04(StepObj, 'unit'),
              ReservationId, OptString04(StepObj, 'tool'));
            Outcome := Reserved.Outcome;
            if (Reserved.Reservation <> nil) and (ReservationId <> '') then
              Reservations.AddObject(ReservationId, Reserved.Reservation);
          end
          else if Op = 'dispatch' then
          begin
            Reservation := FindReservation04(Reservations, ReservationId);
            Outcome := Manager.Dispatch(Reservation);
          end
          else if Op = 'release' then
          begin
            Reservation := FindReservation04(Reservations, ReservationId);
            Outcome := Manager.Release(Reservation);
          end
          else if Op = 'cancel' then
          begin
            ParentNode := FindNode04(Nodes, IdText);
            Outcome := Manager.Cancel(ParentNode);
          end
          else if Op = 'call' then
          begin
            ParentNode := FindNode04(Nodes, IdText);
            Outcome := Manager.Call(ParentNode, OptString04(StepObj, 'unit'),
              OptString04(StepObj, 'tool'));
          end
          else
            raise Exception.Create('unknown native trace operation: ' + Op);
          Check04(Outcome = OptString04(StepObj, 'expect'),
            OptString04(Item, 'id') + ' step ' + IntToStr(Steps) +
            ' op=' + Op + ' got=' + Outcome + ' want=' +
            OptString04(StepObj, 'expect'));
          Inc(Steps);
        end;
        Expect := TJSONObject(Item.Find('expect'));
        Check04(Manager.Effects = PraxoContract04FieldInt(Expect, 'effects', 0),
          OptString04(Item, 'id') + ' effects');
        ConsumedData := Expect.Find('consumed');
        ConsumedObj := nil;
        if (ConsumedData <> nil) and (ConsumedData.JSONType = jtObject) then
          ConsumedObj := TJSONObject(ConsumedData);
        Check04(PraxoContract04FieldInt(ConsumedObj, 'childRuns', 0) =
          Manager.Consumed('childRuns'), OptString04(Item, 'id') +
          ' childRuns');
        Check04(PraxoContract04FieldInt(ConsumedObj, 'modelCalls', 0) =
          Manager.Consumed('modelCalls'), OptString04(Item, 'id') +
          ' modelCalls');
        Check04(PraxoContract04FieldInt(ConsumedObj, 'toolCalls', 0) =
          Manager.Consumed('toolCalls'), OptString04(Item, 'id') +
          ' toolCalls');
        Inc(Traces);
      finally
        Reservations.Free;
        Nodes.Free;
      end;
    end;
    Check04(Traces = 17, '17 native delegation traces');
    WriteLn('SPEC04 delegation traces=', Traces, ' steps=', Steps,
      ' passed');
  finally
    Fixture.Free;
  end;
end;

procedure TestDelegationEdges;
const
  InvalidLimits: array[0..6] of UTF8String = (
    '{}',
    '{"childRuns":1,"modelCalls":1}',
    '{"childRuns":true,"modelCalls":1,"toolCalls":1}',
    '{"childRuns":1.0,"modelCalls":1,"toolCalls":1}',
    '{"childRuns":-1,"modelCalls":1,"toolCalls":1}',
    '{"childRuns":2147483648,"modelCalls":1,"toolCalls":1}',
    '{"childRuns":1,"modelCalls":1,"toolCalls":1,"other":1}'
  );
  InvalidDepths: array[0..4] of UTF8String = (
    'null', 'true', '0.5', '-1', '2147483648'
  );
var
  Index, Checks: Integer;
  LimitsData, DepthData: TJSONData;
  Manager, Foreign: TPraxoContract04Delegation;
  Rejected: Boolean;
  First, Second: TPraxoContract04ReservationResult;
  Arguments: TJSONObject;
  Policies: TPraxoContract04PolicyArray;
  Action: TPraxoContract04Action;
  Reserved: TPraxoContract04ReservationResult;
begin
  Checks := 0;
  for Index := 0 to High(InvalidLimits) do
  begin
    LimitsData := PraxoParseJSON(InvalidLimits[Index]);
    Rejected := False;
    Manager := nil;
    try
      try
        Manager := TPraxoContract04Delegation.Create(JsonInt04(1),
          TJSONObject(LimitsData), nil, nil, nil);
      except
        on E: EPraxoExecutionError do
          Rejected := E.Code = 'AGENT_INVALID_OPTIONS';
        on E: Exception do
          Rejected := False;
      end;
    finally
      LimitsData.Free;
    end;
    Check04(Rejected, 'invalid explicit root limits ' + InvalidLimits[Index]);
  end;
  for Index := 0 to High(InvalidDepths) do
  begin
    DepthData := PraxoParseJSON(InvalidDepths[Index]);
    LimitsData := PraxoParseJSON(
      '{"childRuns":0,"modelCalls":0,"toolCalls":0}');
    Rejected := False;
    Manager := nil;
    try
      try
        Manager := TPraxoContract04Delegation.Create(DepthData,
          TJSONObject(LimitsData), nil, nil, nil);
      except
        on E: EPraxoExecutionError do
          Rejected := E.Code = 'AGENT_INVALID_OPTIONS';
        on E: Exception do
          Rejected := False;
      end;
    finally
      LimitsData.Free;
      DepthData.Free;
    end;
    Check04(Rejected, 'invalid depth ' + InvalidDepths[Index]);
  end;
  LimitsData := PraxoParseJSON(
    '{"childRuns":1,"modelCalls":1,"toolCalls":1}');
  Manager := TPraxoContract04Delegation.Create(JsonInt04(1),
    TJSONObject(LimitsData), Names04(['read']), Names04(['read']),
    Names04(['read']));
  LimitsData.Free;
  First := Manager.Reserve(Manager.Root, 'modelCalls', 'once');
  Check04(Manager.Release(First.Reservation) = 'released',
    'release reservation');
  Inc(Checks);
  Check04(Manager.Reserve(Manager.Root, 'modelCalls', 'once').Outcome =
    'reservation-denied', 'released identity cannot be reused');
  Inc(Checks);
  Check04(Manager.Dispatch(First.Reservation) = 'reservation-denied',
    'released handle cannot dispatch');
  Inc(Checks);
  LimitsData := PraxoParseJSON(
    '{"childRuns":1,"modelCalls":1,"toolCalls":1}');
  Foreign := TPraxoContract04Delegation.Create(JsonInt04(1),
    TJSONObject(LimitsData), nil, nil, nil);
  LimitsData.Free;
  Check04(Manager.Admit(Foreign.Root, nil).Outcome = 'parent-denied',
    'foreign parent handle denied');
  Inc(Checks);
  Arguments := TJSONObject(PraxoParseJSON('{"value":"original"}'));
  SetLength(Policies, 1);
  Policies[0] := @SnapshotPolicy04;
  LimitsData := PraxoParseJSON(
    '{"childRuns":1,"modelCalls":1,"toolCalls":1}');
  Manager := TPraxoContract04Delegation.Create(JsonInt04(1),
    TJSONObject(LimitsData), Names04(['read']), Names04(['read']),
    Names04(['read']), nil, Policies);
  LimitsData.Free;
  Action.Kind := 'tool.invoke';
  Action.SessionId := 'snapshot';
  Action.ToolName := 'read';
  Action.Arguments := Arguments;
  Action.HasArguments := True;
  Reserved := Manager.ReserveAction(Manager.Root, 'toolCalls', 'snapshot',
    'read', Action, True);
  Arguments.Delete('value');
  Arguments.Add('value', 'changed');
  Check04((Reserved.Outcome = 'reserved') and
    (Manager.Dispatch(Reserved.Reservation) = 'dispatched'),
    'reservation owns private argument snapshot');
  Inc(Checks);
  Arguments.Free;
  Check04(Checks = 5, 'delegation edge check count');
  WriteLn('SPEC04 delegation root/reservation edges=', Checks, ' passed');
end;

procedure RunSpec04DelegationSuite;
begin
  TestDelegationTraces;
  TestDelegationEdges;
end;

end.
