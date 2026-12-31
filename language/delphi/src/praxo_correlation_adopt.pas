unit praxo_correlation_adopt;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson, praxo_correlation_json, praxo_correlation_types,
  praxo_correlation_codec, praxo_correlation_validation,
  praxo_correlation_envelope;

function PraxoCorrelationAdoptContext(
  const Incoming: TPraxoCorrelationSnapshot; const LocalRunId: UTF8String;
  const Options: TPraxoCorrelationAdoptOptions): TPraxoCorrelationSnapshot;
function PraxoCorrelationAdoptWorkerContext(const Payload: UTF8String;
  const LocalRunId: UTF8String;
  const Options: TPraxoCorrelationAdoptOptions): TPraxoCorrelationSnapshot;
function PraxoCorrelationAdoptMcpContext(Meta: TJSONData;
  const LocalRunId: UTF8String;
  const Options: TPraxoCorrelationAdoptOptions): TPraxoCorrelationSnapshot;

implementation

function ValidateTrusted(const Snapshot: TPraxoCorrelationSnapshot;
  Untrusted: Boolean): TPraxoCorrelationSnapshot;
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

function ProjectUntrusted(const Ref: TPraxoCorrelationRef): TPraxoCorrelationRef;
begin
  Result := Ref;
  Result.Verified := False;
end;

function PraxoCorrelationAdoptContext(
  const Incoming: TPraxoCorrelationSnapshot; const LocalRunId: UTF8String;
  const Options: TPraxoCorrelationAdoptOptions): TPraxoCorrelationSnapshot;
var
  ValidatedIncoming, Clean: TPraxoCorrelationSnapshot;
  RunId: UTF8String;
  i: Integer;
  Ref: TPraxoCorrelationRef;
  Link, NewLink: TPraxoCorrelationLink;
  Links: TPraxoCorrelationLinkArray;
  Obj: TJSONObject;
  Found: Boolean;
begin
  ValidatedIncoming := ValidateTrusted(Incoming, True);
  if not ValidatedIncoming.HasRunId then
    PraxoCorrelationRaiseInvalid('propagated context has no runId');
  RunId := PraxoCorrelationValidID(LocalRunId);
  if RunId = ValidatedIncoming.RunId then
    PraxoCorrelationRaiseInvalid('adopted runId must differ from propagated runId');
  Clean := Default(TPraxoCorrelationSnapshot);
  Clean.HasRunId := True;
  Clean.RunId := RunId;
  Clean.HasRootRunId := True;
  Clean.RootRunId := RunId;
  if Options.HasSessionId then
  begin
    Clean.HasSessionId := True;
    Clean.SessionId := Options.SessionId;
  end
  else if ValidatedIncoming.HasSessionId then
  begin
    Clean.HasSessionId := True;
    Clean.SessionId := ValidatedIncoming.SessionId;
  end;
  if ValidatedIncoming.HasCorrelationRef then
  begin
    Clean.HasCorrelationRef := True;
    Clean.CorrelationRef := ProjectUntrusted(ValidatedIncoming.CorrelationRef);
  end;
  if ValidatedIncoming.HasSessionRef then
  begin
    Clean.HasSessionRef := True;
    Clean.SessionRef := ProjectUntrusted(ValidatedIncoming.SessionRef);
  end;
  if ValidatedIncoming.HasProcessRef then
  begin
    Clean.HasProcessRef := True;
    Clean.ProcessRef := ProjectUntrusted(ValidatedIncoming.ProcessRef);
  end;
  if ValidatedIncoming.HasCheckpointRef then
  begin
    Clean.HasCheckpointRef := True;
    Clean.CheckpointRef := ProjectUntrusted(ValidatedIncoming.CheckpointRef);
  end;
  if Options.HasHostScopeRef then
  begin
    Obj := PraxoCorrelationRefToJSON(Options.HostScopeRef);
    try
      Ref := PraxoCorrelationValidateRef(Obj, 'scope', False);
    finally
      Obj.Free;
    end;
    Clean.HasScopeRef := True;
    Clean.ScopeRef := Ref;
  end;
  for i := 0 to High(ValidatedIncoming.DomainRefs) do
  begin
    if Length(Clean.DomainRefs) >=
      PraxoCorrelationMaxWorkerEnvelopeDomainRefs then
      Break;
    SetLength(Clean.DomainRefs, Length(Clean.DomainRefs) + 1);
    Clean.DomainRefs[High(Clean.DomainRefs)] :=
      ProjectUntrusted(ValidatedIncoming.DomainRefs[i]);
  end;
  SetLength(Links, 0);
  for i := 0 to High(ValidatedIncoming.CausalLinks) do
  begin
    Link.EdgeType := ValidatedIncoming.CausalLinks[i].EdgeType;
    Link.Target := ProjectUntrusted(ValidatedIncoming.CausalLinks[i].Target);
    SetLength(Links, Length(Links) + 1);
    Links[High(Links)] := Link;
  end;
  NewLink.EdgeType := 'links-run';
  NewLink.Target := PraxoCorrelationMakeRef('praxo-core', 'run',
    ValidatedIncoming.RunId, '', False);
  Found := False;
  for i := 0 to High(Links) do
    if PraxoCorrelationLinkKeyEqual(Links[i], NewLink) then
    begin
      Found := True;
      Break;
    end;
  if not Found then
  begin
    SetLength(Links, Length(Links) + 1);
    Links[High(Links)] := NewLink;
  end;
  if Length(Links) > PraxoCorrelationMaxCausalLinks then
    PraxoCorrelationRaiseInvalid('adopted causalLinks exceed snapshot limit');
  Clean.CausalLinks := Links;
  Result := ValidateTrusted(Clean, False);
end;

function PraxoCorrelationAdoptWorkerContext(const Payload: UTF8String;
  const LocalRunId: UTF8String;
  const Options: TPraxoCorrelationAdoptOptions): TPraxoCorrelationSnapshot;
var
  Incoming: TPraxoCorrelationSnapshot;
begin
  Incoming := PraxoCorrelationDecodeWorker(Payload);
  Result := PraxoCorrelationAdoptContext(Incoming, LocalRunId, Options);
end;

function PraxoCorrelationAdoptMcpContext(Meta: TJSONData;
  const LocalRunId: UTF8String;
  const Options: TPraxoCorrelationAdoptOptions): TPraxoCorrelationSnapshot;
var
  Incoming: TPraxoCorrelationSnapshot;
begin
  Incoming := PraxoCorrelationDecodeMCPMeta(Meta);
  Result := PraxoCorrelationAdoptContext(Incoming, LocalRunId, Options);
end;

end.
