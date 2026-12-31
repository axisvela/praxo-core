unit praxo_correlation_types;
{$mode objfpc}{$H+}

interface

uses
  SysUtils, fpjson;

const
  PraxoCorrelationSpecVersion = '0.5.0';
  PraxoCorrelationProfileName = 'execution-correlation';
  PraxoCorrelationPropagationVersion = '0.5.0';
  PraxoCorrelationPropagationKind = 'praxo/correlation';
  PraxoCorrelationMcpMetaKey = 'praxo.correlation/0.5.0';
  PraxoCorrelationErrorInvalid = 'AGENT_CORRELATION_INVALID';
  PraxoCorrelationErrorConflict = 'AGENT_CORRELATION_CONFLICT';
  PraxoCorrelationMaxSnapshotBytes = 4096;
  PraxoCorrelationMaxEnvelopeBytes = 4096;
  PraxoCorrelationMaxDomainRefs = 32;
  PraxoCorrelationMaxCausalLinks = 16;
  PraxoCorrelationMaxPropagationCausalLinks = 8;
  PraxoCorrelationMaxWorkerEnvelopeDomainRefs = 8;
  PraxoCorrelationMaxRefIdLength = 256;
  PraxoCorrelationMaxRefVersionLength = 64;
  PraxoCorrelationMaxIdLength = 128;
  PraxoCorrelationMaxTraceStateBytes = 512;
  PraxoCorrelationMaxTraceStateMembers = 32;

type
  TPraxoCorrelationRef = record
    Source: UTF8String;
    RefType: UTF8String;
    Id: UTF8String;
    Version: UTF8String;
    Verified: Boolean;
  end;
  TPraxoCorrelationRefArray = array of TPraxoCorrelationRef;

  TPraxoCorrelationLink = record
    EdgeType: UTF8String;
    Target: TPraxoCorrelationRef;
  end;
  TPraxoCorrelationLinkArray = array of TPraxoCorrelationLink;

  TPraxoCorrelationSnapshot = record
    HasRunId: Boolean;
    RunId: UTF8String;
    HasRootRunId: Boolean;
    RootRunId: UTF8String;
    HasParentRunId: Boolean;
    ParentRunId: UTF8String;
    HasActionId: Boolean;
    ActionId: UTF8String;
    HasAttemptId: Boolean;
    AttemptId: UTF8String;
    HasSessionId: Boolean;
    SessionId: UTF8String;
    HasScopeRef: Boolean;
    ScopeRef: TPraxoCorrelationRef;
    HasCorrelationRef: Boolean;
    CorrelationRef: TPraxoCorrelationRef;
    HasSessionRef: Boolean;
    SessionRef: TPraxoCorrelationRef;
    HasProcessRef: Boolean;
    ProcessRef: TPraxoCorrelationRef;
    HasCheckpointRef: Boolean;
    CheckpointRef: TPraxoCorrelationRef;
    DomainRefs: TPraxoCorrelationRefArray;
    CausalLinks: TPraxoCorrelationLinkArray;
  end;

  TPraxoCorrelationHostContext = record
    HasScopeRef: Boolean;
    ScopeRef: TPraxoCorrelationRef;
    HasCorrelationRef: Boolean;
    CorrelationRef: TPraxoCorrelationRef;
    HasSessionRef: Boolean;
    SessionRef: TPraxoCorrelationRef;
    HasProcessRef: Boolean;
    ProcessRef: TPraxoCorrelationRef;
  end;

  TPraxoCorrelationRetryInput = record
    EffectCertainty: UTF8String;
    Idempotent: Boolean;
    HasIdempotencyKey: Boolean;
    Reconciled: Boolean;
    EffectConfirmedAbsent: Boolean;
  end;

  TPraxoCorrelationRetryDecision = record
    AllowRetry: Boolean;
    Reason: UTF8String;
  end;

  TPraxoCorrelationAdoptOptions = record
    HasSessionId: Boolean;
    SessionId: UTF8String;
    HasHostScopeRef: Boolean;
    HostScopeRef: TPraxoCorrelationRef;
  end;

function PraxoCorrelationMakeRef(const Source, RefType, Id, Version: UTF8String;
  Verified: Boolean = False): TPraxoCorrelationRef;
function PraxoCorrelationIsRefType(const Value: UTF8String): Boolean;
function PraxoCorrelationEdgeKnown(const EdgeType: UTF8String): Boolean;
function PraxoCorrelationEdgeAllows(const EdgeType, RefType: UTF8String): Boolean;
function PraxoCorrelationIsEffectCertainty(const Value: UTF8String): Boolean;
function PraxoCorrelationIsWorldStateKind(const Value: UTF8String): Boolean;
function PraxoCorrelationIsBasisStatus(const Value: UTF8String): Boolean;
function PraxoCorrelationIsRealBasisKind(const Value: UTF8String): Boolean;
function PraxoCorrelationAdoptOptionsNew: TPraxoCorrelationAdoptOptions;

