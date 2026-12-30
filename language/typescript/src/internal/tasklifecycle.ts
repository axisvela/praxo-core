import type { SubagentStatus } from "../delegation";

export class TaskLifecycle {
  private phase: SubagentStatus = "queued";
  private cancellation = false;
  private finish!: () => void;
  readonly done = new Promise<void>(resolve => { this.finish = resolve; });

  constructor(
    private readonly transition: (status: SubagentStatus, output: string, error: string) => void
  ) {}

  get status(): SubagentStatus { return this.phase; }
  get cancelRequested(): boolean { return this.cancellation; }
  get terminal(): boolean {
    return this.phase === "completed" || this.phase === "failed" || this.phase === "canceled";
  }

  start(): boolean {
    if (this.phase !== "queued") return false;
    this.phase = "running";
    this.transition(this.phase, "", "");
    return true;
  }

  requestCancel(): boolean {
    if (this.terminal || this.cancellation) return false;
    this.cancellation = true;
    if (this.phase === "queued") this.commit("canceled");
    return true;
  }

  complete(output: string): void {
    this.commit(this.cancellation ? "canceled" : "completed", output);
  }

  fail(error: string): void {
    this.commit(this.cancellation ? "canceled" : "failed", "", error);
  }

  private commit(status: SubagentStatus, output = "", error = ""): void {
    if (this.terminal) return;
    this.phase = status;
    this.transition(status, status === "completed" ? output : "", status === "failed" ? error : "");
    this.finish();
  }
}
