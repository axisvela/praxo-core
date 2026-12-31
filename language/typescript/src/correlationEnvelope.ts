import { AsyncLocalStorage } from "node:async_hooks";

import { byteLength, canonicalJson, parseStrictJson } from "./correlationJson";
import {
  MAX_CAUSAL_LINKS,
  MAX_ENVELOPE_BYTES,
  MAX_PROPAGATION_CAUSAL_LINKS,
  MAX_WORKER_ENVELOPE_DOMAIN_REFS,
  MCP_META_KEY,
  PROPAGATION_KIND,
  PROPAGATION_VERSION,
  CausalLink,
  CorrelationEnvelope,
  CorrelationError,
  Ref,
  Snapshot,
  invalid,
} from "./correlationProfile";
import {
  isRecord,
  linkKey,
  projectRef,
  validateRef,
  validateSnapshot,
  validId,
} from "./correlationValidation";

const ENVELOPE_KEYS = new Set([
  "kind", "version", "runId", "rootRunId", "sessionId",
  "correlationRef", "sessionRef", "processRef", "checkpointRef",
  "domainRefs", "causalLinks",
]);
const OWN_RUN_SOURCE = "praxo-core";

function has(record: Record<string, unknown>, key: string): boolean {
  return (
    Object.prototype.hasOwnProperty.call(record, key) &&
    record[key] !== undefined
  );
}

export function encodeEnvelope(snapshot: Snapshot): CorrelationEnvelope {
  const validated = validateSnapshot(snapshot) as Record<string, unknown>;
  if (!validated.runId || !validated.rootRunId) {
    throw invalid("propagated snapshot requires runId and rootRunId");
  }
  const envelope: Record<string, unknown> = {
    kind: PROPAGATION_KIND,
    version: PROPAGATION_VERSION,
    runId: validated.runId,
    rootRunId: validated.rootRunId,
  };
  if (has(validated, "sessionId")) {
    envelope.sessionId = validated.sessionId;
  }
  for (const key of [
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
  ]) {
    if (has(validated, key)) {
      envelope[key] = projectRef(validated[key] as Ref);
    }
  }
  if (has(validated, "domainRefs")) {
    const refs = validated.domainRefs as Ref[];
    if (refs.length > MAX_WORKER_ENVELOPE_DOMAIN_REFS) {
      throw invalid("domainRefs exceeds propagation limit");
    }
    envelope.domainRefs = refs.map(projectRef);
  }
  if (has(validated, "causalLinks")) {
    const links = validated.causalLinks as CausalLink[];
    if (links.length > MAX_PROPAGATION_CAUSAL_LINKS) {
      throw invalid("causalLinks exceeds propagation limit");
    }
    envelope.causalLinks = links.map((link) => ({
      type: link.type,
      target: projectRef(link.target),
    }));
  }
  if (byteLength(envelope) > MAX_ENVELOPE_BYTES) {
    throw invalid("envelope exceeds byte budget");
  }
  return envelope as unknown as CorrelationEnvelope;
}

export function decodeEnvelope(value: unknown): Snapshot {
  if (!isRecord(value)) throw invalid("envelope must be an object");
  for (const key of Object.keys(value)) {
    if (!ENVELOPE_KEYS.has(key)) {
      throw invalid("envelope contains unknown fields");
    }
  }
  if (
    value.kind !== PROPAGATION_KIND ||
    value.version !== PROPAGATION_VERSION
  ) {
    throw invalid("envelope kind or version mismatch");
  }
  if (byteLength(value) > MAX_ENVELOPE_BYTES) {
    throw invalid("envelope exceeds byte budget");
  }
  const snapshot: Record<string, unknown> = {};
  for (const key of ["runId", "rootRunId", "sessionId"]) {
    if (has(value, key)) snapshot[key] = value[key];
  }
  if (!snapshot.runId || !snapshot.rootRunId) {
    throw invalid("envelope requires runId and rootRunId");
  }
  for (const key of [
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
  ]) {
    if (has(value, key)) snapshot[key] = value[key];
  }
  for (const [key, limit] of [
    ["domainRefs", MAX_WORKER_ENVELOPE_DOMAIN_REFS],
    ["causalLinks", MAX_PROPAGATION_CAUSAL_LINKS],
  ] as const) {
    if (has(value, key)) {
      if (!Array.isArray(value[key]) || value[key].length > limit) {
        throw invalid(`envelope ${key} exceeds propagation limit`);
      }
      snapshot[key] = value[key];
    }
  }
  const validated = validateSnapshot(snapshot, true) as Record<string, unknown>;
  for (const key of [
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
  ]) {
    if (has(validated, key)) {
      (validated[key] as Ref).verified = false;
    }
  }
  for (const ref of (validated.domainRefs as Ref[] | undefined) ?? []) {
    ref.verified = false;
  }
  for (const link of (validated.causalLinks as CausalLink[] | undefined) ?? []) {
    link.target.verified = false;
  }
  return validated as Snapshot;
}

export function encodeWorker(snapshot: Snapshot): string {
  const envelope = encodeEnvelope(snapshot);
  const encoded = canonicalJson(envelope);
  if (Buffer.byteLength(encoded, "utf8") > MAX_ENVELOPE_BYTES) {
    throw invalid("worker envelope exceeds byte budget");
  }
  return encoded;
}

