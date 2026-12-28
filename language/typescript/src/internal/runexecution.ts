import { AsyncLocalStorage } from "node:async_hooks";
import { DeadlineExceededError } from "../errors";
import { deadlineExpired, withDeadlineContext } from "../execution";

export class RunExecutionContext {
  private readonly storage = new AsyncLocalStorage<{ signal?: AbortSignal }>();

  async run<T>(
    signal: AbortSignal | undefined,
    deadlineMs: number | undefined,
    callback: () => Promise<T>
  ): Promise<T> {
    if (deadlineMs === undefined) return this.storage.run({ signal }, callback);
    if (deadlineMs <= 0) throw new DeadlineExceededError();
    const controller = new AbortController();
    const onAbort = () => controller.abort(signal?.reason);
    if (signal) {
      if (signal.aborted) controller.abort(signal.reason);
      else signal.addEventListener("abort", onAbort, { once: true });
    }
    const timer = setTimeout(
      () => controller.abort(new DeadlineExceededError()),
      Math.max(0, deadlineMs)
    );
    return this.storage.run({ signal: controller.signal }, async () => {
      try {
        return await withDeadlineContext(deadlineMs, callback);
      } catch (error) {
        if ((deadlineExpired() || this.deadlineAborted) &&
            error instanceof Error && error.name === "AbortError") {
          throw new DeadlineExceededError();
        }
        throw error;
      } finally {
        clearTimeout(timer);
        signal?.removeEventListener("abort", onAbort);
      }
    });
  }

  get signal(): AbortSignal | undefined {
    return this.storage.getStore()?.signal;
  }

  get deadlineAborted(): boolean {
    const signal = this.signal;
    return Boolean(signal?.aborted && signal.reason instanceof DeadlineExceededError);
  }
}
