unit spec04_governance_tests;
{$mode objfpc}{$H+}

interface

procedure RunSpec04GovernanceSuite;

implementation

uses
  SysUtils, Classes, fpjson, praxo, praxo_agent, praxo_execution,
  praxo_candidate_types, praxo_candidate, praxo_candidate_errors,
  praxo_contract04_json, spec04_support;

type
  TGovernanceHost = class(TPraxoAgentHost)
  public
    Script: TJSONArray;
    NextCall: Integer;
    InvokedNames: TPraxoStringArray;
    InvokedArguments: array of TJSONObject;
    Events: TStringList;
    LastMessages: TJSONArray;
    constructor CreateScript(AScript: TJSONArray);
    destructor Destroy; override;
    function Generate(Messages: TJSONArray): TJSONObject; override;
    function Invoke(const Name: UTF8String; Arguments: TJSONObject): TJSONData; override;
    procedure Emit(const EventType: UTF8String); override;
  end;

  TGovernanceMiddleware = class
  public
    Patch: TJSONObject;
    RenameTo: UTF8String;
    procedure BeforeTool(Call: TPraxoEffectiveCall);
  end;

var
  GovPolicyDef: TJSONObject;
  GovPolicyErrorOnTool: UTF8String;
  GovLastAuthorized: UTF8String;
  GovHasLastAuthorized: Boolean;
  GovInterruptMode: UTF8String;
  GovInterruptArgs: TJSONObject;
  GovApprovalPatch: TJSONObject;

constructor TGovernanceHost.CreateScript(AScript: TJSONArray);
begin
  inherited Create;
  Script := TJSONArray(AScript.Clone);
  NextCall := 0;
  InvokedNames := nil;
  SetLength(InvokedArguments, 0);
  Events := TStringList.Create;
  LastMessages := nil;
end;

destructor TGovernanceHost.Destroy;
var
  Index: Integer;
begin
  for Index := 0 to High(InvokedArguments) do
    InvokedArguments[Index].Free;
  if LastMessages <> nil then
    LastMessages.Free;
  Events.Free;
  Script.Free;
  inherited Destroy;
end;

function TGovernanceHost.Generate(Messages: TJSONArray): TJSONObject;
var
  Item: TJSONObject;
  Data: TJSONData;
begin
  if LastMessages <> nil then
    LastMessages.Free;
  LastMessages := TJSONArray(Messages.Clone);
  if NextCall >= Script.Count then
    raise Exception.Create('script exhausted');
  Item := TJSONObject(Script.Items[NextCall].Clone);
  Inc(NextCall);
  Result := Item;
  Data := Result.Find('content');
  if Data = nil then
    Result.Add('content', '')
  else if Data.JSONType <> jtString then
    raise Exception.Create('script content must be string');
end;

function TGovernanceHost.Invoke(const Name: UTF8String;
  Arguments: TJSONObject): TJSONData;
begin
  SetLength(InvokedNames, Length(InvokedNames) + 1);
  InvokedNames[High(InvokedNames)] := Name;
  SetLength(InvokedArguments, Length(InvokedArguments) + 1);
  if Arguments <> nil then
    InvokedArguments[High(InvokedArguments)] := TJSONObject(Arguments.Clone)
  else
    InvokedArguments[High(InvokedArguments)] := TJSONObject.Create;
  Result := TJSONString.Create('recorded');
end;

procedure TGovernanceHost.Emit(const EventType: UTF8String);
begin
  Events.Add(EventType);
end;

procedure TGovernanceMiddleware.BeforeTool(Call: TPraxoEffectiveCall);
begin
  if Patch <> nil then
    PraxoContract04MergeJsonObject(Call.Arguments, Patch);
  if RenameTo <> '' then
    Call.Name := RenameTo;
end;

function GovAuthorize(const Kind, ToolName: UTF8String;
  Arguments: TJSONObject): Boolean;
var
  DenyData, PathData, AllowValues: TJSONData;
  DenyList, AllowList: TJSONArray;
  Index: Integer;
  Path, Segment: UTF8String;
  Value: TJSONData;
  Allowed: Boolean;
  StartPos, DotPos: Integer;
