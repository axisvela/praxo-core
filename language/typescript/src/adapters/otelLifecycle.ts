import { PraxoError } from "../errors";
import { Event, Sink } from "../event";
import {
  LIFECYCLE_MODEL_ACTION,
  LIFECYCLE_MODEL_ATTEMPT,
  LIFECYCLE_OBSERVATION_SPAN_NAMES,
  LIFECYCLE_POLICY,
  LIFECYCLE_RUN,
  LIFECYCLE_TOOL_ACTION,
  LIFECYCLE_TOOL_ATTEMPT,
  LIFECYCLE_V1,
  LifecycleEvent,
  LifecycleObserver,
  TraceContext,
  currentTraceContext,
} from "../lifecycle";
import {
  HTTP_ERROR_LIMIT,
  HTTP_RESPONSE_LIMIT,
  readBoundedBody,
} from "./httpBudget";
import type { OtelHttpRequest, OtelHttpResponse, OtelTransport } from "./otel";
import {
  LifecycleMetricPoint,
  LifecycleSpan,
  attribute,
  boundedLabels,
  lifecycleAttributes,
  lifecycleStatus,
  metricsPayload,
  newSpanId,
  newTraceId,
  normalizeLinks,
  toDate,
  tracesPayload,
  unixNanos,
  validSpanContext,
} from "./otelLifecyclePayload";

export type { LifecycleMetricPoint, LifecycleSpan } from "./otelLifecyclePayload";

export interface LifecycleOptions {
  mode?: string;
  includeCorrelationIds?: boolean;
  links?: (
    event: LifecycleEvent
  ) => Iterable<TraceContext | Record<string, unknown>>;
  endpoint?: string;
  metricsEndpoint?: string;
  serviceName?: string;
  transport?: OtelTransport;
  timeoutMs?: number;
  deduplicateLegacyEvents?: boolean;
}

interface ActiveSpan {
  span: LifecycleSpan;
  startedAt: number;
  event: LifecycleEvent;
}

interface ResolvedOptions {
  mode: string;
  includeCorrelationIds: boolean;
  links?: LifecycleOptions["links"];
  endpoint: string;
  metricsEndpoint: string;
  serviceName: string;
  transport: OtelTransport;
  timeoutMs: number;
  deduplicateLegacyEvents: boolean;
}

export class Lifecycle implements LifecycleObserver, Sink {
  private readonly options: ResolvedOptions;
  private readonly active = new Map<string, ActiveSpan>();
  private readonly completed: LifecycleSpan[] = [];
  private readonly pendingSpans: LifecycleSpan[] = [];
  private readonly recorded: LifecycleMetricPoint[] = [];
  private readonly pendingMetrics: LifecycleMetricPoint[] = [];
  private readonly seenLegacy = new Set<string>();
  private legacySink: Sink | undefined;

  constructor(options: LifecycleOptions = {}) {
    const mode = options.mode ?? LIFECYCLE_V1;
    if (mode !== LIFECYCLE_V1) {
      throw new PraxoError("otel: lifecycle mode must be lifecycle-v1");
    }
    this.options = {
      mode,
      includeCorrelationIds: options.includeCorrelationIds === true,
      links: options.links,
      endpoint: options.endpoint || "http://127.0.0.1:4318/v1/traces",
      metricsEndpoint:
        options.metricsEndpoint || "http://127.0.0.1:4318/v1/metrics",
      serviceName: options.serviceName || "praxo-core",
      transport: options.transport ?? this.post,
      timeoutMs: options.timeoutMs ?? 30000,
      deduplicateLegacyEvents: options.deduplicateLegacyEvents !== false,
    };
  }

  get spans(): LifecycleSpan[] {
    return [...this.completed];
  }

  get metrics(): LifecycleMetricPoint[] {
    return [...this.recorded];
  }

  get activeCount(): number {
    return this.active.size;
  }

  completedSpans(): LifecycleSpan[] {
    return [...this.completed];
  }

  metricPoints(): LifecycleMetricPoint[] {
    return [...this.recorded];
  }

  observeLifecycle(event: LifecycleEvent): void {
    if (event.phase === "start") this.start(event);
    else if (event.phase === "end") this.end(event);
  }

