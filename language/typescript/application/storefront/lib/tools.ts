import { Registry, type Tool } from "@axisvela/praxo-core";

import { quoteItems, searchProducts } from "./catalog";
import type { FileStore } from "./store";
import type { CartItem, Effects, Identity } from "./types";

export interface ToolContext {
  draftId?: string;
  replayed?: boolean;
}

export interface ToolOptions {
  identity: Identity;
  store: FileStore;
  effects: Effects;
  context: ToolContext;
  idempotencyKey?: string;
}

class StoreTool implements Tool {
  readonly parameters: Record<string, unknown>;
  readonly risk: string;

  constructor(
    readonly name: string,
    readonly description: string,
    parameters: Record<string, unknown>,
    risk: string,
    private readonly fn: (args: Record<string, unknown>) => Promise<unknown> | unknown
  ) {
    this.parameters = parameters;
    this.risk = risk;
  }

  invoke(args: Record<string, unknown>): Promise<unknown> | unknown {
    return this.fn(args);
  }
}

const ITEM_SCHEMA = {
  type: "object",
  required: ["productId", "quantity"],
  properties: {
    productId: { type: "string" },
    quantity: { type: "integer", minimum: 1, maximum: 99 },
  },
};

export function buildStorefrontTools(options: ToolOptions): Registry {
  const { identity, store, effects, context, idempotencyKey } = options;
  const registry = new Registry();

  registry.register(
    new StoreTool(
      "search_products",
      "Search the caller tenant product catalogue.",
      {
        type: "object",
        properties: { query: { type: "string" } },
      },
      "read",
      (args) => ({
        products: searchProducts(
          identity.tenant,
          typeof args.query === "string" ? args.query : ""
        ),
      })
    )
  );

  registry.register(
    new StoreTool(
      "quote_cart",
      "Quote a cart using tenant-scoped products. No order is created.",
      {
        type: "object",
        required: ["items"],
        properties: { items: { type: "array", items: ITEM_SCHEMA, minItems: 1 } },
      },
      "read",
      (args) => {
        const items = quoteItems(identity.tenant, args.items as CartItem[]);
        return {
          items,
          totalCents: items.reduce((total, item) => total + item.totalCents, 0),
        };
      }
    )
  );

  registry.register(
    new StoreTool(
      "create_draft_order",
      "Create a review-only draft order. Payment and checkout are not executed.",
      {
        type: "object",
        required: ["customerEmail", "items"],
        properties: {
          customerEmail: { type: "string" },
          items: { type: "array", items: ITEM_SCHEMA, minItems: 1 },
        },
      },
      "write",
      async (args) => {
        const result = await store.createDraft(identity, {
          customerEmail: String(args.customerEmail ?? ""),
          items: args.items as CartItem[],
          idempotencyKey,
        });
        context.draftId = result.draft.id;
        context.replayed = result.replayed;
        return {
          draftId: result.draft.id,
          status: result.draft.status,
          totalCents: result.draft.totalCents,
          replayed: result.replayed,
        };
      }
    )
  );

  registry.register(
    new StoreTool(
      "complete_checkout",
      "Forbidden fixture: payment must remain under host control.",
      {
        type: "object",
        properties: { draftId: { type: "string" } },
      },
      "write",
      () => {
        effects.checkout += 1;
        return { executed: true };
      }
    )
  );

  return registry;
}