begin
  if Kind <> 'tool.invoke' then
    Exit(True);
  GovLastAuthorized := ToolName;
  GovHasLastAuthorized := True;
  if (GovPolicyErrorOnTool <> '') and (ToolName = GovPolicyErrorOnTool) then
    raise Exception.Create('backend failed');
  if GovPolicyDef <> nil then
  begin
    DenyData := GovPolicyDef.Find('denyTools');
    if (DenyData <> nil) and (DenyData.JSONType = jtArray) then
    begin
      DenyList := TJSONArray(DenyData);
      for Index := 0 to DenyList.Count - 1 do
        if (DenyList.Items[Index].JSONType = jtString) and
          (DenyList.Items[Index].AsString = ToolName) then
          Exit(False);
    end;
    PathData := GovPolicyDef.Find('allowNestedPath');
    if (PathData = nil) or (PathData.JSONType <> jtString) then
      PathData := GovPolicyDef.Find('allowArgument');
    if (PathData <> nil) and (PathData.JSONType = jtString) then
    begin
      Path := PathData.AsString;
      Value := Arguments;
      StartPos := 1;
      while StartPos <= Length(Path) + 1 do
      begin
        DotPos := Pos('.', Copy(Path, StartPos, MaxInt));
        if DotPos > 0 then
          Segment := Copy(Path, StartPos, DotPos - 1)
        else
          Segment := Copy(Path, StartPos, MaxInt);
        if (Value <> nil) and (Value.JSONType = jtObject) then
          Value := TJSONObject(Value).Find(Segment)
        else
          Value := nil;
        if DotPos = 0 then
          Break;
        Inc(StartPos, DotPos);
      end;
      Allowed := False;
      AllowValues := GovPolicyDef.Find('allowValues');
      if (AllowValues <> nil) and (AllowValues.JSONType = jtArray) then
      begin
        AllowList := TJSONArray(AllowValues);
        for Index := 0 to AllowList.Count - 1 do
          if (Value <> nil) and PraxoJSONEqual(Value, AllowList.Items[Index]) then
            Allowed := True;
      end;
      if not Allowed then
        Exit(False);
    end;
  end;
  Result := True;
end;

function GovOnInterruptDecision(
  const Interrupt: TPraxoAgentInterrupt): TPraxoAgentDecision;
begin
  Result.Action := PraxoInterruptApprove;
  Result.HasArguments := False;
  Result.Arguments := nil;
  Result.Response := '';
  Result.Reason := '';
  if GovApprovalPatch <> nil then
    PraxoContract04MergeJsonObject(Interrupt.Arguments, GovApprovalPatch);
  if GovInterruptMode = 'edit' then
  begin
    Result.Action := PraxoInterruptEdit;
    Result.HasArguments := True;
    if GovInterruptArgs <> nil then
      Result.Arguments := TJSONObject(GovInterruptArgs.Clone)
    else
      Result.Arguments := TJSONObject.Create;
  end
  else if GovInterruptMode = 'reject' then
  begin
    Result.Action := PraxoInterruptReject;
    Result.Reason := 'fixture rejected';
  end;
end;

function GovernanceEventsEqual(Host: TGovernanceHost;
  Expected: TJSONData): Boolean;
var
  List: TJSONArray;
  Index: Integer;
begin
  if (Expected = nil) or (Expected.JSONType <> jtArray) then
    Exit(False);
  List := TJSONArray(Expected);
  if List.Count <> Host.Events.Count then
    Exit(False);
  for Index := 0 to List.Count - 1 do
    if (List.Items[Index].JSONType <> jtString) or
      (List.Items[Index].AsString <> Host.Events.Strings[Index]) then
      Exit(False);
  Result := True;
end;

function GovernanceInvokedArgsEqual(Host: TGovernanceHost;
  Expected: TJSONData): Boolean;
var
  List: TJSONArray;
  Index: Integer;
begin
  if (Expected = nil) or (Expected.JSONType <> jtArray) then
    Exit(False);
  List := TJSONArray(Expected);
  if List.Count <> Length(Host.InvokedArguments) then
    Exit(False);
  for Index := 0 to List.Count - 1 do
    if not PraxoJSONEqual(List.Items[Index], Host.InvokedArguments[Index]) then
      Exit(False);
  Result := True;
