import { HttpError } from "./errors";
import type { Identity } from "./types";

export type TokenMap = Record<string, Identity>;

export function tokensFromEnv(
  env: Record<string, string | undefined> = process.env
): TokenMap {
  const definitions: Array<[string, Identity]> = [
    [
      "STOREFRONT_ANALYST_TOKEN",
      { userId: "analyst-1", tenant: "acme", role: "analyst" },
    ],
    [
      "STOREFRONT_REVIEWER_TOKEN",
      { userId: "reviewer-1", tenant: "acme", role: "reviewer" },
    ],
    [
      "STOREFRONT_OTHER_TOKEN",
      { userId: "other-1", tenant: "other", role: "reviewer" },
    ],
  ];
  const tokens: TokenMap = {};
  for (const [name, identity] of definitions) {
    const value = env[name];
    if (value) {
      tokens[value] = identity;
    }
  }
  return tokens;
}

export function requireIdentity(
  request: Request,
  tokens: TokenMap = tokensFromEnv()
): Identity {
  const header = request.headers.get("authorization") ?? "";
  if (!header.startsWith("Bearer ")) {
    throw new HttpError(401, "UNAUTHORIZED", "bearer token required");
  }
  const identity = tokens[header.slice("Bearer ".length)];
  if (!identity) {
    throw new HttpError(401, "UNAUTHORIZED", "unknown bearer token");
  }
  return identity;
}
