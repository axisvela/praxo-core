import { Node, DelegationError, parseLaunch } from "./contract04-delegation";
import { Hook } from "./policy";
import { bounded } from "./contract04-resources";
import { TaskLifecycle } from "./internal/tasklifecycle";

export interface Handle { readonly id: string; }
export interface DelegationTask {
  id: string;
  parentId: string;
  status: "queued" | "running" | "completed" | "failed" | "canceled";
  output: string;
  error: string;
}

interface Entry {
  node: Node;
  handle: Handle;
  prompt: string;
  task: DelegationTask;
  lifecycle: TaskLifecycle;
}

export class DelegationManager {
  readonly #entries = new Map<Handle, Entry>();
  readonly #queue: Entry[] = [];
  readonly #root: Handle;
  #active = 0;
  #sequence = 0;
  #closed = false;
  constructor(private readonly node: Node, private readonly workers = 4, private readonly capacity = 64) {
    if (!(node instanceof Node) || node.cancelled || !Number.isInteger(workers) || workers < 1 ||
        workers > 1024 || !Number.isInteger(capacity) || capacity < 1 || capacity > 65536) {
      throw new DelegationError("input-denied");
    }
    this.#root = Object.freeze({ id: "root" });
  }

  get root(): Handle { return this.#root; }

  launchJSON(parent: Handle, data: string | Uint8Array): Handle {
    const request = parseLaunch(data);
    return this.launch(parent, request.prompt, request.tools);
  }

  launch(parent: Handle, prompt: string, tools: readonly string[], additional?: Hook): Handle {
    const owner = parent === this.#root ? this.node : this.#entries.get(parent)?.node;
    if (!owner) throw new DelegationError("parent-denied");
    if (this.#closed) throw new DelegationError("cancelled");
    if (typeof prompt !== "string") throw new DelegationError("input-denied");
    if (this.#queue.length >= this.capacity) throw new DelegationError("queue-full");
    const node = owner.child(tools, additional);
    const handle: Handle = Object.freeze({ id: `child-${++this.#sequence}` });
    const task: DelegationTask = {
      id: handle.id, parentId: parent.id, status: "queued", output: "", error: "",
    };
    const entry: Entry = {
      node, handle, prompt, task,
      lifecycle: new TaskLifecycle((status, output, error) => {
        Object.assign(task, { status, output, error });
      }),
    };
    this.#entries.set(handle, entry);
    this.#queue.push(entry);
    queueMicrotask(() => this.pump());
    return handle;
  }

  private pump(): void {
    while (this.#active < this.workers && this.#queue.length) {
      const entry = this.#queue.shift()!;
      if (entry.node.cancelled) entry.lifecycle.requestCancel();
      if (!entry.lifecycle.start()) continue;
      this.#active++;
      entry.node.run({ id: entry.handle.id, messages: [] }, entry.prompt).then(result => {
        if (entry.node.cancelled) entry.lifecycle.requestCancel();
        entry.lifecycle.complete(result.output);
      }, () => {
        if (entry.node.cancelled) entry.lifecycle.requestCancel();
        entry.lifecycle.fail("delegation execution failed");
      }).finally(() => {
        this.#active--;
        this.pump();
      });
    }
  }

  private entry(handle: Handle): Entry {
    const entry = this.#entries.get(handle);
    if (!entry) throw new DelegationError("parent-denied");
    return entry;
  }

  async wait(handle: Handle, timeoutMs = 10000): Promise<DelegationTask> {
    if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) throw new DelegationError("input-denied");
    const entry = this.entry(handle);
    await bounded(entry.lifecycle.done, timeoutMs);
    return { ...entry.task };
  }

  cancel(handle: Handle): void {
    if (handle === this.#root) this.node.cancel();
    else this.entry(handle).node.cancel();
    for (const entry of this.#entries.values()) {
      if (entry.node.cancelled) entry.lifecycle.requestCancel();
    }
    for (let index = this.#queue.length - 1; index >= 0; index--) {
      if (this.#queue[index].lifecycle.terminal) this.#queue.splice(index, 1);
    }
  }

  async close(timeoutMs = 5000): Promise<boolean> {
    if (!Number.isFinite(timeoutMs) || timeoutMs <= 0) throw new DelegationError("input-denied");
    this.#closed = true;
    this.cancel(this.#root);
    try {
      await bounded(Promise.all([
        ...[...this.#entries.values()].map(entry => entry.lifecycle.done), this.node.drain(),
      ]), timeoutMs);
      return true;
    } catch { return false; }
  }
}
