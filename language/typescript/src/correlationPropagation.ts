import { AsyncLocalStorage } from "node:async_hooks";

import { byteLength, canonicalJson, hasControl, parseStrictJson } from "./correlationJson";
import {
  MAX_CAUSAL_LINKS,
  MAX_ENVELOPE_BYTES,
  MAX_PROPAGATION_CAUSAL_LINKS,
  MAX_TRACESTATE_BYTES,
  MAX_TRACESTATE_MEMBERS,
  MAX_WORKER_ENVELOPE_DOMAIN_REFS,
  MCP_META_KEY,
  PROPAGATION_KIND,
  PROPAGATION_VERSION,
  CausalLink,
  CorrelationError,
  CorrelationEnvelope,
  Observation,
  Ref,
  Snapshot,
  TraceParent,
  TraceStateMember,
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

const TRACEPARENT_RE = /^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$/;
const TRACESTATE_KEY_RE =
  /^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$/;
const TRACESTATE_VALUE_RE = /^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$/;
const ENVELOPE_KEYS = new Set([
  "kind", "version", "runId", "rootRunId", "sessionId",
  "correlationRef", "sessionRef", "processRef", "checkpointRef",
  "domainRefs", "causalLinks",
]);
const OWN_RUN_SOURCE = "praxo-core";

function zeroHex(value: string): boolean {
  return value.split("").every((char) => char === "0");
}

export function validateTraceparent(value: unknown): TraceParent {
  if (typeof value !== "string" || value.length > 55) {
    throw invalid("traceparent must be a string of at most 55 characters");
  }
  const match = TRACEPARENT_RE.exec(value);
  if (!match) {
    throw invalid("traceparent must be strict lowercase version 00");
  }
  const [, traceId, spanId, flags] = match;
  if (zeroHex(traceId)) {
    throw invalid("traceparent trace-id must not be all zero");
  }
  if (zeroHex(spanId)) {
    throw invalid("traceparent parent-id must not be all zero");
  }
  return {
    version: "00",
    traceId,
    spanId,
    flags,
    sampled: (parseInt(flags, 16) & 1) === 1,
  };
}

export const parseTraceParent = validateTraceparent;

export function formatTraceparent(
  traceId: unknown,
  spanId: unknown,
  flags = "01"
): string {
  if (typeof traceId !== "string" || !/^[0-9a-f]{32}$/.test(traceId)) {
    throw invalid("trace-id must be 32 lowercase hex characters");
  }
  if (zeroHex(traceId)) throw invalid("trace-id must not be all zero");
  if (typeof spanId !== "string" || !/^[0-9a-f]{16}$/.test(spanId)) {
    throw invalid("span-id must be 16 lowercase hex characters");
  }
  if (zeroHex(spanId)) throw invalid("span-id must not be all zero");
  if (typeof flags !== "string" || !/^[0-9a-f]{2}$/.test(flags)) {
    throw invalid("trace flags must be 2 lowercase hex characters");
  }
  const value = `00-${traceId}-${spanId}-${flags}`;
  validateTraceparent(value);
  return value;
}

export const formatTraceParent = formatTraceparent;

export function validateTracestate(
  value: unknown
): TraceStateMember[] {
  if (value === null || value === undefined) return [];
  if (typeof value !== "string") {
    throw invalid("tracestate must be a string");
  }
  if (hasControl(value)) {
    throw invalid("tracestate contains control characters");
  }
  if (Buffer.byteLength(value, "utf8") > MAX_TRACESTATE_BYTES) {
    throw invalid("tracestate exceeds byte limit");
  }
  if (!value.trim()) {
    throw invalid("tracestate must not be empty when present");
  }
  const members = value.split(",");
  if (members.length > MAX_TRACESTATE_MEMBERS) {
    throw invalid("tracestate exceeds member limit");
  }
  const seen = new Set<string>();
  const parsed: TraceStateMember[] = [];
  for (const member of members) {
    const text = member.trim();
    const separator = text.indexOf("=");
    if (separator < 0) throw invalid("tracestate member missing '='");
    const key = text.slice(0, separator);
    const val = text.slice(separator + 1);
    if (!TRACESTATE_KEY_RE.test(key)) {
      throw invalid("tracestate key invalid");
    }
    if (seen.has(key)) throw invalid("duplicate tracestate key");
    if (
      !val ||
      !TRACESTATE_VALUE_RE.test(val) ||
      val.endsWith(" ") ||
      val.startsWith(" ")
    ) {
      throw invalid("tracestate value invalid");
    }
    seen.add(key);
    parsed.push({ key, value: val });
  }
  return parsed;
}

export const parseTraceState = validateTracestate;

export function formatTracestate(members: unknown): string {
  if (!Array.isArray(members) || !members.length) return "";
  const pieces = members.map((member) => {
    const record = member as Record<string, unknown>;
    return `${String(record.key ?? "")}=${String(record.value ?? "")}`;
  });
  const normalized = pieces.join(",");
  validateTracestate(normalized);
  return normalized;
}

export const formatTraceState = formatTracestate;

export interface ObservationOptions {
  traceId?: string;
  spanId?: string;
  flags?: string;
  tracestate?: string | null;
  traceparent?: string | null;
  trace_id?: string;
  span_id?: string;
  trace_parent?: string;
}

export function encodeObservation(
  options: ObservationOptions | string = {},
  spanIdArg?: string,
  flagsArg = "01",
  tracestateArg?: string | null,
  traceparentArg?: string | null
): Record<string, string> {
  const optionsIsObject =
    typeof options === "object" &&
    options !== null &&
    !Array.isArray(options);
  let traceId: string | undefined;
  let spanId: string | undefined;
  let flags = "01";
  let tracestate: string | null | undefined;
  let traceparent: string | null | undefined;
  if (optionsIsObject) {
    traceId = options.traceId ?? options.trace_id;
    spanId = options.spanId ?? options.span_id;
    flags = options.flags ?? "01";
    tracestate = options.tracestate;
    traceparent = options.traceparent ?? options.trace_parent;
  } else {
    traceId = options as unknown as string | undefined;
    spanId = spanIdArg;
    flags = flagsArg;
    tracestate = tracestateArg;
    traceparent = traceparentArg;
  }
  if (traceparent !== undefined && traceparent !== null) {
    const parsed = validateTraceparent(traceparent);
    if (
      traceId !== undefined &&
      traceId !== null ||
      spanId !== undefined &&
      spanId !== null
    ) {
      throw invalid("provide traceparent or trace_id/span_id, not both");
    }
    traceId = parsed.traceId;
    spanId = parsed.spanId;
    flags = parsed.flags;
  }
  const headers: Record<string, string> = {
    traceparent: formatTraceparent(traceId, spanId, flags),
  };
  if (tracestate !== undefined && tracestate !== null) {
    const parsedState = validateTracestate(tracestate);
    if (parsedState.length) {
      headers.tracestate = parsedState
        .map((item) => `${item.key}=${item.value}`)
        .join(",");
    }
  }
  return headers;
}

export function encodeObservationFromTraceparent(
  traceparent: string,
  tracestate?: string | null
): Record<string, string> {
  const parsed = validateTraceparent(traceparent);
  return encodeObservation(parsed.traceId, parsed.spanId, parsed.flags, tracestate);
}

export function decodeObservation(
  headers: Record<string, unknown>
): Observation {
  if (!isRecord(headers)) throw invalid("headers must be an object");
  const lowered: Record<string, string> = {};
  for (const [key, value] of Object.entries(headers)) {
    if (typeof value !== "string" || hasControl(value)) {
      throw invalid("header value contains control characters");
    }
    lowered[key.toLowerCase()] = value;
  }
  if (!Object.prototype.hasOwnProperty.call(lowered, "traceparent")) {
    throw invalid("traceparent header is required");
  }
  const parsed = validateTraceparent(lowered.traceparent);
  const rawState = lowered.tracestate;
  const parsedState =
    rawState !== undefined ? validateTracestate(rawState) : [];
  const normalizedState =
    parsedState.map((item) => `${item.key}=${item.value}`).join(",") || null;
  return {
    traceId: parsed.traceId,
    spanId: parsed.spanId,
    flags: parsed.flags,
    sampled: parsed.sampled,
    tracestate: normalizedState,
  };
}

function has(record: Record<string, unknown>, key: string): boolean {
  return (
    Object.prototype.hasOwnProperty.call(record, key) &&
    record[key] !== undefined
  );
}