  async emit(event: Event): Promise<void> {
    const key = [
      event.sessionId,
      event.runId ?? "",
      event.type,
      event.at ?? "",
      JSON.stringify(event.data ?? {}),
    ].join("|");
    if (this.seenLegacy.has(key)) return;
    this.seenLegacy.add(key);
    if (
      this.options.deduplicateLegacyEvents &&
      ["run.started", "run.completed", "run.failed", "tool.call"].includes(
        event.type
      )
    ) {
      return;
    }
    if (!this.legacySink) {
      const module = require("./otel") as typeof import("./otel");
      this.legacySink = new module.OtelSink({
        endpoint: this.options.endpoint,
        serviceName: this.options.serviceName,
        transport: this.options.transport,
        timeoutMs: this.options.timeoutMs,
        includeCorrelationIds: this.options.includeCorrelationIds,
      });
    }
    await this.legacySink.emit(event);
  }

  private key(event: LifecycleEvent): string {
    let actionId = event.actionId ?? "";
    let attemptId = event.attemptId ?? "";
    if (event.kind === LIFECYCLE_RUN) {
      actionId = "";
      attemptId = "";
    }
    if (
      event.kind === LIFECYCLE_MODEL_ACTION ||
      event.kind === LIFECYCLE_TOOL_ACTION
    ) {
      attemptId = "";
    }
    return JSON.stringify([
      event.kind,
      event.runId ?? "",
      actionId,
      attemptId,
    ]);
  }

  private parent(event: LifecycleEvent): LifecycleSpan | undefined {
    const runId = event.runId ?? "";
    const actionId = event.actionId ?? "";
    const candidates: Array<[string, string, string, string]> = [];
    if (event.kind === LIFECYCLE_MODEL_ATTEMPT) {
      candidates.push([LIFECYCLE_MODEL_ACTION, runId, actionId, ""]);
    } else if (event.kind === LIFECYCLE_TOOL_ATTEMPT) {
      candidates.push([LIFECYCLE_TOOL_ACTION, runId, actionId, ""]);
    } else if (event.kind === LIFECYCLE_POLICY) {
      candidates.push(
        [LIFECYCLE_MODEL_ACTION, runId, actionId, ""],
        [LIFECYCLE_TOOL_ACTION, runId, actionId, ""],
        [LIFECYCLE_RUN, runId, "", ""]
      );
    } else if (
      event.kind === LIFECYCLE_MODEL_ACTION ||
      event.kind === LIFECYCLE_TOOL_ACTION
    ) {
      candidates.push([LIFECYCLE_RUN, runId, "", ""]);
    }
    for (const candidate of candidates) {
      const active = this.active.get(JSON.stringify(candidate));
      if (
        active &&
        validSpanContext(active.span.traceId, active.span.spanId)
      ) {
        return active.span;
      }
    }
    return undefined;
  }

  private start(event: LifecycleEvent): void {
    const at = toDate(event.at);
    const parent = this.parent(event);
    let traceId = "";
    let parentSpanId = "";
    let traceState = "";
    if (parent) {
      traceId = parent.traceId;
      parentSpanId = parent.spanId;
      traceState = parent.traceState ?? "";
    } else if (event.kind === LIFECYCLE_RUN) {
      const incoming = currentTraceContext();
      if (
        incoming &&
        validSpanContext(incoming.traceId, incoming.spanId)
      ) {
        traceId = incoming.traceId;
        parentSpanId = incoming.spanId;
        traceState = incoming.tracestate ?? "";
      }
    }
    if (!traceId) traceId = newTraceId();
    const spanId = newSpanId();
    const startNanos = String(unixNanos(at));
    const span: LifecycleSpan = {
      traceId,
      spanId,
      name:
        LIFECYCLE_OBSERVATION_SPAN_NAMES[event.kind] ?? "execution.unknown",
      kind: 1,
      startTimeUnixNano: startNanos,
      endTimeUnixNano: startNanos,
      attributes: lifecycleAttributes(
        event,
        this.options.includeCorrelationIds
      ),
    };
    if (parentSpanId) span.parentSpanId = parentSpanId;
    if (traceState) span.traceState = traceState;
    if (this.options.links) {
      const callback = this.options.links as unknown as (
        ...args: unknown[]
      ) => Iterable<TraceContext | Record<string, unknown>>;
      const value =
        callback.length >= 2
          ? callback(currentTraceContext(), event)
          : callback(event);
      const links = normalizeLinks(value);
      if (links.length) span.links = links;
    }
    this.active.set(this.key(event), {
      span,
      startedAt: at.getTime(),
      event,
    });
  }

