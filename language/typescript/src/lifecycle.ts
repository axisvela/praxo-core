import { AsyncLocalStorage } from "node:async_hooks";

export const LIFECYCLE_RUN = "run";
export const LIFECYCLE_POLICY = "policy";
export const LIFECYCLE_MODEL_ACTION = "modelAction";
export const LIFECYCLE_MODEL_ATTEMPT = "modelAttempt";
export const LIFECYCLE_TOOL_ACTION = "toolAction";
export const LIFECYCLE_TOOL_ATTEMPT = "toolAttempt";
export const LIFECYCLE_KINDS = [
  LIFECYCLE_RUN,
  LIFECYCLE_POLICY,
  LIFECYCLE_MODEL_ACTION,
  LIFECYCLE_MODEL_ATTEMPT,
  LIFECYCLE_TOOL_ACTION,
  LIFECYCLE_TOOL_ATTEMPT,
] as const;

export type LifecycleKind =
  | "run"
  | "policy"
  | "modelAction"
  | "modelAttempt"
  | "toolAction"
  | "toolAttempt";

export const LIFECYCLE_START = "start";
export const LIFECYCLE_END = "end";
export const LIFECYCLE_PHASES = [LIFECYCLE_START, LIFECYCLE_END] as const;
export type LifecyclePhase = "start" | "end";

export const LIFECYCLE_OUTCOME_COMPLETED = "completed";
export const LIFECYCLE_OUTCOME_POLICY_DENIED = "policy-denied";
export const LIFECYCLE_OUTCOME_FAILED = "failed";
export const LIFECYCLE_OUTCOME_CANCELLED = "cancelled";
export const LIFECYCLE_OUTCOME_TIMEOUT = "timeout";
export const LIFECYCLE_OUTCOME_UNKNOWN = "unknown";
export const LIFECYCLE_OUTCOMES = [
  LIFECYCLE_OUTCOME_COMPLETED,
  LIFECYCLE_OUTCOME_POLICY_DENIED,
  LIFECYCLE_OUTCOME_FAILED,
  LIFECYCLE_OUTCOME_CANCELLED,
  LIFECYCLE_OUTCOME_TIMEOUT,
  LIFECYCLE_OUTCOME_UNKNOWN,
] as const;

export type LifecycleOutcome =
  | "completed"
  | "policy-denied"
  | "failed"
  | "cancelled"
  | "timeout"
  | "unknown";

export const LifecycleKind = {
  RUN: LIFECYCLE_RUN,
  POLICY: LIFECYCLE_POLICY,
  MODEL_ACTION: LIFECYCLE_MODEL_ACTION,
  MODEL_ATTEMPT: LIFECYCLE_MODEL_ATTEMPT,
  TOOL_ACTION: LIFECYCLE_TOOL_ACTION,
  TOOL_ATTEMPT: LIFECYCLE_TOOL_ATTEMPT,
} as const;

export const LifecyclePhase = {
  START: LIFECYCLE_START,
  END: LIFECYCLE_END,
} as const;

export const LifecycleOutcome = {
  COMPLETED: LIFECYCLE_OUTCOME_COMPLETED,
  POLICY_DENIED: LIFECYCLE_OUTCOME_POLICY_DENIED,
  FAILED: LIFECYCLE_OUTCOME_FAILED,
  CANCELLED: LIFECYCLE_OUTCOME_CANCELLED,
  TIMEOUT: LIFECYCLE_OUTCOME_TIMEOUT,
  UNKNOWN: LIFECYCLE_OUTCOME_UNKNOWN,
} as const;

export const LIFECYCLE_V1 = "lifecycle-v1";
export const LIFECYCLE_LEGACY_EVENT_PROJECTION = "legacy-event-projection";
export const LIFECYCLE_OBSERVATION_MODES = [
  LIFECYCLE_LEGACY_EVENT_PROJECTION,
  LIFECYCLE_V1,
] as const;
export const LIFECYCLE_OBSERVATION_SPAN_NAMES: Record<string, string> = {
  run: "agent.run",
  policy: "policy.evaluate",
  modelAction: "model.generate",
  modelAttempt: "model.attempt",
  toolAction: "tool.invoke",
  toolAttempt: "tool.attempt",
};
export const LIFECYCLE_OBSERVATION_METRICS = [
  "praxo.execution.runs",
  "praxo.execution.run.duration",
  "praxo.execution.attempts",
] as const;
export const LIFECYCLE_PRIVACY_EXCLUDED = [
  "scopeRef",
  "tenantId",
  "grant",
  "approvalToken",
  "prompt",
  "arguments",
  "output",
  "result",
  "credentials",
  "providerBody",
  "errorMessage",
] as const;

export interface LifecycleError {
  code: string;
  category: string;
  operation: string;
}

export interface LifecycleEvent {
  kind: LifecycleKind | string;
  phase: LifecyclePhase | string;
  runId?: string;
  rootRunId?: string;
  parentRunId?: string;
  actionId?: string;
  attemptId?: string;
  sessionId?: string;
  at?: string;
  outcome?: LifecycleOutcome | string;
  error?: LifecycleError;
}

export interface LifecycleObserver {
  observeLifecycle(event: LifecycleEvent): void | Promise<void>;
}

export type LifecycleObserverFunc = (event: LifecycleEvent) => void | Promise<void>;

export interface TraceContext {
  traceId: string;
  spanId: string;
  flags?: string;
  tracestate?: string;
  sampled?: boolean;
}

const traceStorage = new AsyncLocalStorage<TraceContext | undefined>();

export function currentTraceContext(): TraceContext | undefined {
  return traceStorage.getStore();
}

export function runWithTraceContext<T>(
  context: TraceContext | undefined,
  callback: () => T
): T {
  return traceStorage.run(context, callback);
}
