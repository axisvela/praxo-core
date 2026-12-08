import { PolicyDeniedError } from "@axisvela/praxo-core";
import path from "node:path";

import { HttpError } from "./errors";
import { FileStore } from "./store";

export function json(data: unknown, status = 200): Response {
  return Response.json(data, { status });
}

export function storeFromEnv(): FileStore {
  return new FileStore(
    process.env.STOREFRONT_DATA_DIR ?? path.join(process.cwd(), "data")
  );
}

export async function readJson(
  request: Request
): Promise<Record<string, unknown>> {
  try {
    const body = await request.json();
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      throw new HttpError(400, "INVALID_BODY", "JSON object body required");
    }
    return body as Record<string, unknown>;
  } catch (error) {
    if (error instanceof HttpError) throw error;
    throw new HttpError(400, "INVALID_JSON", "request body is not valid JSON");
  }
}

export function errorResponse(error: unknown): Response {
  if (error instanceof HttpError) {
    return json({ error: error.code, message: error.message }, error.status);
  }
  if (error instanceof PolicyDeniedError) {
    return json({ error: error.code, message: error.message }, 403);
  }
  return json({ error: "INTERNAL", message: "request failed" }, 500);
}
