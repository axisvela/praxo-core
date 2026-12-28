import { getCorrelation } from "./internal/correlation";

export interface ExecutionCorrelation {
  runId: string;
  rootRunId: string;
  parentRunId: string;
  sessionId: string;
}

export function currentCorrelation(): ExecutionCorrelation | undefined {
  return getCorrelation();
}
