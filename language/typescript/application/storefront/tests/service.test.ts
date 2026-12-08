import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import test from "node:test";

import {
  Agent,
  PolicyDeniedError,
  ROLE_ASSISTANT,
  type Model,
  type Response as ModelResponse,
} from "@axisvela/praxo-core";

import { HttpError } from "../lib/errors";
import { storefrontPolicy } from "../lib/policy";
import { runAssistant } from "../lib/service";
import { FileStore } from "../lib/store";
import { buildStorefrontTools, type ToolContext } from "../lib/tools";
import type { CartItem, Effects } from "../lib/types";

const analyst = { userId: "analyst-1", tenant: "acme", role: "analyst" as const };
const reviewer = { userId: "reviewer-1", tenant: "acme", role: "reviewer" as const };
const otherReviewer = { userId: "other-1", tenant: "other", role: "reviewer" as const };
const items: CartItem[] = [{ productId: "lamp-100", quantity: 2 }];

class ScriptedModel implements Model {
  private index = 0;

  constructor(private readonly responses: ModelResponse[]) {}

  async generate(): Promise<ModelResponse> {
    const response = this.responses[this.index];
    this.index += 1;
    if (!response) throw new Error("script exhausted");
    return response;
  }
}

function toolCall(name: string, args: Record<string, unknown>): ModelResponse {
  return {
    message: {
      role: ROLE_ASSISTANT,
      toolCalls: [{ id: `call-${name}`, name, arguments: args }],
    },
  };
}

async function fixture(): Promise<{
  store: FileStore;
  cleanup: () => Promise<void>;
}> {
  const directory = await mkdtemp(path.join(tmpdir(), "praxo-storefront-"));
  return {
    store: new FileStore(directory),
    cleanup: () => rm(directory, { recursive: true, force: true }),
  };
}

test("assistant creates a review-only draft with zero payment effects", async () => {
  const { store, cleanup } = await fixture();
  try {
    const result = await runAssistant({
      identity: analyst,
      prompt: "I need a desk lamp",
      customerEmail: "buyer@example.com",
      items,
      store,
    });
    assert.equal(result.draft.status, "pending");
    assert.equal(result.draft.reviewOnly, true);
    assert.equal(result.draft.totalCents, 8400);
    assert.equal(result.effects.checkout, 0);
    assert.ok(result.output.includes(result.draft.id));
    assert.ok(result.trace.some((entry) => entry.type === "tool.call"));
    assert.ok(result.trace.some((entry) => entry.type === "run.completed"));
    const audits = await store.listAudits("acme");
    assert.deepEqual(audits.map((audit) => audit.action), ["created"]);
  } finally {
    await cleanup();
  }
});

test("review approves a draft and records an audit row", async () => {
  const { store, cleanup } = await fixture();
  try {
    const created = await runAssistant({
      identity: analyst,
      prompt: "I need a desk lamp",
      customerEmail: "buyer@example.com",
      items,
      store,
    });
    const reviewed = await store.reviewDraft(reviewer, {
      draftId: created.draft.id,
      decision: "approve",
      note: "ok",
    });
    assert.equal(reviewed.replayed, false);
    assert.equal(reviewed.draft.status, "approved");
    assert.equal(reviewed.draft.reviewedBy, "reviewer-1");
    const audits = await store.listAudits("acme", created.draft.id);
    assert.deepEqual(audits.map((audit) => audit.action), ["created", "approved"]);
  } finally {
    await cleanup();
  }
});

test("checkout is policy-denied before any effect", async () => {
  const { store, cleanup } = await fixture();
  try {
    const effects: Effects = { checkout: 0 };
    const context: ToolContext = {};
    const tools = buildStorefrontTools({
      identity: analyst,
      store,
      effects,
      context,
    });
    const agent = new Agent({
      model: new ScriptedModel([toolCall("complete_checkout", { draftId: "draft-x" })]),
      tools,
      policy: storefrontPolicy(),
      allowedTools: ["complete_checkout"],
      maxSteps: 2,
    });
    await assert.rejects(
      () => agent.run({ id: "deny" }, "checkout"),
      (error: unknown) =>
        error instanceof PolicyDeniedError && error.code === "AGENT_POLICY_DENIED"
    );
    assert.equal(effects.checkout, 0);
    assert.equal((await store.listDrafts("acme")).length, 0);
  } finally {
    await cleanup();
  }
});

