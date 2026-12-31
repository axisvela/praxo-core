import { byteLength, canonicalJson, parseStrictJson } from "./correlationJson";
import {
  CAUSAL_EDGES,
  EFFECT_CERTAINTIES,
  MAX_CAUSAL_LINKS,
  MAX_DOMAIN_REFS,
  MAX_ENVELOPE_BYTES,
  CORRELATION_SPEC_VERSION,
  CausalLink,
  CorrelationError,
  HostContext,
  Projection,
  ProjectionOptions,
  Ref,
  RetryDecision,
  RetryInput,
  Snapshot,
  conflict,
  invalid,
} from "./correlationProfile";
import {
  REF_FIELDS,
  has,
  isRecord,
  linkKey,
  projectRef,
  recordOf,
  refKey,
  validateLink,
  validateRef,
  validateSnapshot,
  validId,
} from "./correlationValidation";

export function startRun(
  parent: Snapshot | null | undefined,
  runId: string,
  sessionId?: string | HostContext,
  host?: HostContext
): Snapshot {
  if (sessionId !== undefined && typeof sessionId === "object") {
    host = sessionId;
    sessionId = undefined;
  }
  const validRunId = validId(runId);
  const hostRecord: Record<string, unknown> =
    host === undefined ? {} : recordOf(host, "host context");
  const allowedHost = new Set([
    "scopeRef", "correlationRef", "sessionRef", "processRef",
  ]);
  for (const key of Object.keys(hostRecord)) {
    if (!allowedHost.has(key)) {
      throw invalid("host context contains non-host keys");
    }
  }
  const hostRefs: Record<string, Ref> = {};
  for (const key of ["scopeRef", "correlationRef", "sessionRef", "processRef"]) {
    if (has(hostRecord, key)) {
      hostRefs[key] = validateRef(
        hostRecord[key],
        REF_FIELDS[key],
        false
      );
    }
  }
  let result: Record<string, unknown>;
  if (parent === null || parent === undefined) {
    result = { runId: validRunId, rootRunId: validRunId };
    if (sessionId !== undefined) result.sessionId = sessionId;
  } else {
    const p = validateSnapshot(parent) as Record<string, unknown>;
    if (!p.runId) throw invalid("parent run has no runId");
    if (p.runId === validRunId) {
      throw invalid("spawn runId must differ from parent runId");
    }
    result = {
      runId: validRunId,
      rootRunId: p.rootRunId ?? p.runId,
      parentRunId: p.runId,
    };
    for (const key of [
      "scopeRef", "correlationRef", "processRef", "sessionRef",
    ]) {
      if (has(p, key)) result[key] = structuredClone(p[key]);
    }
    if (sessionId === undefined && has(p, "sessionId")) {
      result.sessionId = p.sessionId;
    }
    if (sessionId !== undefined) result.sessionId = sessionId;
  }
  Object.assign(result, hostRefs);
  return validateSnapshot(result);
}

export function startAction(snapshot: Snapshot, actionId: string): Snapshot {
  const result = validateSnapshot(snapshot) as Record<string, unknown>;
  result.actionId = validId(actionId);
  delete result.attemptId;
  return validateSnapshot(result);
}

export function startAttempt(
  snapshot: Snapshot,
  attemptId: string
): Snapshot {
  const result = validateSnapshot(snapshot) as Record<string, unknown>;
  if (!result.actionId) throw invalid("attempt requires actionId");
  const validAttempt = validId(attemptId);
  if (validAttempt === result.attemptId) {
    throw invalid("attemptId must be fresh per dispatch");
  }
  result.attemptId = validAttempt;
  return validateSnapshot(result);
}

export function authorizeRetry(
  input: RetryInput | Record<string, unknown>
): RetryDecision {
  const record = recordOf(input, "retry input");
  const certainty = record.effectCertainty;
  if (
    typeof certainty !== "string" ||
    !(EFFECT_CERTAINTIES as readonly string[]).includes(certainty)
  ) {
    throw invalid("unknown effectCertainty");
  }
  const booleanKeys = [
    "idempotent", "hasIdempotencyKey", "reconciled",
    "effectConfirmedAbsent",
  ];
  for (const key of booleanKeys) {
    if (
      Object.prototype.hasOwnProperty.call(record, key) &&
      typeof record[key] !== "boolean"
    ) {
      throw invalid(`${key} must be boolean`);
    }
  }
  const idempotent = record.idempotent === true;
  const hasKey = record.hasIdempotencyKey === true;
  const reconciled = record.reconciled === true;
  const absent = record.effectConfirmedAbsent === true;
  if (certainty === "committed") {
    return { allowRetry: false, reason: "committed-effect" };
  }
  if (certainty === "not-started" || certainty === "proven-no-effect") {
    return { allowRetry: true, reason: "no-effect-evidence" };
  }
  if (reconciled && absent) {
    return { allowRetry: true, reason: "reconciled-absent" };
  }
  if (idempotent && hasKey) {
    return { allowRetry: true, reason: "idempotency-key" };
  }
  return {
    allowRetry: false,
    reason: "unknown-effect-no-idempotency",
  };
}