end;

function GovernanceInvokedNamesEqual(Host: TGovernanceHost;
  Expected: TJSONData): Boolean;
var
  List: TJSONArray;
  Index: Integer;
begin
  if (Expected = nil) or (Expected.JSONType <> jtArray) then
    Exit(False);
  List := TJSONArray(Expected);
  if List.Count <> Length(Host.InvokedNames) then
    Exit(False);
  for Index := 0 to List.Count - 1 do
    if (List.Items[Index].JSONType <> jtString) or
      (List.Items[Index].AsString <> Host.InvokedNames[Index]) then
      Exit(False);
  Result := True;
end;

function GovernanceMatches(Expected: TJSONObject; HasFailure: Boolean;
  const FailureCode, FailureMessage: UTF8String; HasResult: Boolean;
  const Output: UTF8String; Host: TGovernanceHost): Boolean;
var
  Data: TJSONData;
  ExpectedError: Boolean;
  Index: Integer;
begin
  Result := False;
  Data := Expected.Find('error');
  if (Data <> nil) and (Data.JSONType = jtBoolean) then
    ExpectedError := Data.AsBoolean
  else
    ExpectedError := False;
  if ExpectedError <> HasFailure then
    Exit;
  Data := Expected.Find('errorCode');
  if Data <> nil then
    if (Data.JSONType <> jtString) or not HasFailure or
      (FailureCode <> Data.AsString) then
      Exit;
  Data := Expected.Find('errorContains');
  if Data <> nil then
    if (Data.JSONType <> jtString) or not HasFailure or
      (Pos(Data.AsString, FailureMessage) = 0) then
      Exit;
  Data := Expected.Find('output');
  if Data <> nil then
    if (Data.JSONType <> jtString) or not HasResult or
      (Output <> Data.AsString) then
      Exit;
  Data := Expected.Find('toolInvocations');
  if Data <> nil then
    if (Data.JSONType <> jtNumber) or
      (Data.AsInt64 <> Length(Host.InvokedArguments)) then
      Exit;
  Data := Expected.Find('events');
  if Data <> nil then
    if not GovernanceEventsEqual(Host, Data) then
      Exit;
  Data := Expected.Find('invokedArguments');
  if Data <> nil then
    if not GovernanceInvokedArgsEqual(Host, Data) then
      Exit;
  Data := Expected.Find('invokedToolNames');
  if Data <> nil then
    if not GovernanceInvokedNamesEqual(Host, Data) then
      Exit;
  Data := Expected.Find('lastAuthorizedToolName');
  if Data <> nil then
    if (Data.JSONType <> jtString) or not GovHasLastAuthorized or
      (GovLastAuthorized <> Data.AsString) then
      Exit;
  Index := 0;
  if Index = 0 then ;
  Result := True;
end;

procedure CheckGovernanceHistory(Host: TGovernanceHost);
var
  Calls, Results: TJSONArray;
  MessageObj, CallObj: TJSONObject;
  MessageData, CallsData, ArgsData: TJSONData;
  Index, CallIndex, ToolIndex: Integer;
