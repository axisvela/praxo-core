import { AsyncLocalStorage } from "node:async_hooks";

import {
  AbortError,
  ApprovalDeniedError,
  DeadlineExceededError,
  PolicyDeniedError,
} from "../errors";
import { classifyError } from "../classify";
import {
  LIFECYCLE_END,
  LIFECYCLE_MODEL_ACTION,
  LIFECYCLE_MODEL_ATTEMPT,
  LIFECYCLE_OUTCOME_CANCELLED,
  LIFECYCLE_OUTCOME_COMPLETED,
  LIFECYCLE_OUTCOME_FAILED,
  LIFECYCLE_OUTCOME_POLICY_DENIED,
  LIFECYCLE_OUTCOME_TIMEOUT,
  LIFECYCLE_POLICY,
  LIFECYCLE_RUN,
  LIFECYCLE_START,
  LIFECYCLE_TOOL_ACTION,
  LIFECYCLE_TOOL_ATTEMPT,
  LifecycleError,
  LifecycleEvent,
  LifecycleObserver,
} from "../lifecycle";

export interface LifecycleScope {
  runId: string;
  rootRunId: string;
  parentRunId: string;
  sessionId: string;
  attemptSequence: { value: number };
}

export interface LifecycleIds {
  actionId: string;
  attemptId: string;
}

interface LifecycleState {
  scope?: LifecycleScope;
  ids: LifecycleIds;
}

const storage = new AsyncLocalStorage<LifecycleState>();

export function createLifecycleScope(
  runId: string,
  rootRunId: string,
  parentRunId: string,
  sessionId: string
): LifecycleScope {
  return {
    runId,
    rootRunId,
    parentRunId,
    sessionId,
    attemptSequence: { value: 0 },
  };
}

export function runWithLifecycleScope<T>(
  scope: LifecycleScope,
  callback: () => T
): T {
  return storage.run(
    { scope, ids: { actionId: "", attemptId: "" } },
    callback
  );
}

export function withLifecycleIds<T>(
  ids: LifecycleIds,
  callback: () => T
): T {
  const current = storage.getStore();
  return storage.run(
    { scope: current?.scope, ids },
    callback
  );
}

function currentIds(): LifecycleIds {
  return storage.getStore()?.ids ?? { actionId: "", attemptId: "" };
}

function operation(kind: string): string {
  if (kind === LIFECYCLE_POLICY) return "policy.authorize";
  if (kind === LIFECYCLE_MODEL_ACTION || kind === LIFECYCLE_MODEL_ATTEMPT) {
    return "model.generate";
  }
  if (kind === LIFECYCLE_TOOL_ACTION || kind === LIFECYCLE_TOOL_ATTEMPT) {
    return "tool.invoke";
  }
  return "run.execute";
}

function outcome(error: unknown): string {
  if (error === undefined || error === null) {
    return LIFECYCLE_OUTCOME_COMPLETED;
  }
  if (error instanceof PolicyDeniedError || error instanceof ApprovalDeniedError) {
    return LIFECYCLE_OUTCOME_POLICY_DENIED;
  }
  if (error instanceof DeadlineExceededError) {
    return LIFECYCLE_OUTCOME_TIMEOUT;
  }
  if (error instanceof AbortError) {
    return LIFECYCLE_OUTCOME_CANCELLED;
  }
  if (
    error instanceof Error &&
    (error.name === "AbortError" || error.name === "TimeoutError")
  ) {
    return error.name === "TimeoutError"
      ? LIFECYCLE_OUTCOME_TIMEOUT
      : LIFECYCLE_OUTCOME_CANCELLED;
  }
  return LIFECYCLE_OUTCOME_FAILED;
}

export async function observeLifecycle(
  observer: LifecycleObserver | undefined,
  kind: string,
  phase: string,
  error?: unknown
): Promise<void> {
  if (!observer) return;
  const state = storage.getStore();
  const scope = state?.scope;
  const ids = state?.ids ?? { actionId: "", attemptId: "" };
  const event: LifecycleEvent = {
    kind,
    phase,
    runId: scope?.runId ?? "",
    rootRunId: scope?.rootRunId ?? "",
    parentRunId: scope?.parentRunId ?? "",
    sessionId: scope?.sessionId ?? "",
    actionId: ids.actionId,
    attemptId: ids.attemptId,
    at: new Date().toISOString(),
  };
  if (error !== undefined && error !== null) {
    const errorClass = classifyError(error, operation(kind));
    event.outcome = outcome(error);
    event.error = {
      code: errorClass.code,
      category: errorClass.category,
      operation: errorClass.operation,
    } satisfies LifecycleError;
  } else if (phase === LIFECYCLE_END) {
    event.outcome = "completed";
  }
  try {
    await observer.observeLifecycle(event);
  } catch {
    return;
  }
}

export async function withLifecycleAction<T>(
  observer: LifecycleObserver | undefined,
  kind: string,
  actionId: string,
  callback: () => Promise<T> | T
): Promise<T> {
  if (!observer) return callback();
  return withLifecycleIds({ actionId, attemptId: "" }, async () => {
    await observeLifecycle(observer, kind, LIFECYCLE_START);
    let error: unknown;
    try {
      const result = await callback();
      await observeLifecycle(observer, kind, LIFECYCLE_END);
      return result;
    } catch (caught) {
      error = caught;
      throw caught;
    } finally {
      if (error !== undefined) {
        await observeLifecycle(observer, kind, LIFECYCLE_END, error);
      }
    }
  });
}

export async function withLifecycleAttempt<T>(
  observer: LifecycleObserver | undefined,
  kind: string,
  attemptKind: string,
  callback: () => Promise<T> | T
): Promise<T> {
  if (!observer) return callback();
  const state = storage.getStore();
  const scope = state?.scope;
  const ids = currentIds();
  let attemptId = ids.attemptId;
  if (scope && ids.actionId) {
    scope.attemptSequence.value += 1;
    attemptId = `${ids.actionId}:${attemptKind}:${scope.attemptSequence.value}`;
  }
  return withLifecycleIds(
    { actionId: ids.actionId, attemptId },
    async () => {
      await observeLifecycle(observer, kind, LIFECYCLE_START);
      let error: unknown;
      try {
        const result = await callback();
        await observeLifecycle(observer, kind, LIFECYCLE_END);
        return result;
      } catch (caught) {
        error = caught;
        throw caught;
      } finally {
        if (error !== undefined) {
          await observeLifecycle(observer, kind, LIFECYCLE_END, error);
        }
      }
    }
  );
}

export async function withLifecycleActionId<T>(
  actionId: string,
  callback: () => Promise<T>
): Promise<T> {
  return withLifecycleIds({ actionId, attemptId: "" }, callback);
}
