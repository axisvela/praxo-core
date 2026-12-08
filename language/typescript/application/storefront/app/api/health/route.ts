import { json } from "../../../lib/http";

export const runtime = "nodejs";

export async function GET(): Promise<Response> {
  return json({ ok: true });
}