test("a model that never creates a draft fails closed", async () => {
  const { store, cleanup } = await fixture();
  try {
    await assert.rejects(
      () =>
        runAssistant({
          identity: analyst,
          prompt: "hello",
          customerEmail: "buyer@example.com",
          items,
          store,
          model: new ScriptedModel([
            { message: { role: ROLE_ASSISTANT, content: "no draft" } },
          ]),
        }),
      (error: unknown) => error instanceof HttpError && error.code === "DRAFT_NOT_CREATED"
    );
    assert.equal((await store.listDrafts("acme")).length, 0);
  } finally {
    await cleanup();
  }
});

test("cross-tenant products fail closed without persistence", async () => {
  const { store, cleanup } = await fixture();
  try {
    await assert.rejects(
      () =>
        runAssistant({
          identity: analyst,
          prompt: "I need a mug",
          customerEmail: "buyer@example.com",
          items: [{ productId: "mug-900", quantity: 1 }],
          store,
        }),
      (error: unknown) => error instanceof HttpError && error.code === "TENANT_MISMATCH"
    );
    assert.equal((await store.listDrafts("acme")).length, 0);
  } finally {
    await cleanup();
  }
});

test("draft creation is idempotent and persists across reopen", async () => {
  const { store, cleanup } = await fixture();
  try {
    const first = await store.createDraft(analyst, {
      customerEmail: "buyer@example.com",
      items,
      idempotencyKey: "create-1",
    });
    const second = await store.createDraft(analyst, {
      customerEmail: "buyer@example.com",
      items,
      idempotencyKey: "create-1",
    });
    assert.equal(second.replayed, true);
    assert.equal(second.draft.id, first.draft.id);
    assert.equal((await store.listDrafts("acme")).length, 1);
    assert.equal((await store.listAudits("acme")).length, 1);
    const reopened = new FileStore(store.root);
    assert.equal((await reopened.getDraft("acme", first.draft.id)).id, first.draft.id);
  } finally {
    await cleanup();
  }
});

test("review idempotency, self-review and tenant separation", async () => {
  const { store, cleanup } = await fixture();
  try {
    const created = await store.createDraft(analyst, {
      customerEmail: "buyer@example.com",
      items,
    });
    const approved = await store.reviewDraft(reviewer, {
      draftId: created.draft.id,
      decision: "approve",
      idempotencyKey: "review-1",
    });
    const replayed = await store.reviewDraft(reviewer, {
      draftId: created.draft.id,
      decision: "approve",
      idempotencyKey: "review-1",
    });
    assert.equal(approved.replayed, false);
    assert.equal(replayed.replayed, true);
    await assert.rejects(
      () =>
        store.reviewDraft(reviewer, {
          draftId: created.draft.id,
          decision: "reject",
          idempotencyKey: "review-1",
        }),
      (error: unknown) => error instanceof HttpError && error.code === "IDEMPOTENCY_CONFLICT"
    );

    const own = await store.createDraft(reviewer, {
      customerEmail: "buyer@example.com",
      items,
    });
    await assert.rejects(
      () => store.reviewDraft(reviewer, { draftId: own.draft.id, decision: "approve" }),
      (error: unknown) => error instanceof HttpError && error.code === "SELF_REVIEW_DENIED"
    );
    await assert.rejects(
      () => store.reviewDraft(otherReviewer, { draftId: own.draft.id, decision: "approve" }),
      (error: unknown) => error instanceof HttpError && error.code === "DRAFT_NOT_FOUND"
    );
  } finally {
    await cleanup();
  }
});
