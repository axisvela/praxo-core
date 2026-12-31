import { randomBytes } from "node:crypto";

import {
  LIFECYCLE_V1,
  LifecycleEvent,
  TraceContext,
} from "../lifecycle";

export interface LifecycleSpan {
  traceId: string;
  spanId: string;
  parentSpanId?: string;
  traceState?: string;
  name: string;
  kind: number;
  startTimeUnixNano: string;
  endTimeUnixNano: string;
  attributes: Array<Record<string, unknown>>;
  links?: Array<Record<string, unknown>>;
  status?: Record<string, unknown>;
  [key: string]: unknown;
}

export interface LifecycleMetricPoint {
  name: string;
  kind: "sum" | "histogram";
  labels: Record<string, string>;
  value: number;
  unit: string;
  timeUnixNano: string;
}

const ALLOWED_METRIC_LABELS = new Set([
  "outcome",
  "code",
  "category",
  "operation",
  "kind",
]);
const TRACE_ID = /^[0-9a-f]{32}$/;
const SPAN_ID = /^[0-9a-f]{16}$/;

export function toDate(value: string | undefined): Date {
  if (!value) return new Date();
  const parsed = new Date(value);
  return Number.isNaN(parsed.getTime()) ? new Date() : parsed;
}

export function unixNanos(at: Date): number {
  return at.getTime() * 1_000_000;
}

export function newTraceId(): string {
  while (true) {
    const value = randomBytes(16).toString("hex");
    if (/[1-9a-f]/.test(value)) return value;
  }
}

export function newSpanId(): string {
  while (true) {
    const value = randomBytes(8).toString("hex");
    if (/[1-9a-f]/.test(value)) return value;
  }
}

export function validSpanContext(traceId: string, spanId: string): boolean {
  return (
    TRACE_ID.test(traceId) &&
    SPAN_ID.test(spanId) &&
    /[1-9a-f]/.test(traceId) &&
    /[1-9a-f]/.test(spanId)
  );
}

export function attribute(
  key: string,
  value: string
): Record<string, unknown> {
  return { key, value: { stringValue: value } };
}

export function lifecycleAttributes(
  event: LifecycleEvent,
  includeCorrelation: boolean
): Array<Record<string, unknown>> {
  const attributes = [
    attribute("praxo.lifecycle.kind", event.kind),
    attribute("praxo.lifecycle.mode", LIFECYCLE_V1),
  ];
  if (includeCorrelation) {
    const fields: Array<[string, string | undefined]> = [
      ["praxo.session.id", event.sessionId],
      ["praxo.run.id", event.runId],
      ["praxo.root_run.id", event.rootRunId],
      ["praxo.parent_run.id", event.parentRunId],
      ["praxo.action.id", event.actionId],
      ["praxo.attempt.id", event.attemptId],
    ];
    for (const [key, value] of fields) {
      if (value) attributes.push(attribute(key, value));
    }
  }
  return attributes;
}

export function lifecycleStatus(
  event: LifecycleEvent
): Record<string, unknown> {
  if (event.outcome === "completed") return { code: 1 };
  if (event.outcome === "failed" || event.outcome === "timeout") {
    const code =
      event.error?.code ||
      (event.outcome === "timeout"
        ? "AGENT_DEADLINE_EXCEEDED"
        : "EXECUTION_FAILED");
    return { code: 2, message: code };
  }
  if (event.outcome === "cancelled") {
    return { code: 2, message: "AGENT_CANCELLED" };
  }
  return { code: 0 };
}

export function normalizeLinks(
  links: Iterable<TraceContext | Record<string, unknown>>
): Array<Record<string, unknown>> {
  const out: Array<Record<string, unknown>> = [];
  for (const link of links) {
    const record = link as Record<string, unknown>;
    const traceId = String(record.trace_id ?? record.traceId ?? "");
    const spanId = String(record.span_id ?? record.spanId ?? "");
    const traceState = String(record.tracestate ?? record.traceState ?? "");
    if (!validSpanContext(traceId, spanId)) continue;
    const item: Record<string, unknown> = { traceId, spanId };
    if (traceState) item.traceState = traceState;
    out.push(item);
  }
  return out;
}

export function boundedLabels(
  labels: Record<string, string>
): Record<string, string> {
  for (const [key, value] of Object.entries(labels)) {
    if (!ALLOWED_METRIC_LABELS.has(key)) {
      throw new Error(`otel: unbounded lifecycle metric label: ${key}`);
    }
    if (typeof value !== "string" || !value) {
      throw new Error(`otel: invalid lifecycle metric label: ${key}`);
    }
  }
  return { ...labels };
}

function labelAttributes(
  labels: Record<string, string>
): Array<Record<string, unknown>> {
  return Object.entries(labels)
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([key, value]) => attribute(key, value));
}

export function tracesPayload(
  serviceName: string,
  spans: LifecycleSpan[]
): Record<string, unknown> {
  return {
    resourceSpans: [
      {
        resource: {
          attributes: [attribute("service.name", serviceName)],
        },
        scopeSpans: [
          {
            scope: { name: "praxo-core" },
            spans: spans.map((span) => ({ ...span })),
          },
        ],
      },
    ],
  };
}

export function metricsPayload(
  serviceName: string,
  points: LifecycleMetricPoint[]
): Record<string, unknown> {
  const byName = new Map<string, LifecycleMetricPoint[]>();
  for (const point of points) {
    const items = byName.get(point.name) ?? [];
    items.push(point);
    byName.set(point.name, items);
  }
  const metrics: Array<Record<string, unknown>> = [];
  for (const [name, items] of byName) {
    const first = items[0];
    if (first.kind === "histogram") {
      metrics.push({
        name,
        description: "Lifecycle run duration",
        unit: first.unit,
        histogram: {
          dataPoints: items.map((item) => ({
            attributes: labelAttributes(item.labels),
            startTimeUnixNano: item.timeUnixNano,
            timeUnixNano: item.timeUnixNano,
            count: "1",
            sum: Number(item.value),
            min: Number(item.value),
            max: Number(item.value),
            bucketCounts: ["1"],
            explicitBounds: [],
          })),
          aggregationTemporality: 2,
        },
      });
    } else {
      metrics.push({
        name,
        description: "Lifecycle execution count",
        unit: first.unit,
        sum: {
          dataPoints: items.map((item) => ({
            attributes: labelAttributes(item.labels),
            startTimeUnixNano: item.timeUnixNano,
            timeUnixNano: item.timeUnixNano,
            asInt: String(item.value),
          })),
          aggregationTemporality: 2,
          isMonotonic: true,
        },
      });
    }
  }
  return {
    resourceMetrics: [
      {
        resource: {
          attributes: [attribute("service.name", serviceName)],
        },
        scopeMetrics: [{ scope: { name: "praxo-core" }, metrics }],
      },
    ],
  };
}
