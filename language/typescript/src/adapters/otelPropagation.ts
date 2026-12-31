import { PraxoError } from "../errors";
import {
  TraceContext,
  currentTraceContext,
  runWithTraceContext,
} from "../lifecycle";

const TRACE_PARENT =
  /^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$/;
const TRACE_STATE_KEY =
  /^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$/;
const TRACE_STATE_VALUE = /^[\x20-\x2b\x2d-\x3c\x3e-\x7e]+$/;
const FLAGS = /^[0-9a-f]{2}$/;
const TRACE_ID = /^[0-9a-f]{32}$/;
const SPAN_ID = /^[0-9a-f]{16}$/;
const MAX_TRACE_STATE_BYTES = 512;
const MAX_TRACE_STATE_MEMBERS = 32;

export class InvalidTraceParentError extends PraxoError {
  constructor(message = "otel: invalid traceparent") {
    super(message, "AGENT_CORRELATION_INVALID");
    this.name = "InvalidTraceParentError";
  }
}

function hasControl(value: string): boolean {
  for (const char of value) {
    const code = char.charCodeAt(0);
    if (code < 32 || code === 127) return true;
  }
  return false;
}

function zeroHex(value: string): boolean {
  return value.split("").every((char) => char === "0");
}

function invalid(): never {
  throw new InvalidTraceParentError();
}

export function parseTraceParent(value: string): TraceContext {
  if (typeof value !== "string" || value.length > 55) invalid();
  const match = TRACE_PARENT.exec(value);
  if (!match) invalid();
  const [, traceId, spanId, flags] = match;
  if (zeroHex(traceId) || zeroHex(spanId)) invalid();
  return {
    traceId,
    spanId,
    flags,
    sampled: (parseInt(flags, 16) & 1) === 1,
  };
}

export function formatTraceParent(
  traceId: string,
  spanId: string,
  flags = "01"
): string {
  if (!TRACE_ID.test(traceId) || zeroHex(traceId)) invalid();
  if (!SPAN_ID.test(spanId) || zeroHex(spanId)) invalid();
  const selected = flags || "01";
  if (!FLAGS.test(selected)) invalid();
  return `00-${traceId}-${spanId}-${selected}`;
}

export function parseTraceState(value: string): string {
  if (typeof value !== "string" || !value.trim()) invalid();
  if (
    hasControl(value) ||
    Buffer.byteLength(value, "utf8") > MAX_TRACE_STATE_BYTES
  ) {
    invalid();
  }
  const parts = value.split(",");
  if (parts.length > MAX_TRACE_STATE_MEMBERS) invalid();
  const seen = new Set<string>();
  const normalized: string[] = [];
  for (const part of parts) {
    const text = part.trim();
    const separator = text.indexOf("=");
    if (separator < 0) invalid();
    const key = text.slice(0, separator);
    const memberValue = text.slice(separator + 1);
    if (!TRACE_STATE_KEY.test(key) || seen.has(key)) invalid();
    if (
      !memberValue ||
      !TRACE_STATE_VALUE.test(memberValue) ||
      memberValue.startsWith(" ") ||
      memberValue.endsWith(" ")
    ) {
      invalid();
    }
    seen.add(key);
    normalized.push(`${key}=${memberValue}`);
  }
  return normalized.join(",");
}

export class W3CPropagator {
  inject(context?: TraceContext): Record<string, string> {
    const active = context ?? currentTraceContext();
    if (!active) return {};
    const headers: Record<string, string> = {
      traceparent: formatTraceParent(
        active.traceId,
        active.spanId,
        active.flags ?? "01"
      ),
    };
    if (active.tracestate) {
      headers.tracestate = parseTraceState(active.tracestate);
    }
    return headers;
  }

  extract(
    headers: Record<string, unknown>,
    context?: TraceContext
  ): TraceContext | undefined {
    const lowered: Record<string, string> = {};
    for (const [key, value] of Object.entries(headers)) {
      if (typeof value !== "string" || hasControl(value)) invalid();
      lowered[key.toLowerCase()] = value;
    }
    if (!("traceparent" in lowered)) return context;
    const parsed = parseTraceParent(lowered.traceparent);
    let tracestate = "";
    if ("tracestate" in lowered) {
      tracestate = parseTraceState(lowered.tracestate);
    }
    return {
      traceId: parsed.traceId,
      spanId: parsed.spanId,
      flags: parsed.flags,
      tracestate,
      sampled: parsed.sampled,
    };
  }

  withContext<T>(
    headers: Record<string, unknown>,
    callback: () => T
  ): T {
    return runWithTraceContext(this.extract(headers), callback);
  }

  use<T>(headers: Record<string, unknown>, callback: () => T): T {
    return this.withContext(headers, callback);
  }
}

export function newW3CPropagator(): W3CPropagator {
  return new W3CPropagator();
}

export { W3CPropagator as Propagator };
