import { hasControl } from "./correlationJson";
import { invalid } from "./correlationProfile";
import { isRecord, validateRef } from "./correlationValidation";

export const PRODUCT_TYPES: Record<string, Record<string, string>> = {
  nomivela: {
    registryAgent: "registryAgent",
    namespace: "namespace",
    instance: "instance",
    evidence: "external",
  },
  eidovela: {
    verifiedContext: "principal",
  },
  symbivela: {
    approval: "approval",
    humanDecision: "humanDecision",
  },
  rheovela: {
    process: "process",
    event: "event",
  },
  aegivela: {
    policyEvaluation: "policyEvaluation",
    policyDecision: "policyDecision",
    approval: "approval",
    grant: "grant",
    evidence: "external",
  },
  harmovela: {
    envelope: "correlation",
    event: "event",
  },
  kelivela: {
    sandbox: "sandbox",
    operation: "operation",
  },
  ontovela: {
    twin: "twin",
    assertion: "assertion",
    snapshot: "snapshot",
    effect: "effect",
    receipt: "receipt",
  },
};

export function _text(
  record: Record<string, unknown>,
  key: string,
  label = ""
): string {
  const value = record[key];
  if (
    typeof value !== "string" ||
    !value ||
    value !== value.trim() ||
    hasControl(value)
  ) {
    throw invalid(`${label || key} must be a non-empty trimmed string`);
  }
  return value;
}

export function _record(
  value: unknown,
  label: string
): Record<string, unknown> {
  if (!isRecord(value)) throw invalid(`${label} must be an object`);
  return value;
}

export function _int(
  record: Record<string, unknown>,
  key: string,
  minimum = 1
): number {
  const value = record[key];
  if (!Number.isInteger(value) || typeof value !== "number" || value < minimum) {
    throw invalid(`${key} must be an integer >= ${minimum}`);
  }
  return value;
}

export function _bool(
  record: Record<string, unknown>,
  key: string
): boolean {
  const value = record[key];
  if (typeof value !== "boolean") {
    throw invalid(`${key} must be boolean`);
  }
  return value;
}

export function _snakeCamel(
  record: Record<string, unknown>,
  snake: string,
  camel: string
): [string, unknown] {
  if (
    snake in record &&
    camel in record &&
    record[snake] !== record[camel]
  ) {
    throw invalid(`conflicting ${snake}/${camel} fields`);
  }
  if (snake in record) return [snake, record[snake]];
  if (camel in record) return [camel, record[camel]];
  return ["", undefined];
}

export function mapRef(
  product: string,
  kind: string,
  recordValue: unknown,
  trusted = false
): Record<string, unknown> {
  const mapping = PRODUCT_TYPES[product];
  if (!mapping) throw invalid(`unknown product: ${product}`);
  const coreType = mapping[kind];
  if (!coreType) {
    throw invalid(`unknown ${product} mapping kind: ${kind}`);
  }
  const record = _record(recordValue, "product record");
  const ref: Record<string, unknown> = {
    source: product,
    type: coreType,
    id: _text(record, "id"),
  };
  if ("version" in record) {
    ref.version = _text(record, "version");
  }
  if ("verified" in record && typeof record.verified !== "boolean") {
    throw invalid("verified must be boolean");
  }
  ref.verified = trusted ? Boolean(record.verified ?? false) : false;
  return validateRef(ref, [coreType], !trusted) as unknown as Record<
    string,
    unknown
  >;
}

export function mapNomivelaEvidence(
  recordValue: unknown
): Record<string, unknown> {
  const record = _record(recordValue, "NOMIVELA evidence");
  const source = _text(record, "source", "evidence source");
  const correlationId = _text(
    record,
    "correlationId",
    "evidence correlationId"
  );
  const evidenceId = record.id || `${source}:${correlationId}`;
  if (typeof evidenceId !== "string") {
    throw invalid("NOMIVELA evidence id must be a string");
  }
  const payload: Record<string, unknown> = { id: evidenceId };
  if ("version" in record) payload.version = record.version;
  return mapRef("nomivela", "evidence", payload, false);
}

function validateEidovelaInstance(
  value: unknown
): Record<string, unknown> {
  const instance = _record(value, "EIDOVELA instance");
  const result: Record<string, unknown> = {};
  for (const key of ["instanceId", "agentId"]) {
    result[key] = _text(instance, key, `EIDOVELA instance ${key}`);
  }
  result.state = _text(
    instance,
    "state",
    "EIDOVELA instance state"
  );
  if (
    ![
      "pending", "active", "quarantined", "terminated", "expired",
    ].includes(String(result.state))
  ) {
    throw invalid("EIDOVELA instance state not in frozen enum");
  }
  result.generation = _int(instance, "generation");
  result.tokenable = _bool(instance, "tokenable");
  for (const key of [
    "namespace", "workloadRegistrationId", "workloadId", "artifactDigest",
    "attestationRef", "leaseExpiresAt",
  ]) {
    if (key in instance) {
      result[key] = _text(
        instance,
        key,
        `EIDOVELA instance ${key}`
      );
    }
  }
  return result;
}

