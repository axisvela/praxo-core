import { PraxoError } from "./errors";

export const CORRELATION_SPEC_VERSION = "0.5.0";
export const PROFILE_NAME = "execution-correlation";
export const PROPAGATION_VERSION = "0.5.0";
export const PROPAGATION_KIND = "praxo/correlation";
export const MCP_META_KEY = "praxo.correlation/0.5.0";
export const ERROR_CODE_INVALID = "AGENT_CORRELATION_INVALID";
export const ERROR_CODE_CONFLICT = "AGENT_CORRELATION_CONFLICT";
export const MAX_SNAPSHOT_BYTES = 4096;
export const MAX_ENVELOPE_BYTES = 4096;
export const MAX_PROPAGATION_LINKS = 16;
export const MAX_DOMAIN_REFS = 32;
export const MAX_CAUSAL_LINKS = 16;
export const MAX_REF_ID_LENGTH = 256;
export const MAX_REF_SOURCE_LENGTH = 64;
export const MAX_REF_TYPE_LENGTH = 64;
export const MAX_REF_VERSION_LENGTH = 64;
export const MAX_TRACESTATE_BYTES = 512;
export const MAX_TRACESTATE_MEMBERS = 32;
export const MAX_BAGGAGE_MEMBERS = 4;
export const MAX_BAGGAGE_BYTES = 1024;
export const MAX_PROPAGATION_CAUSAL_LINKS = 8;
export const MAX_WORKER_ENVELOPE_DOMAIN_REFS = 8;
export const MAX_ID_LENGTH = 128;
export const MAX_SESSION_ID_LENGTH = 128;

export const REF_TYPES = [
  "scope", "correlation", "session", "process", "checkpoint", "run", "event",
  "namespace", "registryAgent", "principal", "instance", "policyEvaluation",
  "policyDecision", "approval", "grant", "humanDecision", "effect", "receipt",
  "operation", "twin", "assertion", "snapshot", "sandbox", "external",
] as const;
export type RefType = typeof REF_TYPES[number];

export const CAUSAL_EDGES: Record<string, readonly string[]> = {
  "triggered-by": ["event", "operation", "process"],
  "retry-of": ["run", "operation"],
  "resume-of": ["run", "checkpoint"],
  compensates: ["effect", "operation"],
  "authorized-by": ["policyDecision"],
  "approved-by": ["approval"],
  "human-decided-by": ["humanDecision"],
  "evaluated-by": ["policyEvaluation"],
  observes: ["effect", "receipt", "assertion"],
  "links-run": ["run"],
};
export const EFFECT_CERTAINTIES = [
  "not-started", "proven-no-effect", "committed", "unknown",
] as const;
export type EffectCertainty = typeof EFFECT_CERTAINTIES[number];
export const WORLD_STATE_KINDS = [
  "observed", "reported", "derived", "inferred", "predicted", "simulated",
] as const;
export const WORLD_BASIS_STATUSES = [
  "ready", "stale", "unknown", "conflicted",
] as const;
export const REAL_BASIS_ALLOWED_KINDS = [
  "observed", "reported", "derived",
] as const;
export const OBSERVATION_LIFECYCLE_MODES = [
  "legacy-event-projection", "lifecycle-v1",
] as const;
export const OBSERVATION_SPAN_NAMES: Record<string, string> = {
  run: "agent.run",
  policy: "policy.evaluate",
  modelAction: "model.generate",
  modelAttempt: "model.attempt",
  toolAction: "tool.invoke",
  toolAttempt: "tool.attempt",
};
export const OBSERVATION_LIFECYCLE_METRICS = [
  "praxo.execution.runs",
  "praxo.execution.run.duration",
  "praxo.execution.attempts",
] as const;
export const OBSERVATION_PRIVACY_EXCLUDED = [
  "scopeRef", "tenantId", "grant", "approvalToken", "prompt", "arguments",
  "output", "result", "credentials", "providerBody", "errorMessage",
] as const;

export const SOURCE_RE = /^[a-z0-9][a-z0-9._-]{0,63}$/;
export const REF_TYPE_RE = /^[a-z][a-zA-Z0-9]{0,63}$/;
export const ID_RE = /^[A-Za-z0-9._:-]{1,128}$/;
export const UUIDV4_RE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

