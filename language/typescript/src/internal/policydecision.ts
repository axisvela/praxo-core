import { PolicyError } from "../errors";
import type { Decision } from "../policy";

export function validateDecision(value: unknown): Decision {
  if (value === null || typeof value !== "object" ||
      Array.isArray(value) || value instanceof Error) {
    throw new PolicyError("policy: invalid authorization decision");
  }
  const { allowed, reason } = value as Partial<Decision>;
  if (typeof allowed !== "boolean" ||
      (reason !== undefined && typeof reason !== "string")) {
    throw new PolicyError("policy: invalid authorization decision");
  }
  return { allowed, reason };
}
