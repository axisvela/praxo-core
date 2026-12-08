import { randomUUID } from "node:crypto";
import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import path from "node:path";

import { quoteItems, totalOf } from "./catalog";
import { HttpError } from "./errors";
import type { Audit, CartItem, Draft, Identity, StoreData } from "./types";

export interface CreateDraftInput {
  customerEmail: string;
  items: CartItem[];
  idempotencyKey?: string;
}

export interface ReviewDraftInput {
  draftId: string;
  decision: "approve" | "reject";
  note?: string;
  idempotencyKey?: string;
}

export interface DraftResult {
  draft: Draft;
  replayed: boolean;
}

function emptyStore(): StoreData {
  return { drafts: [], audits: [], createKeys: {}, reviewKeys: {} };
}

export class FileStore {
  readonly root: string;
  private readonly file: string;
  private queue: Promise<unknown> = Promise.resolve();

  constructor(root: string) {
    this.root = root;
    this.file = path.join(root, "store.json");
  }

  private exclusive<T>(operation: () => Promise<T>): Promise<T> {
    const run = this.queue.then(operation, operation);
    this.queue = run.then(
      () => undefined,
      () => undefined
    );
    return run;
  }

  private async load(): Promise<StoreData> {
    try {
      const text = await readFile(this.file, "utf8");
      const parsed = JSON.parse(text) as Partial<StoreData>;
      return {
        drafts: parsed.drafts ?? [],
        audits: parsed.audits ?? [],
        createKeys: parsed.createKeys ?? {},
        reviewKeys: parsed.reviewKeys ?? {},
      };
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") {
        return emptyStore();
      }
      if (error instanceof SyntaxError) {
        throw new HttpError(500, "STORE_CORRUPT", "draft store is not valid JSON");
      }
      throw error;
    }
  }

  private async save(data: StoreData): Promise<void> {
    await mkdir(this.root, { recursive: true });
    const temp = `${this.file}.${randomUUID()}.tmp`;
    await writeFile(temp, `${JSON.stringify(data, null, 2)}\n`, "utf8");
    await rename(temp, this.file);
  }

  private keyOf(value?: string): string | undefined {
    if (value === undefined) return undefined;
    const key = value.trim();
    if (!key) return undefined;
    if (key.length > 120) {
      throw new HttpError(
        400,
        "INVALID_IDEMPOTENCY_KEY",
        "idempotency key must be at most 120 characters"
      );
    }
    return key;
  }

  async listDrafts(tenant: string): Promise<Draft[]> {
    return this.exclusive(async () => {
      const data = await this.load();
      return data.drafts
        .filter((draft) => draft.tenant === tenant)
        .sort((left, right) => right.createdAt.localeCompare(left.createdAt));
    });
  }

  async listAudits(tenant: string, draftId?: string): Promise<Audit[]> {
    return this.exclusive(async () => {
      const data = await this.load();
      return data.audits.filter(
        (audit) =>
          audit.tenant === tenant && (draftId === undefined || audit.draftId === draftId)
      );
    });
  }

  async getDraft(tenant: string, draftId: string): Promise<Draft> {
    return this.exclusive(async () => {
      const data = await this.load();
      const draft = data.drafts.find(
        (candidate) => candidate.tenant === tenant && candidate.id === draftId
      );
      if (!draft) {
        throw new HttpError(404, "DRAFT_NOT_FOUND", "draft not found");
      }
      return draft;
    });
  }

  async createDraft(identity: Identity, input: CreateDraftInput): Promise<DraftResult> {
    const email = input.customerEmail.trim();
    if (!email || email.length > 200 || !email.includes("@")) {
      throw new HttpError(400, "INVALID_CUSTOMER_EMAIL", "valid customer email required");
    }
    const items = quoteItems(identity.tenant, input.items);
    const totalCents = totalOf(items);
    const key = this.keyOf(input.idempotencyKey);
    return this.exclusive(async () => {
      const data = await this.load();
      if (key) {
        const existingId = data.createKeys[`${identity.tenant}:${key}`];
        const existing = data.drafts.find(
          (draft) => draft.tenant === identity.tenant && draft.id === existingId
        );
        if (existing) {
          return { draft: existing, replayed: true };
        }
      }
      const at = new Date().toISOString();
      const draft: Draft = {
        id: `draft-${randomUUID()}`,
        tenant: identity.tenant,
        customerEmail: email,
        items,
        totalCents,
        status: "pending",
        reviewOnly: true,
        createdBy: identity.userId,
        createdAt: at,
      };
      data.drafts.push(draft);
      data.audits.push({
        id: `audit-${randomUUID()}`,
        tenant: identity.tenant,
        draftId: draft.id,
        action: "created",
        actor: identity.userId,
        at,
      });
      if (key) {
        data.createKeys[`${identity.tenant}:${key}`] = draft.id;
      }
      await this.save(data);
      return { draft, replayed: false };
    });
  }

  async reviewDraft(identity: Identity, input: ReviewDraftInput): Promise<DraftResult> {
    if (identity.role !== "reviewer") {
      throw new HttpError(403, "REVIEWER_REQUIRED", "reviewer role required");
    }
    if (input.decision !== "approve" && input.decision !== "reject") {
      throw new HttpError(400, "INVALID_DECISION", "decision must be approve or reject");
    }
    const note = input.note?.trim();
    if (note && note.length > 500) {
      throw new HttpError(400, "REVIEW_NOTE_TOO_LONG", "review note must be at most 500 characters");
    }
    const key = this.keyOf(input.idempotencyKey);
    const status = input.decision === "approve" ? "approved" : "rejected";
    return this.exclusive(async () => {
      const data = await this.load();
      const draft = data.drafts.find(
        (candidate) =>
          candidate.tenant === identity.tenant && candidate.id === input.draftId
      );
      if (!draft) {
        throw new HttpError(404, "DRAFT_NOT_FOUND", "draft not found");
      }
      if (key) {
        const existing = data.reviewKeys[`${identity.tenant}:${key}`];
        if (existing) {
          if (existing.draftId === draft.id && existing.decision === status) {
            return { draft, replayed: true };
          }
          throw new HttpError(
            409,
            "IDEMPOTENCY_CONFLICT",
            "idempotency key was used for a different decision"
          );
        }
      }
      if (draft.createdBy === identity.userId) {
        throw new HttpError(403, "SELF_REVIEW_DENIED", "the creator cannot review this draft");
      }
      if (draft.status !== "pending") {
        throw new HttpError(409, "DRAFT_NOT_PENDING", "draft is no longer pending");
      }
      const at = new Date().toISOString();
      draft.status = status;
      draft.reviewedBy = identity.userId;
      draft.reviewedAt = at;
      if (note) {
        draft.reviewNote = note;
      }
      data.audits.push({
        id: `audit-${randomUUID()}`,
        tenant: identity.tenant,
        draftId: draft.id,
        action: status,
        actor: identity.userId,
        at,
        ...(note ? { note } : {}),
      });
      if (key) {
        data.reviewKeys[`${identity.tenant}:${key}`] = {
          draftId: draft.id,
          decision: status,
        };
      }
      await this.save(data);
      return { draft, replayed: false };
    });
  }
}