export const PROFILE = {
  specVersion: CORRELATION_SPEC_VERSION,
  profile: PROFILE_NAME,
  idRules: {
    generatedFormat: "uuidv4-lower-hyphenated",
    generatedRegex: UUIDV4_RE.source,
    hostOpaqueRegex: ID_RE.source,
    allowHostOpaqueLegacyIds: true,
    forbidControlCharacters: true,
    maxIdLength: MAX_ID_LENGTH,
  },
  limits: {
    maxSnapshotBytes: MAX_SNAPSHOT_BYTES,
    maxEnvelopeBytes: MAX_ENVELOPE_BYTES,
    maxPropagationLinks: MAX_PROPAGATION_LINKS,
    maxDomainRefs: MAX_DOMAIN_REFS,
    maxCausalLinks: MAX_CAUSAL_LINKS,
    maxRefIdLength: MAX_REF_ID_LENGTH,
    maxRefSourceLength: MAX_REF_SOURCE_LENGTH,
    maxRefTypeLength: MAX_REF_TYPE_LENGTH,
    maxRefVersionLength: MAX_REF_VERSION_LENGTH,
    maxTracestateBytes: MAX_TRACESTATE_BYTES,
    maxTracestateMembers: MAX_TRACESTATE_MEMBERS,
    maxBaggageMembers: MAX_BAGGAGE_MEMBERS,
    maxBaggageBytes: MAX_BAGGAGE_BYTES,
    maxPropagationCausalLinks: MAX_PROPAGATION_CAUSAL_LINKS,
    maxWorkerEnvelopeDomainRefs: MAX_WORKER_ENVELOPE_DOMAIN_REFS,
  },
  ref: {
    requiredKeys: ["source", "type", "id"],
    optionalKeys: ["version", "verified"],
    allowedKeys: ["source", "type", "id", "version", "verified"],
    types: [...REF_TYPES],
  },
  snapshot: {
    fields: [
      "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
      "sessionId", "scopeRef", "correlationRef", "sessionRef", "processRef",
      "checkpointRef", "domainRefs", "causalLinks",
    ],
    stringFields: [
      "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
      "sessionId",
    ],
    refFields: {
      scopeRef: ["scope"],
      correlationRef: ["correlation"],
      sessionRef: ["session"],
      processRef: ["process"],
      checkpointRef: ["checkpoint"],
    },
  },
  causalEdges: CAUSAL_EDGES,
  propagation: {
    version: PROPAGATION_VERSION,
    kind: PROPAGATION_KIND,
    modes: ["observation", "worker", "mcp-meta"],
    mcpMetaKey: MCP_META_KEY,
    traceparentVersion: "00",
    strictLowercaseHex: true,
    rejectAllZeroTraceId: true,
    rejectAllZeroSpanId: true,
    baggageDefault: "off",
    scopeRefInCrossProcessPayload: false,
    attemptIdInCrossProcessPayload: false,
    refVerifiedInCrossProcessPayload: false,
  },
  world: {
    stateKinds: [...WORLD_STATE_KINDS],
    basisStatuses: [...WORLD_BASIS_STATUSES],
    realBasisAllowedKinds: [...REAL_BASIS_ALLOWED_KINDS],
    effectCertaintyValues: [...EFFECT_CERTAINTIES],
    resolutionPolicy: "bitemporal-v1",
  },
} as const;

export const ErrorCodeInvalid = ERROR_CODE_INVALID;
export const ErrorCodeConflict = ERROR_CODE_CONFLICT;
export const SpecVersion = CORRELATION_SPEC_VERSION;
export const CorrelationSpecVersion = CORRELATION_SPEC_VERSION;
export const ProfileName = PROFILE_NAME;
export const PropagationVersion = PROPAGATION_VERSION;
export const PropagationKind = PROPAGATION_KIND;
export const MCPMetaKey = MCP_META_KEY;
export const ERR_INVALID = ERROR_CODE_INVALID;
export const ERR_CONFLICT = ERROR_CODE_CONFLICT;

export class CorrelationError extends PraxoError {
  readonly detail: string;

  constructor(code: string, detail = "") {
    super(detail || code, code);
    this.name = "CorrelationError";
    this.detail = detail;
  }
}

export const Error = CorrelationError;

export function invalid(detail = ""): CorrelationError {
  return new CorrelationError(ERROR_CODE_INVALID, detail);
}

export function conflict(detail = ""): CorrelationError {
  return new CorrelationError(ERROR_CODE_CONFLICT, detail);
}

export function errorCode(error: unknown): string {
  if (error instanceof CorrelationError) return error.code;
  if (error && typeof error === "object" && "code" in error) {
    const code = (error as { code?: unknown }).code;
    return typeof code === "string" ? code : "";
  }
  return "";
}

export interface Ref {
  source: string;
  type: string;
  id: string;
  version?: string;
  verified?: boolean;
}

export interface CausalLink {
  type: string;
  target: Ref;
}

export interface Snapshot {
  runId?: string;
  rootRunId?: string;
  parentRunId?: string;
  actionId?: string;
  attemptId?: string;
  sessionId?: string;
  scopeRef?: Ref;
  correlationRef?: Ref;
  sessionRef?: Ref;
  processRef?: Ref;
  checkpointRef?: Ref;
  domainRefs?: Ref[];
  causalLinks?: CausalLink[];
}

export interface HostContext {
  scopeRef?: Ref;
  correlationRef?: Ref;
  sessionRef?: Ref;
  processRef?: Ref;
}

export interface RetryInput {
  effectCertainty: string;
  idempotent?: boolean;
  hasIdempotencyKey?: boolean;
  reconciled?: boolean;
  effectConfirmedAbsent?: boolean;
}

export interface RetryDecision {
  allowRetry: boolean;
  reason: string;
}

export interface ProjectionOptions {
  includeScopeRef?: boolean;
  includeDomainRefs?: boolean;
  include_scope_ref?: boolean;
  include_domain_refs?: boolean;
}

export interface Projection extends Snapshot {
  specVersion: string;
}

export interface TraceParent {
  version: string;
  traceId: string;
  spanId: string;
  flags: string;
  sampled: boolean;
}

export interface TraceStateMember {
  key: string;
  value: string;
}

export interface Observation {
  traceId: string;
  spanId: string;
  flags: string;
  sampled: boolean;
  tracestate: string | null;
}

export interface CorrelationEnvelope {
  kind: string;
  version: string;
  runId: string;
  rootRunId: string;
  sessionId?: string;
  correlationRef?: Ref;
  sessionRef?: Ref;
  processRef?: Ref;
  checkpointRef?: Ref;
  domainRefs?: Ref[];
  causalLinks?: CausalLink[];
}