export function mapEidovelaContext(
  recordValue: unknown,
  profile: string
): Record<string, unknown> {
  const record = _record(recordValue, "EIDOVELA verified context");
  if (profile !== "v2" && profile !== "v3") {
    throw invalid("EIDOVELA profile must be v2 or v3");
  }
  const issuer = _text(record, "issuer", "EIDOVELA issuer");
  const identityType = (record.identityType ?? "") as string;
  if (
    ![
      "interactive", "autonomous", "digitalEmployee",
    ].includes(identityType) &&
    identityType !== ""
  ) {
    throw invalid("EIDOVELA identityType not in frozen enum");
  }
  const subject = record.subjectRef;
  let subjectId: string | null = null;
  if (isRecord(subject)) {
    subjectId = _text(
      subject,
      "id",
      "EIDOVELA subjectRef.id"
    );
  } else if (typeof subject === "string") {
    subjectId = _text(record, "subjectRef", "EIDOVELA subjectRef");
  } else if (subject !== undefined && subject !== null) {
    throw invalid("EIDOVELA subjectRef must be a string or object");
  }
  let namespace: string | null = null;
  if (profile === "v3") {
    if ("tenant_id" in record) {
      throw invalid("EIDOVELA v3 uses namespace, not legacy tenant_id");
    }
    namespace = _text(record, "namespace", "EIDOVELA v3 namespace");
  }
  if (subjectId === null) {
    if (
      profile !== "v3" ||
      identityType !== "autonomous" ||
      typeof record.agentId !== "string"
    ) {
      throw invalid(
        "EIDOVELA verified context requires subjectRef unless autonomous v3"
      );
    }
  }
  const result: Record<string, unknown> = {
    profile,
    issuer,
    namespace,
  };
  if (subjectId !== null) {
    const compositeId = `${issuer}:${namespace ?? "-"}:${subjectId}`;
    result.principalRef = mapRef(
      "eidovela",
      "verifiedContext",
      {
        id: compositeId,
        version: profile,
        verified: record.verified ?? false,
      },
      false
    );
  }
  for (const key of [
    "agentRef", "agentId", "registryClass", "authorityRootRef",
    "sponsorRef",
  ]) {
    if (key in record) result[key] = _text(record, key, `EIDOVELA ${key}`);
  }
  if ("agentClass" in record) {
    const agentClass = _text(
      record,
      "agentClass",
      "EIDOVELA agentClass"
    );
    if (!["twin", "service", "ephemeral"].includes(agentClass)) {
      throw invalid("EIDOVELA agentClass not in frozen enum");
    }
    result.agentClass = agentClass;
  }
  if ("identityType" in record) {
    result.identityType = identityType;
    if (identityType === "autonomous" && "subjectRef" in record) {
      throw invalid(
        "EIDOVELA autonomous identity must not carry subjectRef"
      );
    }
  }
  if ("agentState" in record) {
    const state = _text(record, "agentState", "EIDOVELA agentState");
    if (
      ![
        "draft", "registered", "approved", "active", "suspended", "retired",
      ].includes(state)
    ) {
      throw invalid("EIDOVELA agentState not in frozen enum");
    }
    result.agentState = state;
  }
  if ("identityState" in record) {
    const state = _text(
      record,
      "identityState",
      "EIDOVELA identityState"
    );
    if (
      !["allocated", "bound", "active", "suspended", "revoked"].includes(
        state
      )
    ) {
      throw invalid("EIDOVELA identityState not in frozen enum");
    }
    result.identityState = state;
  }
  for (const key of ["agentEpoch", "identityEpoch"]) {
    if (key in record) result[key] = _int(record, key);
  }
  if ("tokenable" in record) result.tokenable = _bool(record, "tokenable");
  if ("instance" in record) {
    result.instance = validateEidovelaInstance(record.instance);
  }
  if (profile === "v2" && "tenant_id" in record) {
    const raw = record.tenant_id;
    if (typeof raw !== "string" || !raw.trim()) {
      throw invalid("EIDOVELA raw tenant_id invalid");
    }
    result.rawTenantClaim = raw;
  }
  return result;
}

