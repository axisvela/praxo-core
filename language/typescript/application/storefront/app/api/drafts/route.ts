import { errorResponse, json, storeFromEnv } from "../../../lib/http";
import { requireIdentity } from "../../../lib/identity";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

export async function GET(request: Request): Promise<Response> {
  try {
    const identity = requireIdentity(request);
    return json({ drafts: await storeFromEnv().listDrafts(identity.tenant) });
  } catch (error) {
    return errorResponse(error);
  }
}