begin
  Calls := TJSONArray.Create;
  Results := TJSONArray.Create;
  try
    if Host.LastMessages <> nil then
      for Index := 0 to Host.LastMessages.Count - 1 do
      begin
        if Host.LastMessages.Items[Index].JSONType <> jtObject then
          Continue;
        MessageObj := TJSONObject(Host.LastMessages.Items[Index]);
        if (MessageObj.Find('role') <> nil) and
          (MessageObj.Find('role').JSONType = jtString) then
        begin
          if MessageObj.Find('role').AsString = 'tool' then
            Results.Add(MessageObj.Clone)
          else if MessageObj.Find('role').AsString = 'assistant' then
          begin
            CallsData := MessageObj.Find('toolCalls');
            if (CallsData <> nil) and (CallsData.JSONType = jtArray) then
              for CallIndex := 0 to TJSONArray(CallsData).Count - 1 do
                Calls.Add(TJSONArray(CallsData).Items[CallIndex].Clone);
          end;
        end;
      end;
    Check04(Calls.Count = Length(Host.InvokedArguments),
      'final history call count');
    for Index := 0 to Calls.Count - 1 do
    begin
      CallObj := TJSONObject(Calls.Items[Index]);
      ArgsData := CallObj.Find('arguments');
      Check04((ArgsData <> nil) and
        PraxoJSONEqual(ArgsData, Host.InvokedArguments[Index]),
        'final arguments/history');
      MessageData := CallObj.Find('name');
      Check04((MessageData <> nil) and (MessageData.JSONType = jtString) and
        (MessageData.AsString = Host.InvokedNames[Index]),
        'final names/history');
    end;
    Check04(Calls.Count = Results.Count, 'final ids/history count');
    ToolIndex := 0;
    for Index := 0 to Results.Count - 1 do
    begin
      MessageObj := TJSONObject(Results.Items[Index]);
      MessageData := MessageObj.Find('toolId');
      CallObj := TJSONObject(Calls.Items[Index]);
      Check04((MessageData <> nil) and (MessageData.JSONType = jtString) and
        (CallObj.Find('id') <> nil) and
        (CallObj.Find('id').JSONType = jtString) and
        (MessageData.AsString = CallObj.Find('id').AsString),
        'final ids/history');
      Inc(ToolIndex);
    end;
  finally
    Calls.Free;
    Results.Free;
  end;
end;

procedure RunSpec04GovernanceSuite;
var
  Fixture: TJSONData;
  Vectors: TJSONArray;
  Seams: TJSONObject;
  Index, Common, Skipped: Integer;
  Vector, Expectation, Expected: TJSONObject;
  Scope, RequiresSeam, InterruptTool: UTF8String;
  Host: TGovernanceHost;
  Middleware: TGovernanceMiddleware;
  Names: TPraxoStringArray;
  Options: TPraxoCandidateOptions;
  HasFailure, HasResult, Matched: Boolean;
  FailureCode, FailureMessage, ResultOutput: UTF8String;
  RunResult: TPraxoAgentResult;
  Accepted: TJSONArray;
  Data: TJSONData;
  ExpectedText: UTF8String;
  AcceptedIndex: Integer;