export function resumeRun(
  previous: Snapshot,
  newRunId: string,
  checkpointRef?: Ref | null,
  relation = "resume-of",
  hostScopeRef?: Ref | null
): Snapshot {
  const p = validateSnapshot(previous) as Record<string, unknown>;
  if (!p.runId) throw invalid("previous run has no runId");
  const validRunId = validId(newRunId);
  if (validRunId === p.runId) {
    throw invalid("resume must mint a new runId");
  }
  if (!relation) relation = "resume-of";
  if (relation !== "resume-of" && relation !== "retry-of") {
    throw invalid("resume relation must be resume-of or retry-of");
  }
  const result: Record<string, unknown> = {
    runId: validRunId,
    rootRunId: validRunId,
  };
  const links: CausalLink[] = [
    {
      type: relation,
      target: {
        source: "praxo-core",
        type: "run",
        id: String(p.runId),
        verified: true,
      },
    },
  ];
  if (checkpointRef !== undefined && checkpointRef !== null) {
    const cref = validateRef(checkpointRef, ["checkpoint"]);
    result.checkpointRef = cref;
    links.push({ type: relation, target: cref });
  }
  result.causalLinks = links;
  for (const key of ["sessionId", "correlationRef", "processRef"]) {
    if (has(p, key)) result[key] = structuredClone(p[key]);
  }
  if (hostScopeRef !== undefined && hostScopeRef !== null) {
    result.scopeRef = validateRef(hostScopeRef, ["scope"]);
  }
  return validateSnapshot(result);
}

export function addCausalLink(
  snapshot: Snapshot,
  link: CausalLink | Record<string, unknown>,
  untrusted = false
): Snapshot {
  const result = validateSnapshot(snapshot) as Record<string, unknown>;
  const item = validateLink(link, untrusted);
  const links = (result.causalLinks as CausalLink[] | undefined) ?? [];
  const key = linkKey(item);
  if (links.some((existing) => linkKey(existing) === key)) {
    return validateSnapshot(result);
  }
  if (links.length >= MAX_CAUSAL_LINKS) {
    throw invalid("causalLinks limit reached");
  }
  result.causalLinks = [...links, item];
  return validateSnapshot(result);
}

export function addDomainRef(
  snapshot: Snapshot,
  ref: Ref | Record<string, unknown>,
  untrusted = false
): Snapshot {
  const result = validateSnapshot(snapshot) as Record<string, unknown>;
  const item = validateRef(ref, null, untrusted);
  const refs = [...((result.domainRefs as Ref[] | undefined) ?? [])];
  const key = refKey(item);
  const index = refs.findIndex((existing) => refKey(existing) === key);
  if (index >= 0) {
    refs[index] = {
      ...refs[index],
      verified: Boolean(
        refs[index].verified && item.verified
      ),
    };
    result.domainRefs = refs;
    return validateSnapshot(result);
  }
  if (refs.length >= MAX_DOMAIN_REFS) {
    throw invalid("domainRefs limit reached");
  }
  result.domainRefs = [...refs, item];
  return validateSnapshot(result);
}

function mergeRefPair(a: Ref, b: Ref): Ref {
  return {
    ...structuredClone(b),
    verified: Boolean(a.verified && b.verified),
  };
}

