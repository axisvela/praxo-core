import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { afterEach, beforeEach, test } from "node:test";

import { POST as assistantPOST } from "../app/api/assistant/route";
import { GET as draftsGET } from "../app/api/drafts/route";
import { GET as healthGET } from "../app/api/health/route";
import { GET as productsGET } from "../app/api/products/route";
import { POST as reviewPOST } from "../app/api/review/route";

const ANALYST = "analyst-token";
const REVIEWER = "reviewer-token";
const OTHER = "other-token";
const items = [{ productId: "lamp-100", quantity: 2 }];

interface AssistantBody {
  draft: { id: string; status: string; totalCents: number };
  effects: { checkout: number };
  replayed: boolean;
}

interface ReviewBody {
  draft: { id: string; status: string };
  replayed: boolean;
}

interface ErrorBody {
  error: string;
}

let dataDir = "";

beforeEach(async () => {
  dataDir = await mkdtemp(path.join(tmpdir(), "praxo-storefront-http-"));
  process.env.STOREFRONT_DATA_DIR = dataDir;
  process.env.STOREFRONT_ANALYST_TOKEN = ANALYST;
  process.env.STOREFRONT_REVIEWER_TOKEN = REVIEWER;
  process.env.STOREFRONT_OTHER_TOKEN = OTHER;
});

afterEach(async () => {
  delete process.env.STOREFRONT_DATA_DIR;
  delete process.env.STOREFRONT_ANALYST_TOKEN;
  delete process.env.STOREFRONT_REVIEWER_TOKEN;
  delete process.env.STOREFRONT_OTHER_TOKEN;
  await rm(dataDir, { recursive: true, force: true });
});

function request(
  pathname: string,
  token?: string,
  body?: Record<string, unknown>,
  idempotencyKey?: string
): Request {
  const headers: Record<string, string> = {};
  if (token) headers.authorization = `Bearer ${token}`;
  if (body) headers["content-type"] = "application/json";
  if (idempotencyKey) headers["idempotency-key"] = idempotencyKey;
  return new Request(`http://localhost${pathname}`, {
    method: body ? "POST" : "GET",
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
}

function assistantBody(): Record<string, unknown> {
  return {
    prompt: "I need a desk lamp",
    customerEmail: "buyer@example.com",
    items,
  };
}

test("assistant rejects a missing bearer token", async () => {
  const response = await assistantPOST(
    request("/api/assistant", undefined, assistantBody())
  );
  assert.equal(response.status, 401);
  assert.equal(((await response.json()) as ErrorBody).error, "UNAUTHORIZED");
});

test("assistant creates a review-only draft over HTTP", async () => {
  const response = await assistantPOST(
    request("/api/assistant", ANALYST, assistantBody())
  );
  assert.equal(response.status, 200);
  const body = (await response.json()) as AssistantBody;
  assert.equal(body.draft.status, "pending");
  assert.equal(body.draft.totalCents, 8400);
  assert.equal(body.effects.checkout, 0);
  assert.equal(body.replayed, false);
});

test("reviewer approves a pending draft over HTTP", async () => {
  const created = (await (
    await assistantPOST(request("/api/assistant", ANALYST, assistantBody()))
  ).json()) as AssistantBody;
  const response = await reviewPOST(
    request("/api/review", REVIEWER, {
      draftId: created.draft.id,
      decision: "approve",
    })
  );
  assert.equal(response.status, 200);
  const body = (await response.json()) as ReviewBody;
  assert.equal(body.draft.status, "approved");
  assert.equal(body.replayed, false);
});

test("cross-tenant products are denied before persistence", async () => {
  const response = await assistantPOST(
    request("/api/assistant", ANALYST, {
      ...assistantBody(),
      items: [{ productId: "mug-900", quantity: 1 }],
    })
  );
  assert.equal(response.status, 403);
  assert.equal(((await response.json()) as ErrorBody).error, "TENANT_MISMATCH");
  const drafts = (await (await draftsGET(request("/api/drafts", ANALYST))).json()) as {
    drafts: unknown[];
  };
  assert.equal(drafts.drafts.length, 0);
});

test("assistant idempotency key replays the same draft", async () => {
  const first = (await (
    await assistantPOST(
      request("/api/assistant", ANALYST, assistantBody(), "create-http")
    )
  ).json()) as AssistantBody;
  const second = (await (
    await assistantPOST(
      request("/api/assistant", ANALYST, assistantBody(), "create-http")
    )
  ).json()) as AssistantBody;
  assert.equal(second.replayed, true);
  assert.equal(second.draft.id, first.draft.id);
  const drafts = (await (await draftsGET(request("/api/drafts", ANALYST))).json()) as {
    drafts: unknown[];
  };
  assert.equal(drafts.drafts.length, 1);
});

test("products are tenant scoped", async () => {
  const acme = (await (
    await productsGET(request("/api/products", ANALYST))
  ).json()) as { products: unknown[] };
  const other = (await (
    await productsGET(request("/api/products", OTHER))
  ).json()) as { products: unknown[] };
  assert.equal(acme.products.length, 3);
  assert.equal(other.products.length, 1);
});

test("invalid review decisions and self-review fail closed", async () => {
  const created = (await (
    await assistantPOST(request("/api/assistant", REVIEWER, assistantBody()))
  ).json()) as AssistantBody;
  const invalid = await reviewPOST(
    request("/api/review", REVIEWER, {
      draftId: created.draft.id,
      decision: "maybe",
    })
  );
  assert.equal(invalid.status, 400);
  const selfReview = await reviewPOST(
    request("/api/review", REVIEWER, {
      draftId: created.draft.id,
      decision: "approve",
    })
  );
  assert.equal(selfReview.status, 403);
  assert.equal(((await selfReview.json()) as ErrorBody).error, "SELF_REVIEW_DENIED");
});

test("health endpoint responds without authentication", async () => {
  const response = await healthGET();
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { ok: true });
});
