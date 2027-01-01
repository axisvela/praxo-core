import { getCorrelation } from "./internal/correlation";

export interface ExecutionCorrelation {
  runId: string;
  rootRunId: string;
  parentRunId: string;
  sessionId: string;
}

export function currentCorrelation(): ExecutionCorrelation | undefined {
  return getCorrelation();
}

export * from "./correlationJson";
export {
  CAUSAL_EDGES,
  CorrelationError,
  CorrelationSpecVersion,
  EFFECT_CERTAINTIES,
  ERR_CONFLICT,
  ERR_INVALID,
  ERROR_CODE_CONFLICT,
  ERROR_CODE_INVALID,
  Error,
  ErrorCodeConflict,
  ErrorCodeInvalid,
  ID_RE,
  MCPMetaKey,
  MCP_META_KEY,
  MAX_BAGGAGE_BYTES,
  MAX_BAGGAGE_MEMBERS,
  MAX_CAUSAL_LINKS,
  MAX_DOMAIN_REFS,
  MAX_ENVELOPE_BYTES,
  MAX_ID_LENGTH,
  MAX_PROPAGATION_CAUSAL_LINKS,
  MAX_PROPAGATION_LINKS,
  MAX_REF_ID_LENGTH,
  MAX_REF_SOURCE_LENGTH,
  MAX_REF_TYPE_LENGTH,
  MAX_REF_VERSION_LENGTH,
  MAX_SESSION_ID_LENGTH,
  MAX_SNAPSHOT_BYTES,
  MAX_TRACESTATE_BYTES,
  MAX_TRACESTATE_MEMBERS,
  MAX_WORKER_ENVELOPE_DOMAIN_REFS,
  OBSERVATION_LIFECYCLE_METRICS,
  OBSERVATION_LIFECYCLE_MODES,
  OBSERVATION_PRIVACY_EXCLUDED,
  OBSERVATION_SPAN_NAMES,
  PROFILE,
  PROFILE_NAME,
  PROPAGATION_KIND,
  PROPAGATION_VERSION,
  ProfileName,
  PropagationKind,
  PropagationVersion,
  REAL_BASIS_ALLOWED_KINDS,
  REF_TYPES,
  REF_TYPE_RE,
  SOURCE_RE,
  SpecVersion,
  UUIDV4_RE,
  WORLD_BASIS_STATUSES,
  WORLD_STATE_KINDS,
  conflict,
  errorCode,
  invalid,
} from "./correlationProfile";
export type {
  CausalLink,
  CorrelationEnvelope,
  EffectCertainty as CorrelationEffectCertainty,
  HostContext,
  Observation,
  Projection,
  ProjectionOptions,
  Ref,
  RefType as CorrelationRefType,
  RetryDecision,
  RetryInput,
  Snapshot,
  TraceParent,
  TraceStateMember,
} from "./correlationProfile";
export {
  isRecord,
  linkKey,
  newId,
  projectRef,
  refKey,
  validateCausalLink,
  validateCorrelation,
  validateId,
  validateLink,
  validateLinkUntrusted,
  validateRef,
  validateRefUntrusted,
  validateSnapshot,
  validateSnapshotUntrusted,
  validId,
} from "./correlationValidation";
export {
  addCausalLink,
  addDomainRef,
  authorizeRetry,
  decodeSnapshot,
  encodeSnapshot,
  project,
  resolveContext,
  resumeRun,
  startAction,
  startAttempt,
  startRun,
} from "./correlationTransitions";
export {
  decodeObservation,
  encodeObservation,
  encodeObservationFromTraceparent,
  formatTraceparent,
  formatTracestate,
  validateTraceparent,
  validateTracestate,
} from "./correlationPropagation";
export type { ObservationOptions } from "./correlationPropagation";
export {
  adoptContext,
  adoptMcpContext,
  adoptWorkerContext,
  currentSnapshot,
  decodeEnvelope,
  decodeMcpMeta,
  decodeWorker,
  encodeEnvelope,
  encodeMcpMeta,
  encodeWorker,
  fromContext,
  runWithSnapshot,
  useSnapshot,
  withSnapshot,
} from "./correlationEnvelope";
export {
  PRODUCT_TYPES,
  mapEidovelaContext,
  mapNomivelaEvidence,
  mapRef,
} from "./correlationMapping";
export {
  mapAegivelaRecord,
  mapHarmovelaEnvelope,
  mapRheovelaRecord,
  mapSymbivelaRecord,
} from "./correlationMappingRecords";
export {
  mapKelivelaRecord,
  mapOntovelaAssertion,
  mapOntovelaEffect,
} from "./correlationMappingWorld";
