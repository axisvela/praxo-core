import { HttpError } from "../../../lib/errors";
import { errorResponse, json, readJson, storeFromEnv } from "../../../lib/http";
import { requireIdentity } from "../../../lib/identity";
import { runAssistant } from "../../../lib/service";
import type { CartItem } from "../../../lib/types";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function POST(request: Request): Promise<Response> {
  try {
    const identity = requireIdentity(request);
    const body = await readJson(request);
    const prompt = typeof body.prompt === "string" ? body.prompt.trim() : "";
    const customerEmail =
      typeof body.customerEmail === "string" ? body.customerEmail.trim() : "";
    if (!prompt || prompt.length > 2000) {
      throw new HttpError(400, "INVALID_PROMPT", "prompt must be 1-2000 characters");
    }
    if (!customerEmail) {
      throw new HttpError(400, "INVALID_CUSTOMER_EMAIL", "customerEmail is required");
    }
    if (!Array.isArray(body.items) || body.items.length === 0) {
      throw new HttpError(400, "ITEMS_REQUIRED", "at least one cart item is required");
    }
    const result = await runAssistant({
      identity,
      prompt,
      customerEmail,
      items: body.items as CartItem[],
      store: storeFromEnv(),
      idempotencyKey: request.headers.get("idempotency-key") ?? undefined,
    });
    return json(result);
  } catch (error) {
    return errorResponse(error);
  }
}
