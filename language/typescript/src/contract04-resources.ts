import { Diagnostic, PathPart } from "./portableconfig-validation";

export function diagnostic(code: string, path: PathPart[] = [], stage: Diagnostic["stage"] = "binding"): Diagnostic {
  return { stage, code, path: [...path], message: "contract04 preparation or resource operation failed" };
}

class OperationIncomplete extends Error {}

export async function bounded<T>(pending: Promise<T>, timeoutMs: number, signal?: AbortSignal): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  let abort: (() => void) | undefined;
  try {
    return await Promise.race([
      pending,
      new Promise<never>((_resolve, reject) => {
        timer = setTimeout(() => reject(new OperationIncomplete("operation timeout")), timeoutMs);
        abort = () => reject(new OperationIncomplete("operation cancelled"));
        if (signal?.aborted) abort();
        else signal?.addEventListener("abort", abort, { once: true });
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
    if (abort !== undefined) signal?.removeEventListener("abort", abort);
  }
}

export class PartialResourceError extends Error {
  constructor(readonly resource: unknown) {
    super("partial resource acquisition failed");
  }
}

interface Entry {
  path: PathPart[];
  close: () => Promise<void>;
}

export class Resources {
  private readonly entries: Entry[] = [];
  private released?: Promise<Diagnostic[]>;
  constructor(private readonly cleanupTimeoutMs: number) {}

  acquire<T>(
    open: () => Promise<T> | T,
    close: (resource: T) => Promise<void> | void,
    path: PathPart[],
  ): Promise<T> {
    let resource: T;
    let acquired = false;
    let closing: Promise<void> | undefined;
    const pending = Promise.resolve().then(open).then(value => {
      resource = value;
      acquired = true;
      return value;
    }, error => {
      if (error instanceof PartialResourceError) {
        resource = error.resource as T;
        acquired = true;
      }
      throw error;
    });
    pending.catch(() => undefined);
    const entry: Entry = {
      path: [...path],
      close: () => {
        if (closing === undefined) {
          closing = pending.catch(() => undefined).then(async () => {
            if (acquired) await close(resource);
          });
        }
        return closing;
      },
    };
    this.entries.push(entry);
    return pending;
  }

  release(): Promise<Diagnostic[]> {
    if (this.released === undefined) {
      this.released = (async () => {
        const diagnostics: Diagnostic[] = [];
        const deadline = performance.now() + this.cleanupTimeoutMs;
        for (const entry of [...this.entries].reverse()) {
          const closing = entry.close();
          try {
            await bounded(closing, Math.max(1, deadline - performance.now()));
          } catch (error) {
            diagnostics.push(diagnostic(error instanceof OperationIncomplete
              ? "CONFIG_CLEANUP_INCOMPLETE" : "CONFIG_CLEANUP_FAILED", entry.path));
          }
        }
        return diagnostics;
      })();
    }
    return this.released.then(items => structuredClone(items));
  }
}