  private end(event: LifecycleEvent): void {
    const at = toDate(event.at);
    const active = this.active.get(this.key(event));
    if (!active) return;
    this.active.delete(this.key(event));
    const span = active.span;
    const startNanos = Number(span.startTimeUnixNano);
    const endNanos = Math.max(startNanos, unixNanos(at));
    span.endTimeUnixNano = String(endNanos);
    span.attributes = [
      ...span.attributes,
      attribute("praxo.outcome", event.outcome ?? ""),
    ];
    if (event.error) {
      span.attributes.push(
        attribute("praxo.error.code", event.error.code),
        attribute("praxo.error.category", event.error.category),
        attribute("praxo.error.operation", event.error.operation)
      );
    }
    span.status = lifecycleStatus(event);
    this.completed.push(span);
    this.pendingSpans.push(span);
    this.recordMetrics(active, event, String(endNanos));
  }

  private recordMetrics(
    active: ActiveSpan,
    event: LifecycleEvent,
    timeUnixNano: string
  ): void {
    if (event.kind === LIFECYCLE_RUN) {
      const elapsed = Math.max(
        0,
        (toDate(event.at).getTime() - active.startedAt) / 1000
      );
      const labels: Record<string, string> = {
        outcome: event.outcome ?? "",
      };
      if (event.error) {
        labels.code = event.error.code;
        labels.category = event.error.category;
        labels.operation = event.error.operation;
      }
      const bounded = boundedLabels(labels);
      this.addMetric(
        "praxo.execution.runs",
        "sum",
        bounded,
        1,
        "{run}",
        timeUnixNano
      );
      this.addMetric(
        "praxo.execution.run.duration",
        "histogram",
        bounded,
        elapsed,
        "s",
        timeUnixNano
      );
      return;
    }
    if (
      event.kind === LIFECYCLE_MODEL_ATTEMPT ||
      event.kind === LIFECYCLE_TOOL_ATTEMPT
    ) {
      this.addMetric(
        "praxo.execution.attempts",
        "sum",
        boundedLabels({
          kind: event.kind,
          outcome: event.outcome ?? "",
        }),
        1,
        "{attempt}",
        timeUnixNano
      );
    }
  }

  private addMetric(
    name: string,
    kind: "sum" | "histogram",
    labels: Record<string, string>,
    value: number,
    unit: string,
    timeUnixNano: string
  ): void {
    const point: LifecycleMetricPoint = {
      name,
      kind,
      labels,
      value,
      unit,
      timeUnixNano,
    };
    this.recorded.push(point);
    this.pendingMetrics.push(point);
  }

  async flush(): Promise<void> {
    if (this.pendingSpans.length) {
      const spans = [...this.pendingSpans];
      await this.postJson(
        this.options.endpoint,
        tracesPayload(this.options.serviceName, spans)
      );
      this.pendingSpans.length = 0;
    }
    if (this.pendingMetrics.length) {
      const metrics = [...this.pendingMetrics];
      await this.postJson(
        this.options.metricsEndpoint,
        metricsPayload(this.options.serviceName, metrics)
      );
      this.pendingMetrics.length = 0;
    }
  }

  async export(): Promise<void> {
    await this.flush();
  }

  tracesPayload(): Record<string, unknown> {
    return tracesPayload(
      this.options.serviceName,
      this.pendingSpans.length ? this.pendingSpans : this.completed
    );
  }

  metricsPayload(): Record<string, unknown> {
    return metricsPayload(
      this.options.serviceName,
      this.pendingMetrics.length ? this.pendingMetrics : this.recorded
    );
  }

  private async postJson(
    endpoint: string,
    payload: Record<string, unknown>
  ): Promise<void> {
    const response = await this.options.transport({
      method: "POST",
      url: endpoint,
      headers: { "content-type": "application/json" },
      body: JSON.stringify(payload),
    });
    if (response.status < 200 || response.status >= 300) {
      throw new PraxoError(
        `otel: HTTP ${response.status}: ${response.body.slice(0, 512).trim()}`
      );
    }
  }

  private async post(request: OtelHttpRequest): Promise<OtelHttpResponse> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.options.timeoutMs);
    try {
      const response = await fetch(request.url, {
        method: request.method,
        headers: request.headers,
        body: request.body,
        signal: controller.signal,
        redirect: "manual",
      });
      const body = await readBoundedBody(
        response,
        "otel",
        response.ok ? HTTP_RESPONSE_LIMIT : HTTP_ERROR_LIMIT
      );
      return { status: response.status, body: body.slice(0, 512) };
    } finally {
      clearTimeout(timer);
    }
  }
}

export { Lifecycle as OtelLifecycle };

export function newLifecycle(options: LifecycleOptions = {}): Lifecycle {
  return new Lifecycle(options);
}