export function resolveContext(
  explicit: Snapshot | null | undefined,
  ambient: Snapshot | null | undefined,
  untrustedExplicit = false
): Snapshot {
  if (
    (explicit === null || explicit === undefined) &&
    (ambient === null || ambient === undefined)
  ) {
    throw invalid("no context provided");
  }
  const a =
    ambient === null || ambient === undefined
      ? null
      : validateSnapshot(ambient);
  const e =
    explicit === null || explicit === undefined
      ? null
      : validateSnapshot(explicit, untrustedExplicit);
  if (e === null) return structuredClone(a) as Snapshot;
  if (a === null) return structuredClone(e) as Snapshot;
  for (const key of [
    "runId", "rootRunId", "sessionId", "parentRunId",
  ] as const) {
    if (a[key] && e[key] && a[key] !== e[key]) {
      throw conflict(`explicit and ambient disagree on ${key}`);
    }
  }
  const refFields = [
    "scopeRef", "correlationRef", "sessionRef", "processRef",
    "checkpointRef",
  ] as const;
  for (const key of refFields) {
    if (a[key] && e[key] && refKey(a[key]) !== refKey(e[key])) {
      throw conflict(`explicit and ambient disagree on ${key}`);
    }
  }
  const merged = structuredClone(a) as Record<string, unknown>;
  for (const key of [
    "runId", "rootRunId", "sessionId", "parentRunId",
  ] as const) {
    if (!has(merged, key) && has(e as Record<string, unknown>, key)) {
      merged[key] = e[key];
    }
  }
  for (const key of ["actionId", "attemptId"] as const) {
    if (has(e as Record<string, unknown>, key)) merged[key] = e[key];
    else if (has(a as Record<string, unknown>, key)) merged[key] = a[key];
  }
  for (const key of refFields) {
    if (a[key] && e[key]) merged[key] = mergeRefPair(a[key], e[key]);
    else if (e[key]) merged[key] = structuredClone(e[key]);
  }
  const domain = new Map<string, Ref>();
  for (const ref of a.domainRefs ?? []) {
    domain.set(refKey(ref), structuredClone(ref));
  }
  for (const ref of e.domainRefs ?? []) {
    const key = refKey(ref);
    const existing = domain.get(key);
    if (existing) {
      domain.set(key, {
        ...existing,
        verified: Boolean(existing.verified || ref.verified),
      });
    } else {
      domain.set(key, structuredClone(ref));
    }
  }
  if (domain.size) merged.domainRefs = [...domain.values()];
  const links = new Map<string, CausalLink>();
  for (const link of [
    ...(a.causalLinks ?? []),
    ...(e.causalLinks ?? []),
  ]) {
    links.set(linkKey(link), structuredClone(link));
  }
  if (links.size) merged.causalLinks = [...links.values()];
  return validateSnapshot(merged);
}

export function project(
  snapshot: Snapshot,
  optionsOrScope: ProjectionOptions | boolean = {},
  includeDomainRefsArg = false
): Projection {
  let includeScopeRef = false;
  let includeDomainRefs = false;
  if (typeof optionsOrScope === "boolean") {
    includeScopeRef = optionsOrScope;
    includeDomainRefs = includeDomainRefsArg;
  } else {
    includeScopeRef = Boolean(
      optionsOrScope.includeScopeRef ?? optionsOrScope.include_scope_ref
    );
    includeDomainRefs = Boolean(
      optionsOrScope.includeDomainRefs ?? optionsOrScope.include_domain_refs
    );
  }
  const snap = validateSnapshot(snapshot) as Record<string, unknown>;
  const result: Record<string, unknown> = { specVersion: CORRELATION_SPEC_VERSION };
  for (const key of [
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
    "sessionId",
  ]) {
    if (has(snap, key)) result[key] = snap[key];
  }
  for (const key of [
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
  ]) {
    if (has(snap, key)) result[key] = projectRef(snap[key] as Ref);
  }
  if (includeScopeRef && has(snap, "scopeRef")) {
    result.scopeRef = projectRef(snap.scopeRef as Ref);
  }
  if (includeDomainRefs && has(snap, "domainRefs")) {
    result.domainRefs = (snap.domainRefs as Ref[]).map(projectRef);
  }
  if (has(snap, "causalLinks")) {
    result.causalLinks = (snap.causalLinks as CausalLink[]).map((link) => ({
      type: link.type,
      target: projectRef(link.target),
    }));
  }
  return result as unknown as Projection;
}









export function encodeSnapshot(snapshot: Snapshot): string {
  return canonicalJson(validateSnapshot(snapshot));
}

export function decodeSnapshot(
  data: string | Uint8Array,
  untrusted = false
): Snapshot {
  const text =
    typeof data === "string"
      ? data
      : Buffer.from(data).toString("utf8");
  if (Buffer.byteLength(text, "utf8") > MAX_ENVELOPE_BYTES) {
    throw invalid("snapshot exceeds byte budget");
  }
  const value = parseStrictJson(text);
  if (!isRecord(value)) throw invalid("snapshot must be a JSON object");
  if (
    (has(value, "scopeRef") && value.scopeRef === null) ||
    (has(value, "correlationRef") && value.correlationRef === null) ||
    (has(value, "sessionRef") && value.sessionRef === null) ||
    (has(value, "processRef") && value.processRef === null) ||
    (has(value, "checkpointRef") && value.checkpointRef === null)
  ) {
    throw invalid("ref fields must be omitted when absent, not null");
  }
  return validateSnapshot(value, untrusted);
}


