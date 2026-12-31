unit praxo_correlation_context;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation;

function PraxoCorrelationResolveContext(HasExplicit: Boolean;
  const Explicit: TPraxoCorrelationSnapshot; HasAmbient: Boolean;
  const Ambient: TPraxoCorrelationSnapshot;
  UntrustedExplicit: Boolean = False): TPraxoCorrelationSnapshot;
function PraxoCorrelationProject(const Snapshot: TPraxoCorrelationSnapshot;
  IncludeScopeRef: Boolean = False;
  IncludeDomainRefs: Boolean = False): TJSONObject;

implementation

function ValidateTyped(const Snapshot: TPraxoCorrelationSnapshot;
  Untrusted: Boolean = False): TPraxoCorrelationSnapshot;
var
  Obj: TJSONObject;
begin
  Obj := PraxoCorrelationSnapshotToJSON(Snapshot);
  try
    Result := PraxoCorrelationSnapshotFromJSON(Obj, Untrusted);
  finally
    Obj.Free;
  end;
end;

function PraxoCorrelationResolveContext(HasExplicit: Boolean;
  const Explicit: TPraxoCorrelationSnapshot; HasAmbient: Boolean;
  const Ambient: TPraxoCorrelationSnapshot;
  UntrustedExplicit: Boolean): TPraxoCorrelationSnapshot;
var
  A, E, Merged: TPraxoCorrelationSnapshot;
  i, j: Integer;
  Found: Boolean;
  Existing, Item: TPraxoCorrelationRef;
  ExistingLink, ItemLink: TPraxoCorrelationLink;

  procedure CheckString(const LeftPresent: Boolean; const Left: UTF8String;
    const RightPresent: Boolean; const Right: UTF8String; const Name: UTF8String);
  begin
    if LeftPresent and RightPresent and (Left <> '') and (Right <> '') and
      (Left <> Right) then
      PraxoCorrelationRaiseConflict('explicit and ambient disagree on ' + Name);
  end;

  procedure MergeRef(const LeftPresent: Boolean;
    const Left: TPraxoCorrelationRef; const RightPresent: Boolean;
    const Right: TPraxoCorrelationRef; var OutPresent: Boolean;
    var OutRef: TPraxoCorrelationRef; const Name: UTF8String);
  begin
    if LeftPresent and RightPresent then
    begin
      if not PraxoCorrelationRefKeyEqual(Left, Right) then
        PraxoCorrelationRaiseConflict('explicit and ambient disagree on ' + Name);
      OutPresent := True;
      OutRef := Right;
      OutRef.Verified := Left.Verified and Right.Verified;
    end
    else if RightPresent then
    begin
      OutPresent := True;
      OutRef := Right;
    end;
  end;

