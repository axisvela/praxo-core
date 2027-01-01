import { randomUUID } from "node:crypto";

import { byteLength, canonicalJson, hasControl, parseStrictJson } from "./correlationJson";
import {
  CAUSAL_EDGES,
  EFFECT_CERTAINTIES,
  ID_RE,
  MAX_CAUSAL_LINKS,
  MAX_DOMAIN_REFS,
  MAX_ENVELOPE_BYTES,
  MAX_ID_LENGTH,
  MAX_REF_ID_LENGTH,
  MAX_REF_VERSION_LENGTH,
  MAX_SNAPSHOT_BYTES,
  REF_TYPES,
  REF_TYPE_RE,
  SOURCE_RE,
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

export function isRecord(value: unknown): value is Record<string, unknown> {
  return (
    value !== null &&
    typeof value === "object" &&
    !Array.isArray(value) &&
    (Object.getPrototypeOf(value) === Object.prototype ||
      Object.getPrototypeOf(value) === null)
  );
}

export function recordOf(value: unknown, label: string): Record<string, unknown> {
  if (!isRecord(value)) throw invalid(`${label} must be an object`);
  return value;
}

export function validId(value: unknown): string {
  if (typeof value !== "string" || !value || value !== value.trim()) {
    throw invalid("id must be a non-empty trimmed string");
  }
  if (value.length > MAX_ID_LENGTH || hasControl(value)) {
    throw invalid("id exceeds length or contains control characters");
  }
  if (!ID_RE.test(value)) throw invalid("id format rejected");
  return value;
}

export const validateId = validId;

export function newId(): string {
  return randomUUID().toLowerCase();
}

export function refKey(ref: Ref): string {
  return JSON.stringify([ref.source, ref.type, ref.id, ref.version ?? null]);
}

export function linkKey(link: CausalLink): string {
  return JSON.stringify([link.type, refKey(link.target)]);
}

export function validateRef(
  value: unknown,
  expectedTypes?: readonly string[] | null,
  untrusted = false
): Ref {
  const record = recordOf(value, "ref");
  const allowed = new Set(["source", "type", "id", "version", "verified"]);
  for (const key of Object.keys(record)) {
    if (!allowed.has(key)) throw invalid("ref contains unknown fields");
  }
  const source = record.source;
  const type = record.type;
  const id = record.id;
  if (
    typeof source !== "string" ||
    !SOURCE_RE.test(source)
  ) {
    throw invalid("ref source invalid");
  }
  if (
    typeof type !== "string" ||
    !(REF_TYPES as readonly string[]).includes(type) ||
    !REF_TYPE_RE.test(type)
  ) {
    throw invalid("ref type not in frozen enum");
  }
  if (expectedTypes && !expectedTypes.includes(type)) {
    throw invalid("ref type not allowed for this field or edge");
  }
  if (
    typeof id !== "string" ||
    !id ||
    id !== id.trim() ||
    id.length > MAX_REF_ID_LENGTH ||
    hasControl(id)
  ) {
    throw invalid("ref id invalid");
  }
  const result: Ref = { source, type, id };
  if (Object.prototype.hasOwnProperty.call(record, "version")) {
    const version = record.version;
    if (
      typeof version !== "string" ||
      !version ||
      version.length > MAX_REF_VERSION_LENGTH ||
      hasControl(version)
    ) {
      throw invalid("ref version invalid");
    }
    result.version = version;
  }
  const verified = record.verified === undefined ? false : record.verified;
  if (typeof verified !== "boolean") {
    throw invalid("ref verified must be a boolean");
  }
  result.verified = untrusted ? false : verified;
  return result;
}

export function projectRef(ref: Ref): Ref {
  const record = recordOf(ref, "ref");
  const result: Ref = {
    source: String(record.source),
    type: String(record.type),
    id: String(record.id),
  };
  if (Object.prototype.hasOwnProperty.call(record, "version")) {
    result.version = String(record.version);
  }
  return result;
}

export function validateLink(
  value: unknown,
  untrusted = false
): CausalLink {
  const record = recordOf(value, "causal link");
  const keys = Object.keys(record);
  if (
    keys.length !== 2 ||
    !Object.prototype.hasOwnProperty.call(record, "type") ||
    !Object.prototype.hasOwnProperty.call(record, "target")
  ) {
    throw invalid("causal link must have exactly type and target");
  }
  const type = record.type;
  if (
    typeof type !== "string" ||
    !Object.prototype.hasOwnProperty.call(CAUSAL_EDGES, type)
  ) {
    throw invalid("causal edge type not in frozen enum");
  }
  const target = validateRef(
    record.target,
    CAUSAL_EDGES[type],
    untrusted
  );
  return { type, target };
}

export const validateCausalLink = validateLink;

const SNAPSHOT_FIELDS = new Set([
  "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
  "sessionId", "scopeRef", "correlationRef", "sessionRef", "processRef",
  "checkpointRef", "domainRefs", "causalLinks",
]);

export const REF_FIELDS: Record<string, readonly string[]> = {
  scopeRef: ["scope"],
  correlationRef: ["correlation"],
  sessionRef: ["session"],
  processRef: ["process"],
  checkpointRef: ["checkpoint"],
};

export function has(record: Record<string, unknown>, key: string): boolean {
  return (
    Object.prototype.hasOwnProperty.call(record, key) &&
    record[key] !== undefined
  );
}

export function validateSnapshot(
  value: unknown,
  untrusted = false
): Snapshot {
  if (!isRecord(value)) throw invalid("snapshot must be an object");
  for (const key of Object.keys(value)) {
    if (!SNAPSHOT_FIELDS.has(key)) {
      throw invalid("snapshot contains unknown fields");
    }
  }
  const result: Record<string, unknown> = {};
  for (const key of [
    "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
    "sessionId",
  ]) {
    if (!has(value, key)) continue;
    const item = value[key];
    if (key === "sessionId") {
      if (
        typeof item !== "string" ||
        !item ||
        item.length > 128 ||
        item !== item.trim() ||
        hasControl(item)
      ) {
        throw invalid("sessionId invalid");
      }
      result[key] = item;
    } else {
      result[key] = validId(item);
    }
  }
  if (
    typeof result.runId === "string" &&
    typeof result.parentRunId === "string" &&
    result.runId === result.parentRunId
  ) {
    throw invalid("run cannot be its own parent");
  }
  for (const [key, allowedTypes] of Object.entries(REF_FIELDS)) {
    if (!has(value, key)) continue;
    if (value[key] === null) {
      throw invalid(`${key} must be omitted when absent, not null`);
    }
    result[key] = validateRef(value[key], allowedTypes, untrusted);
  }
  if (has(value, "domainRefs")) {
    const raw = value.domainRefs;
    if (!Array.isArray(raw) || raw.length > MAX_DOMAIN_REFS) {
      throw invalid("domainRefs exceeds limit");
    }
    const seen = new Map<string, Ref>();
    for (const item of raw) {
      const ref = validateRef(item, null, untrusted);
      const key = refKey(ref);
      if (!seen.has(key)) seen.set(key, ref);
    }
    if (seen.size) result.domainRefs = [...seen.values()];
  }
  if (has(value, "causalLinks")) {
    const raw = value.causalLinks;
    if (!Array.isArray(raw) || raw.length > MAX_CAUSAL_LINKS) {
      throw invalid("causalLinks exceeds limit");
    }
    const seen = new Map<string, CausalLink>();
    for (const item of raw) {
      const link = validateLink(item, untrusted);
      const key = linkKey(link);
      if (!seen.has(key)) seen.set(key, link);
    }
    if (seen.size) result.causalLinks = [...seen.values()];
  }
  if (byteLength(result) > MAX_SNAPSHOT_BYTES) {
    throw invalid("snapshot exceeds byte budget");
  }
  return result as Snapshot;
}

export function validateSnapshotUntrusted(snapshot: unknown): Snapshot {
  return validateSnapshot(snapshot, true);
}

export const validateCorrelation = validateSnapshot;
export const validateRefUntrusted = (
  ref: unknown,
  expected?: readonly string[]
) => validateRef(ref, expected, true);
export const validateLinkUntrusted = (link: unknown) =>
  validateLink(link, true);