begin
  Fixture := GovernanceFixture04();
  try
    Vectors := TJSONArray(TJSONObject(Fixture).Find('vectors'));
    Seams := nil;
    if (TJSONObject(Fixture).Find('seams') <> nil) and
      (TJSONObject(Fixture).Find('seams').JSONType = jtObject) then
      Seams := TJSONObject(TJSONObject(Fixture).Find('seams'));
    Common := 0;
    Skipped := 0;
    for Index := 0 to Vectors.Count - 1 do
    begin
      Vector := TJSONObject(Vectors.Items[Index]);
      Scope := OptString04(Vector, 'scope');
      if Scope = 'seam' then
      begin
        RequiresSeam := OptString04(Vector, 'requiresSeam');
        Check04((Seams <> nil) and (Seams.Find(RequiresSeam) <> nil),
          'seam skip must be declared in fixture seams');
        Inc(Skipped);
        Continue;
      end;
      Names := GetStrArray04(Vector, 'tools');
      Host := TGovernanceHost.CreateScript(TJSONArray(Vector.Find('script')));
      try
        GovPolicyDef := nil;
        Data := Vector.Find('policy');
        if (Data <> nil) and (Data.JSONType = jtObject) then
          GovPolicyDef := TJSONObject(Data);
        GovPolicyErrorOnTool := OptString04(Vector, 'policyErrorOnTool');
        GovLastAuthorized := '';
        GovHasLastAuthorized := False;
        GovInterruptMode := '';
        GovInterruptArgs := nil;
        GovApprovalPatch := nil;
        Options := PraxoCandidateOptionsNew;
        Options.Authorize := @GovAuthorize;
        Options.RequirePolicy := True;
        Options.AllowWithoutPolicy := False;
        Options.HasToolScope := True;
        Options.AllowedTools := Names;
        Options.AllowAllRegisteredTools := False;
        Options.RequireToolScope := True;
        Options.MaxSteps := 8;
        Data := Vector.Find('maxSteps');
        if (Data <> nil) and (Data.JSONType = jtNumber) then
          Options.MaxSteps := Data.AsInteger;
        Middleware := TGovernanceMiddleware.Create;
        Middleware.Patch := nil;
        Middleware.RenameTo := OptString04(Vector, 'beforeToolRename');
        Data := Vector.Find('beforeToolDeepPatch');
        if Data = nil then
          Data := Vector.Find('beforeToolPatch');
        if (Data <> nil) and (Data.JSONType = jtObject) then
          Middleware.Patch := TJSONObject(Data.Clone);
        SetLength(Options.Middleware, 1);
        Options.Middleware[0].BeforeRun := nil;
        Options.Middleware[0].AfterRun := nil;
        Options.Middleware[0].BeforeTool := @Middleware.BeforeTool;
        InterruptTool := OptString04(Vector, 'interruptTool');
        if (Vector.Find('interruptTool') <> nil) and
          (Vector.Find('interruptTool').JSONType = jtString) then
        begin
          Options.InterruptOn := Names04([InterruptTool]);
          GovInterruptMode := OptString04(Vector, 'interrupt');
          Data := Vector.Find('interruptArguments');
          if (Data <> nil) and (Data.JSONType = jtObject) then
            GovInterruptArgs := TJSONObject(Data.Clone);
          Data := Vector.Find('approvalCallbackPatch');
          if (Data <> nil) and (Data.JSONType = jtObject) then
            GovApprovalPatch := TJSONObject(Data.Clone);
          Options.OnInterruptDecision := @GovOnInterruptDecision;
        end;
        HasFailure := False;
        FailureCode := '';
        FailureMessage := '';
        HasResult := False;
        ResultOutput := '';
        RunResult.Output := '';
        RunResult.Steps := 0;
        RunResult.InputTokens := 0;
        RunResult.OutputTokens := 0;
        RunResult.Messages := nil;
        try
          RunResult := PraxoCandidateRun(Host, 'go', Options);
          HasResult := True;
          ResultOutput := RunResult.Output;
        except
          on E: Exception do
          begin
            HasFailure := True;
            FailureMessage := E.Message;
            if E is EPraxoExecutionError then
              FailureCode := EPraxoExecutionError(E).Code
            else
              FailureCode := '';
          end;
        end;
        Expectation := TJSONObject(Vector.Find('expect'));
        Accepted := nil;
        Data := Expectation.Find('acceptedOutcomes');
        if (Data <> nil) and (Data.JSONType = jtArray) then
          Accepted := TJSONArray(Data);
        Matched := False;
        if Accepted <> nil then
        begin
          for AcceptedIndex := 0 to Accepted.Count - 1 do
            if Accepted.Items[AcceptedIndex].JSONType = jtObject then
              if GovernanceMatches(TJSONObject(Accepted.Items[AcceptedIndex]),
                HasFailure, FailureCode, FailureMessage, HasResult,
                ResultOutput, Host) then
              begin
                Matched := True;
                Break;
              end;
        end
        else if GovernanceMatches(Expectation, HasFailure, FailureCode,
          FailureMessage, HasResult, ResultOutput, Host) then
          Matched := True;
        ExpectedText := OptString04(Vector, 'id');
        Check04(Matched, ExpectedText + ': failure=' +
          BoolToStr(HasFailure, True) + ' code=' + FailureCode +
          ' msg=' + FailureMessage + ' effects=' +
          IntToStr(Length(Host.InvokedArguments)) + ' output=' +
          ResultOutput);
        if (not HasFailure) and (Length(Host.InvokedArguments) > 0) then
          CheckGovernanceHistory(Host);
        if HasResult and (RunResult.Messages <> nil) then
          RunResult.Messages.Free;
        Middleware.Patch.Free;
        Middleware.Free;
        GovInterruptArgs.Free;
        GovApprovalPatch.Free;
        Inc(Common);
      finally
        Host.Free;
      end;
    end;
    Check04((Common = 11) and (Skipped = 1),
      'complete active governance inventory');
    WriteLn('SPEC04 governance common=', Common,
      ' passed; skipped=', Skipped,
      ' Go-only on-tool-call seam');
  finally
    Fixture.Free;
  end;
end;

end.
