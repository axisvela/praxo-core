import { HttpError } from "../../../lib/errors";
import { errorResponse, json, readJson, storeFromEnv } from "../../../lib/http";
import { requireIdentity } from "../../../lib/identity";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function POST(request: Request): Promise<Response> {
  try {
    const identity = requireIdentity(request);
    const body = await readJson(request);
    const draftId = typeof body.draftId === "string" ? body.draftId : "";
    const decision = body.decision;
    if (!draftId) {
      throw new HttpError(400, "DRAFT_ID_REQUIRED", "draftId is required");
    }
    if (decision !== "approve" && decision !== "reject") {
      throw new HttpError(400, "INVALID_DECISION", "decision must be approve or reject");
    }
    const note = typeof body.note === "string" ? body.note : undefined;
    const result = await storeFromEnv().reviewDraft(identity, {
      draftId,
      decision,
      note,
      idempotencyKey: request.headers.get("idempotency-key") ?? undefined,
    });
    return json(result);
  } catch (error) {
    return errorResponse(error);
  }
}
