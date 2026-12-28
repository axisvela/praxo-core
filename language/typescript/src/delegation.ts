import { PraxoError } from "./errors";
import { TaskLifecycle } from "./internal/tasklifecycle";

export type SubagentMode = "isolated" | "fork";
export type SubagentStatus =
  | "queued"
  | "running"
  | "completed"
  | "failed"
  | "canceled";

export interface SubagentRequest {
  parentSessionId: string;
  agentId: string;
  prompt: string;
  context?: Record<string, unknown>;
  mode?: SubagentMode;
  history?: unknown[];
}

export interface SubagentResult {
  taskId?: string;
  agentId?: string;
  output: string;
  usage?: unknown;
}

export interface SubagentRunner {
  run(request: SubagentRequest): Promise<SubagentResult>;
}

export interface ControllableRunner extends SubagentRunner {
  update(taskId: string, prompt: string): Promise<void>;
}

export interface SubagentTask {
  id: string;
  parentSessionId: string;
  agentId: string;
  mode: SubagentMode;
  status: SubagentStatus;
  output: string;
  error: string;
  createdAt: string;
  updatedAt: string;
}

export class SubagentUpdateUnsupported extends PraxoError {
  constructor() {
    super("agent: subagent update unsupported", "AGENT_SUBAGENT_UPDATE_UNSUPPORTED");
    this.name = "SubagentUpdateUnsupported";
  }
}

interface TaskState {
  task: SubagentTask;
  lifecycle: TaskLifecycle;
}

export class SubagentManager {
  private readonly state = new Map<string, TaskState>();
  private sequence = 0;

  constructor(private readonly runner: SubagentRunner) {}

  async launch(request: SubagentRequest): Promise<SubagentTask> {
    if (!this.runner) throw new Error("agent: subagent runner is required");
    if (!request.parentSessionId || !request.agentId) {
      throw new Error(
        "agent: subagent parent session and agent id are required"
      );
    }
    const id = `subagent-${++this.sequence}`;
    const now = new Date().toISOString();
    const task: SubagentTask = {
      id,
      parentSessionId: request.parentSessionId,
      agentId: request.agentId,
      mode: request.mode ?? "isolated",
      status: "queued",
      output: "",
      error: "",
      createdAt: now,
      updatedAt: now,
    };
    const lifecycle = new TaskLifecycle((status, output, error) => {
      Object.assign(task, { status, output, error, updatedAt: new Date().toISOString() });
    });
    this.state.set(id, { task, lifecycle });
    void this.execute(id, request);
    return { ...task };
  }

  check(taskId: string): SubagentTask | undefined {
    const state = this.state.get(taskId);
    return state ? { ...state.task } : undefined;
  }

  async wait(taskId: string, timeoutMs?: number): Promise<SubagentTask> {
    const state = this.state.get(taskId);
    if (!state) {
      throw new Error(`agent: unknown subagent task "${taskId}"`);
    }
    if (!state.lifecycle.terminal) {
      if (timeoutMs === undefined) {
        await state.lifecycle.done;
      } else {
        await withTimeout(state.lifecycle.done, timeoutMs);
      }
    }
    return { ...state.task };
  }

  async update(taskId: string, prompt: string): Promise<void> {
    if (!isControllable(this.runner)) {
      throw new SubagentUpdateUnsupported();
    }
    const state = this.state.get(taskId);
    if (!state) {
      throw new Error(`agent: unknown subagent task "${taskId}"`);
    }
    if (state.lifecycle.status !== "running" || state.lifecycle.cancelRequested) {
      throw new Error(`agent: subagent task "${taskId}" is not running`);
    }
    await this.runner.update(taskId, prompt);
  }

  async cancel(taskId: string): Promise<void> {
    const state = this.state.get(taskId);
    if (!state) {
      throw new Error(`agent: unknown subagent task "${taskId}"`);
    }
    state.lifecycle.requestCancel();
  }

  private async execute(
    taskId: string,
    request: SubagentRequest
  ): Promise<void> {
    await new Promise<void>((resolve) => setImmediate(resolve));
    const initial = this.state.get(taskId);
    if (!initial || !initial.lifecycle.start()) return;
    try {
      const result = await this.runner.run(request);
      initial.lifecycle.complete(result.output);
    } catch (error) {
      initial.lifecycle.fail(String(error));
    }
  }
}

function isControllable(runner: SubagentRunner): runner is ControllableRunner {
  return typeof (runner as ControllableRunner).update === "function";
}

async function withTimeout(
  promise: Promise<void>,
  timeoutMs: number
): Promise<void> {
  let timer: NodeJS.Timeout | undefined;
  const timeout = new Promise<void>((_, reject) => {
    timer = setTimeout(
      () => reject(new Error("agent: subagent wait timed out")),
      timeoutMs
    );
  });
  try {
    await Promise.race([promise, timeout]);
  } finally {
    if (timer) clearTimeout(timer);
  }
}