implementation

const
  RefTypes: array[0..23] of UTF8String = (
    'scope', 'correlation', 'session', 'process', 'checkpoint', 'run',
    'event', 'namespace', 'registryAgent', 'principal', 'instance',
    'policyEvaluation', 'policyDecision', 'approval', 'grant',
    'humanDecision', 'effect', 'receipt', 'operation', 'twin',
    'assertion', 'snapshot', 'sandbox', 'external'
  );
  EffectCertainties: array[0..3] of UTF8String = (
    'not-started', 'proven-no-effect', 'committed', 'unknown'
  );
  WorldStateKinds: array[0..5] of UTF8String = (
    'observed', 'reported', 'derived', 'inferred', 'predicted', 'simulated'
  );
  WorldBasisStatuses: array[0..3] of UTF8String = (
    'ready', 'stale', 'unknown', 'conflicted'
  );
  RealBasisKinds: array[0..2] of UTF8String = (
    'observed', 'reported', 'derived'
  );

function PraxoCorrelationMakeRef(const Source, RefType, Id,
  Version: UTF8String; Verified: Boolean): TPraxoCorrelationRef;
begin
  Result.Source := Source;
  Result.RefType := RefType;
  Result.Id := Id;
  Result.Version := Version;
  Result.Verified := Verified;
end;

function StringIn(const Values: array of UTF8String;
  const Value: UTF8String): Boolean;
var
  i: Integer;
begin
  for i := Low(Values) to High(Values) do
    if Values[i] = Value then
      Exit(True);
  Result := False;
end;

function PraxoCorrelationIsRefType(const Value: UTF8String): Boolean;
begin
  Result := StringIn(RefTypes, Value);
end;

function PraxoCorrelationEdgeKnown(const EdgeType: UTF8String): Boolean;
begin
  Result := (EdgeType = 'triggered-by') or (EdgeType = 'retry-of') or
    (EdgeType = 'resume-of') or (EdgeType = 'compensates') or
    (EdgeType = 'authorized-by') or (EdgeType = 'approved-by') or
    (EdgeType = 'human-decided-by') or (EdgeType = 'evaluated-by') or
    (EdgeType = 'observes') or (EdgeType = 'links-run');
end;

function PraxoCorrelationEdgeAllows(const EdgeType, RefType: UTF8String): Boolean;
begin
  Result := False;
  if EdgeType = 'triggered-by' then
    Result := (RefType = 'event') or (RefType = 'operation') or (RefType = 'process')
  else if EdgeType = 'retry-of' then
    Result := (RefType = 'run') or (RefType = 'operation')
  else if EdgeType = 'resume-of' then
    Result := (RefType = 'run') or (RefType = 'checkpoint')
  else if EdgeType = 'compensates' then
    Result := (RefType = 'effect') or (RefType = 'operation')
  else if EdgeType = 'authorized-by' then
    Result := RefType = 'policyDecision'
  else if EdgeType = 'approved-by' then
    Result := RefType = 'approval'
  else if EdgeType = 'human-decided-by' then
    Result := RefType = 'humanDecision'
  else if EdgeType = 'evaluated-by' then
    Result := RefType = 'policyEvaluation'
  else if EdgeType = 'observes' then
    Result := (RefType = 'effect') or (RefType = 'receipt') or (RefType = 'assertion')
  else if EdgeType = 'links-run' then
    Result := RefType = 'run';
end;

function PraxoCorrelationIsEffectCertainty(const Value: UTF8String): Boolean;
begin
  Result := StringIn(EffectCertainties, Value);
end;

function PraxoCorrelationIsWorldStateKind(const Value: UTF8String): Boolean;
begin
  Result := StringIn(WorldStateKinds, Value);
end;

function PraxoCorrelationIsBasisStatus(const Value: UTF8String): Boolean;
begin
  Result := StringIn(WorldBasisStatuses, Value);
end;

function PraxoCorrelationIsRealBasisKind(const Value: UTF8String): Boolean;
begin
  Result := StringIn(RealBasisKinds, Value);
end;

function PraxoCorrelationAdoptOptionsNew: TPraxoCorrelationAdoptOptions;
begin
  Result.HasSessionId := False;
  Result.SessionId := '';
  Result.HasHostScopeRef := False;
  Result.HostScopeRef := PraxoCorrelationMakeRef('', '', '', '');
end;

end.
