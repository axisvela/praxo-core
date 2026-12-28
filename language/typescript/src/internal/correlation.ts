import { AsyncLocalStorage } from "node:async_hooks";
import type { ExecutionCorrelation } from "../correlation";

const storage = new AsyncLocalStorage<ExecutionCorrelation>();

export function runWithCorrelation<T>(
  correlation: ExecutionCorrelation,
  callback: () => T
): T {
  return storage.run(correlation, callback);
}

export function getCorrelation(): ExecutionCorrelation | undefined {
  return storage.getStore();
}
