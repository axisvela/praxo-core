unit praxo_correlation_codec;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types;

function PraxoCorrelationRefToJSON(const Ref: TPraxoCorrelationRef;
  IncludeVerified: Boolean = True): TJSONObject;
function PraxoCorrelationLinkToJSON(const Link: TPraxoCorrelationLink;
  IncludeVerified: Boolean = True): TJSONObject;
function PraxoCorrelationSnapshotToJSON(
  const Snapshot: TPraxoCorrelationSnapshot): TJSONObject;
function PraxoCorrelationCopySnapshot(
  const Snapshot: TPraxoCorrelationSnapshot): TPraxoCorrelationSnapshot;
function PraxoCorrelationRefKeyEqual(const A, B: TPraxoCorrelationRef): Boolean;
function PraxoCorrelationLinkKeyEqual(const A, B: TPraxoCorrelationLink): Boolean;

implementation

function PraxoCorrelationCopySnapshot(
  const Snapshot: TPraxoCorrelationSnapshot): TPraxoCorrelationSnapshot;
var
  i: Integer;
begin
  Result := Snapshot;
  SetLength(Result.DomainRefs, Length(Snapshot.DomainRefs));
  for i := 0 to High(Snapshot.DomainRefs) do
    Result.DomainRefs[i] := Snapshot.DomainRefs[i];
  SetLength(Result.CausalLinks, Length(Snapshot.CausalLinks));
  for i := 0 to High(Snapshot.CausalLinks) do
    Result.CausalLinks[i] := Snapshot.CausalLinks[i];
end;

function PraxoCorrelationRefToJSON(const Ref: TPraxoCorrelationRef;
  IncludeVerified: Boolean): TJSONObject;
begin
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'source', Ref.Source);
  PraxoCorrelationAddString(Result, 'type', Ref.RefType);
  PraxoCorrelationAddString(Result, 'id', Ref.Id);
  if Ref.Version <> '' then
    PraxoCorrelationAddString(Result, 'version', Ref.Version);
  if IncludeVerified then
    PraxoCorrelationAddBool(Result, 'verified', Ref.Verified);
end;

function PraxoCorrelationLinkToJSON(const Link: TPraxoCorrelationLink;
  IncludeVerified: Boolean): TJSONObject;
begin
  Result := TJSONObject.Create;
  PraxoCorrelationAddString(Result, 'type', Link.EdgeType);
  Result.Add('target', PraxoCorrelationRefToJSON(Link.Target, IncludeVerified));
end;

function PraxoCorrelationRefKeyEqual(const A, B: TPraxoCorrelationRef): Boolean;
begin
  Result := (A.Source = B.Source) and (A.RefType = B.RefType) and
    (A.Id = B.Id) and (A.Version = B.Version);
end;

function PraxoCorrelationLinkKeyEqual(const A, B: TPraxoCorrelationLink): Boolean;
begin
  Result := (A.EdgeType = B.EdgeType) and
    PraxoCorrelationRefKeyEqual(A.Target, B.Target);
end;

function PraxoCorrelationSnapshotToJSON(
  const Snapshot: TPraxoCorrelationSnapshot): TJSONObject;
var
  i: Integer;
  Arr: TJSONArray;
begin
  Result := TJSONObject.Create;
  if Snapshot.HasRunId then
    PraxoCorrelationAddString(Result, 'runId', Snapshot.RunId);
  if Snapshot.HasRootRunId then
    PraxoCorrelationAddString(Result, 'rootRunId', Snapshot.RootRunId);
  if Snapshot.HasParentRunId then
    PraxoCorrelationAddString(Result, 'parentRunId', Snapshot.ParentRunId);
  if Snapshot.HasActionId then
    PraxoCorrelationAddString(Result, 'actionId', Snapshot.ActionId);
  if Snapshot.HasAttemptId then
    PraxoCorrelationAddString(Result, 'attemptId', Snapshot.AttemptId);
  if Snapshot.HasSessionId then
    PraxoCorrelationAddString(Result, 'sessionId', Snapshot.SessionId);
  if Snapshot.HasScopeRef then
    Result.Add('scopeRef', PraxoCorrelationRefToJSON(Snapshot.ScopeRef));
  if Snapshot.HasCorrelationRef then
    Result.Add('correlationRef',
      PraxoCorrelationRefToJSON(Snapshot.CorrelationRef));
  if Snapshot.HasSessionRef then
    Result.Add('sessionRef', PraxoCorrelationRefToJSON(Snapshot.SessionRef));
  if Snapshot.HasProcessRef then
    Result.Add('processRef', PraxoCorrelationRefToJSON(Snapshot.ProcessRef));
  if Snapshot.HasCheckpointRef then
    Result.Add('checkpointRef',
      PraxoCorrelationRefToJSON(Snapshot.CheckpointRef));
  if Length(Snapshot.DomainRefs) > 0 then
  begin
    Arr := TJSONArray.Create;
    for i := 0 to High(Snapshot.DomainRefs) do
      Arr.Add(PraxoCorrelationRefToJSON(Snapshot.DomainRefs[i]));
    Result.Add('domainRefs', Arr);
  end;
  if Length(Snapshot.CausalLinks) > 0 then
  begin
    Arr := TJSONArray.Create;
    for i := 0 to High(Snapshot.CausalLinks) do
      Arr.Add(PraxoCorrelationLinkToJSON(Snapshot.CausalLinks[i]));
    Result.Add('causalLinks', Arr);
  end;
end;

end.
