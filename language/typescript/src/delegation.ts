import { PraxoError } from "./errors";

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