begin
  if not HasExplicit and not HasAmbient then
    PraxoCorrelationRaiseInvalid('no context provided');
  A := Default(TPraxoCorrelationSnapshot);
  E := Default(TPraxoCorrelationSnapshot);
  if HasAmbient then
    A := ValidateTyped(Ambient, False);
  if HasExplicit then
    E := ValidateTyped(Explicit, UntrustedExplicit);
  Merged := PraxoCorrelationCopySnapshot(A);
  if not HasExplicit then
    Exit(PraxoCorrelationCopySnapshot(A));
  if not HasAmbient then
    Exit(PraxoCorrelationCopySnapshot(E));
  CheckString(A.HasRunId, A.RunId, E.HasRunId, E.RunId, 'runId');
  CheckString(A.HasRootRunId, A.RootRunId, E.HasRootRunId, E.RootRunId, 'rootRunId');
  CheckString(A.HasSessionId, A.SessionId, E.HasSessionId, E.SessionId, 'sessionId');
  CheckString(A.HasParentRunId, A.ParentRunId, E.HasParentRunId, E.ParentRunId,
    'parentRunId');
  MergeRef(A.HasScopeRef, A.ScopeRef, E.HasScopeRef, E.ScopeRef,
    Merged.HasScopeRef, Merged.ScopeRef, 'scopeRef');
  MergeRef(A.HasCorrelationRef, A.CorrelationRef, E.HasCorrelationRef,
    E.CorrelationRef, Merged.HasCorrelationRef, Merged.CorrelationRef,
    'correlationRef');
  MergeRef(A.HasSessionRef, A.SessionRef, E.HasSessionRef, E.SessionRef,
    Merged.HasSessionRef, Merged.SessionRef, 'sessionRef');
  MergeRef(A.HasProcessRef, A.ProcessRef, E.HasProcessRef, E.ProcessRef,
    Merged.HasProcessRef, Merged.ProcessRef, 'processRef');
  MergeRef(A.HasCheckpointRef, A.CheckpointRef, E.HasCheckpointRef,
    E.CheckpointRef, Merged.HasCheckpointRef, Merged.CheckpointRef,
    'checkpointRef');
  if not Merged.HasRunId and E.HasRunId then
  begin
    Merged.HasRunId := True;
    Merged.RunId := E.RunId;
  end;
  if not Merged.HasRootRunId and E.HasRootRunId then
  begin
    Merged.HasRootRunId := True;
    Merged.RootRunId := E.RootRunId;
  end;
  if not Merged.HasSessionId and E.HasSessionId then
  begin
    Merged.HasSessionId := True;
    Merged.SessionId := E.SessionId;
  end;
  if not Merged.HasParentRunId and E.HasParentRunId then
  begin
    Merged.HasParentRunId := True;
    Merged.ParentRunId := E.ParentRunId;
  end;
  if E.HasActionId then
  begin
    Merged.HasActionId := True;
    Merged.ActionId := E.ActionId;
  end;
  if E.HasAttemptId then
  begin
    Merged.HasAttemptId := True;
    Merged.AttemptId := E.AttemptId;
  end;
  for i := 0 to High(E.DomainRefs) do
  begin
    Item := E.DomainRefs[i];
    Found := False;
    for j := 0 to High(Merged.DomainRefs) do
      if PraxoCorrelationRefKeyEqual(Merged.DomainRefs[j], Item) then
      begin
        Existing := Merged.DomainRefs[j];
        Existing.Verified := Existing.Verified or Item.Verified;
        Merged.DomainRefs[j] := Existing;
        Found := True;
        Break;
      end;
    if not Found then
    begin
      SetLength(Merged.DomainRefs, Length(Merged.DomainRefs) + 1);
      Merged.DomainRefs[High(Merged.DomainRefs)] := Item;
    end;
  end;
  for i := 0 to High(E.CausalLinks) do
  begin
    ItemLink := E.CausalLinks[i];
    Found := False;
    for j := 0 to High(Merged.CausalLinks) do
      if PraxoCorrelationLinkKeyEqual(Merged.CausalLinks[j], ItemLink) then
      begin
        ExistingLink := Merged.CausalLinks[j];
        Merged.CausalLinks[j] := ItemLink;
        Found := True;
        Break;
      end;
    if not Found then
    begin
      SetLength(Merged.CausalLinks, Length(Merged.CausalLinks) + 1);
      Merged.CausalLinks[High(Merged.CausalLinks)] := ItemLink;
    end;
  end;
  Result := ValidateTyped(Merged, False);
end;

function PraxoCorrelationProject(const Snapshot: TPraxoCorrelationSnapshot;
  IncludeScopeRef: Boolean; IncludeDomainRefs: Boolean): TJSONObject;
var
  Snap: TPraxoCorrelationSnapshot;
  Arr: TJSONArray;
  i: Integer;
begin
  Snap := ValidateTyped(Snapshot, False);
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'specVersion',
    PraxoCorrelationSpecVersion);
  if Snap.HasRunId then PraxoCorrelationAddString(Result, 'runId', Snap.RunId);
  if Snap.HasRootRunId then
    PraxoCorrelationAddString(Result, 'rootRunId', Snap.RootRunId);
  if Snap.HasParentRunId then
    PraxoCorrelationAddString(Result, 'parentRunId', Snap.ParentRunId);
  if Snap.HasActionId then
    PraxoCorrelationAddString(Result, 'actionId', Snap.ActionId);
  if Snap.HasAttemptId then
    PraxoCorrelationAddString(Result, 'attemptId', Snap.AttemptId);
  if Snap.HasSessionId then
    PraxoCorrelationAddString(Result, 'sessionId', Snap.SessionId);
  if Snap.HasCorrelationRef then
    Result.Add('correlationRef',
      PraxoCorrelationRefToJSON(Snap.CorrelationRef, False));
  if Snap.HasSessionRef then
    Result.Add('sessionRef', PraxoCorrelationRefToJSON(Snap.SessionRef, False));
  if Snap.HasProcessRef then
    Result.Add('processRef', PraxoCorrelationRefToJSON(Snap.ProcessRef, False));
  if Snap.HasCheckpointRef then
    Result.Add('checkpointRef',
      PraxoCorrelationRefToJSON(Snap.CheckpointRef, False));
  if IncludeScopeRef and Snap.HasScopeRef then
    Result.Add('scopeRef', PraxoCorrelationRefToJSON(Snap.ScopeRef, False));
  if IncludeDomainRefs and (Length(Snap.DomainRefs) > 0) then
  begin
    Arr := TJSONArray.Create;
    for i := 0 to High(Snap.DomainRefs) do
      Arr.Add(PraxoCorrelationRefToJSON(Snap.DomainRefs[i], False));
    Result.Add('domainRefs', Arr);
  end;
  if Length(Snap.CausalLinks) > 0 then
  begin
    Arr := TJSONArray.Create;
    for i := 0 to High(Snap.CausalLinks) do
      Arr.Add(PraxoCorrelationLinkToJSON(Snap.CausalLinks[i], False));
    Result.Add('causalLinks', Arr);
  end;
end;

end.