export function decodeWorker(
  payload: string | Uint8Array
): Snapshot {
  if (typeof payload !== "string" && !(payload instanceof Uint8Array)) {
    throw invalid("worker payload must be a JSON string");
  }
  const text =
    typeof payload === "string"
      ? payload
      : Buffer.from(payload).toString("utf8");
  if (Buffer.byteLength(text, "utf8") > MAX_ENVELOPE_BYTES) {
    throw invalid("worker envelope exceeds byte budget");
  }
  let data: unknown;
  try {
    data = parseStrictJson(text);
  } catch (error) {
    if (error instanceof CorrelationError) throw error;
    throw invalid("worker payload is not valid JSON");
  }
  return decodeEnvelope(data);
}

export function encodeMcpMeta(snapshot: Snapshot): Record<string, CorrelationEnvelope> {
  return { [MCP_META_KEY]: encodeEnvelope(snapshot) };
}

export function decodeMcpMeta(meta: unknown): Snapshot {
  if (!isRecord(meta)) throw invalid("MCP _meta must be an object");
  if (!Object.prototype.hasOwnProperty.call(meta, MCP_META_KEY)) {
    throw invalid("MCP _meta missing correlation entry");
  }
  const value = meta[MCP_META_KEY];
  if (value === null || value === undefined) {
    throw invalid("MCP _meta correlation entry is null");
  }
  return decodeEnvelope(value);
}

export function adoptContext(
  incoming: Snapshot,
  localRunId: string,
  sessionId?: string,
  hostScopeRef?: Ref
): Snapshot {
  const validatedIncoming = validateSnapshot(incoming, true) as Record<
    string,
    unknown
  >;
  if (!validatedIncoming.runId) {
    throw invalid("propagated context has no runId");
  }
  const runId = validId(localRunId);
  if (runId === validatedIncoming.runId) {
    throw invalid("adopted runId must differ from propagated runId");
  }
  const result: Record<string, unknown> = {
    runId,
    rootRunId: runId,
  };
  if (sessionId !== undefined) result.sessionId = sessionId;
  else if (validatedIncoming.sessionId !== undefined) {
    result.sessionId = validatedIncoming.sessionId;
  }
  for (const key of [
    "correlationRef", "sessionRef", "processRef", "checkpointRef",
  ]) {
    if (has(validatedIncoming, key)) {
      const ref = projectRef(validatedIncoming[key] as Ref);
      ref.verified = false;
      result[key] = ref;
    }
  }
  if (hostScopeRef !== undefined && hostScopeRef !== null) {
    result.scopeRef = validateRef(hostScopeRef, ["scope"]);
  }
  if (has(validatedIncoming, "domainRefs")) {
    const refs: Ref[] = [];
    for (const raw of (validatedIncoming.domainRefs as Ref[]).slice(
      0,
      MAX_WORKER_ENVELOPE_DOMAIN_REFS
    )) {
      const ref = projectRef(raw);
      ref.verified = false;
      refs.push(ref);
    }
    result.domainRefs = refs;
  }
  const links: CausalLink[] = [];
  for (const raw of (validatedIncoming.causalLinks as CausalLink[] | undefined) ?? []) {
    const target = projectRef(raw.target);
    target.verified = false;
    links.push({ type: raw.type, target });
  }
  const newLink: CausalLink = {
    type: "links-run",
    target: {
      source: OWN_RUN_SOURCE,
      type: "run",
      id: String(validatedIncoming.runId),
      verified: false,
    },
  };
  if (!links.some((item) => linkKey(item) === linkKey(newLink))) {
    links.push(newLink);
  }
  if (links.length) {
    if (links.length > MAX_CAUSAL_LINKS) {
      throw invalid("adopted causalLinks exceed snapshot limit");
    }
    result.causalLinks = links;
  }
  return validateSnapshot(result);
}

export function adoptWorkerContext(
  payload: string | Uint8Array,
  localRunId: string,
  sessionId?: string,
  hostScopeRef?: Ref
): Snapshot {
  return adoptContext(
    decodeWorker(payload),
    localRunId,
    sessionId,
    hostScopeRef
  );
}

export function adoptMcpContext(
  meta: unknown,
  localRunId: string,
  sessionId?: string,
  hostScopeRef?: Ref
): Snapshot {
  return adoptContext(
    decodeMcpMeta(meta),
    localRunId,
    sessionId,
    hostScopeRef
  );
}

const snapshotStorage = new AsyncLocalStorage<Snapshot | undefined>();

export function currentSnapshot(): Snapshot | undefined {
  const value = snapshotStorage.getStore();
  return value === undefined ? undefined : structuredClone(value);
}

export function fromContext(): { snapshot?: Snapshot; found: boolean } {
  const value = snapshotStorage.getStore();
  return value === undefined
    ? { found: false }
    : { snapshot: structuredClone(value), found: true };
}

export function withSnapshot<T>(
  snapshot: Snapshot,
  callback: () => T,
  untrusted = false
): T {
  return snapshotStorage.run(
    validateSnapshot(snapshot, untrusted),
    callback
  );
}

export const useSnapshot = withSnapshot;
export const runWithSnapshot = withSnapshot;

