import { AsyncLocalStorage } from "node:async_hooks";

export const EFFECT_COMMITTED = "committed";
export const EFFECT_NO_EFFECT = "no-effect";
export const EFFECT_UNKNOWN = "unknown";
export const EFFECT_CERTAINTY_VALUES = [
  EFFECT_COMMITTED,
  EFFECT_NO_EFFECT,
  EFFECT_UNKNOWN,
] as const;
export const EXECUTION_STATE_VALUES = [
  "succeeded",
  "failed",
  "cancelled",
] as const;
export const METRIC_LABEL_FIELDS = ["code", "category", "operation"] as const;

export interface ExecutionDeadlineContext {
  deadlineAt: number;
  owned: boolean;
}

const deadlineStorage = new AsyncLocalStorage<ExecutionDeadlineContext>();

export function withDeadlineContext<T>(
  timeoutMs: number,
  callback: () => T
): T {
  const deadlineAt = Date.now() + Math.max(0, timeoutMs);
  return deadlineStorage.run({ deadlineAt, owned: true }, callback);
}

export function currentDeadline(): number | null {
  return deadlineStorage.getStore()?.deadlineAt ?? null;
}

export function remainingTimeMs(): number | null {
  const context = deadlineStorage.getStore();
  if (!context) return null;
  return Math.max(0, context.deadlineAt - Date.now());
}

export function deadlineExpired(): boolean {
  const context = deadlineStorage.getStore();
  return Boolean(context && Date.now() >= context.deadlineAt);
}

export function deadlineOwned(): boolean {
  const context = deadlineStorage.getStore();
  return Boolean(context?.owned);
}

export interface OutcomeRecord {
  runId: string;
  sessionId: string;
  state: ExecutionState;
  reason: string;
  effectCertainty: EffectCertainty;
  retryAuthorized: boolean;
}

export interface OutcomeLedger {
  recordOutcome(record: OutcomeRecord): void | Promise<void>;
}

export class MemoryOutcomeLedger implements OutcomeLedger {
  private readonly recordsById = new Map<string, OutcomeRecord>();
  private readonly order: string[] = [];

  recordOutcome(record: OutcomeRecord): void {
    validateOutcomeRecord(record);
    if (!this.recordsById.has(record.runId)) this.order.push(record.runId);
    this.recordsById.set(record.runId, { ...record });
  }

  loadOutcome(runId: string): OutcomeRecord | undefined {
    const record = this.recordsById.get(runId);
    return record ? { ...record } : undefined;
  }

  allRecords(): OutcomeRecord[] {
    return this.order
      .map((runId) => this.recordsById.get(runId))
      .filter((record): record is OutcomeRecord => Boolean(record))
      .map((record) => ({ ...record }));
  }
}

function validateOutcomeRecord(record: OutcomeRecord): void {
  if (!record.runId) throw new Error("execution: outcome run id required");
  if (!(EXECUTION_STATE_VALUES as readonly string[]).includes(record.state)) {
    throw new Error(`execution: invalid state: ${record.state}`);
  }
  if (!record.reason) throw new Error("execution: reason code required");
  if (!(EFFECT_CERTAINTY_VALUES as readonly string[]).includes(record.effectCertainty)) {
    throw new Error("execution: invalid effect certainty");
  }
  if (record.retryAuthorized && record.effectCertainty === EFFECT_UNKNOWN) {
    throw new Error("execution: retry requires known effect certainty");
  }
}

export type EffectCertainty = (typeof EFFECT_CERTAINTY_VALUES)[number];
export type ExecutionState = (typeof EXECUTION_STATE_VALUES)[number];

export interface EffectAssessment {
  effectCertainty: EffectCertainty;
  retryAuthorized: boolean;
}

export interface ExecutionOutcome {
  state: ExecutionState;
  reason: string;
  effectCertainty: EffectCertainty;
  retryAuthorized: boolean;
}

export function effects(options: {
  effectVerified?: boolean;
  preEffectVerified?: boolean;
  retrySafe?: boolean;
} = {}): EffectAssessment {
  const { effectVerified = false, preEffectVerified = false, retrySafe = false } = options;
  if (effectVerified && preEffectVerified) {
    throw new Error("execution: contradictory effect evidence");
  }
  const effectCertainty: EffectCertainty = effectVerified
    ? EFFECT_COMMITTED
    : preEffectVerified
      ? EFFECT_NO_EFFECT
      : EFFECT_UNKNOWN;
  return {
    effectCertainty,
    retryAuthorized: retrySafe && effectCertainty !== EFFECT_UNKNOWN,
  };
}

export function outcome(
  state: string,
  reason: string | null | undefined,
  options: {
    effectVerified?: boolean;
    preEffectVerified?: boolean;
    retrySafe?: boolean;
  } = {}
): ExecutionOutcome {
  if (!(EXECUTION_STATE_VALUES as readonly string[]).includes(state)) {
    throw new Error(`execution: invalid state: ${state}`);
  }
  if (!reason) throw new Error("execution: reason code required");
  const assessment = effects(options);
  return {
    state: state as ExecutionState,
    reason,
    effectCertainty: assessment.effectCertainty,
    retryAuthorized: assessment.retryAuthorized,
  };
}

export function metricLabels(
  labels: Record<string, unknown>
): Record<(typeof METRIC_LABEL_FIELDS)[number], string> {
  if (labels === null || typeof labels !== "object" || Array.isArray(labels)) {
    throw new Error("execution: metric labels must be an object");
  }
  for (const key of Object.keys(labels)) {
    if (!(METRIC_LABEL_FIELDS as readonly string[]).includes(key)) {
      throw new Error(`execution: unbounded metric label: ${key}`);
    }
  }
  const result = {} as Record<(typeof METRIC_LABEL_FIELDS)[number], string>;
  for (const field of METRIC_LABEL_FIELDS) {
    const value = labels[field];
    if (typeof value !== "string" || value.length === 0) {
      throw new Error(`execution: missing metric label: ${field}`);
    }
    result[field] = value;
  }
  return result;
}

export function metricLabelsFromError(error: {
  code?: string;
  category?: string;
  operation?: string;
}): Record<(typeof METRIC_LABEL_FIELDS)[number], string> {
  return metricLabels({
    code: error.code,
    category: error.category,
    operation: error.operation,
  });
}
