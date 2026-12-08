import { Agent, type Event, type Model } from "@axisvela/praxo-core";
import { randomUUID } from "node:crypto";

import { HttpError } from "./errors";
import { StorefrontModel } from "./model";
import { storefrontPolicy } from "./policy";
import type { FileStore } from "./store";
import { buildStorefrontTools, type ToolContext } from "./tools";
import type {
  CartItem,
  Draft,
  Effects,
  Identity,
  TraceEntry,
} from "./types";

export interface AssistantInput {
  identity: Identity;
  prompt: string;
  customerEmail: string;
  items: CartItem[];
  store: FileStore;
  idempotencyKey?: string;
  model?: Model;
}

export interface AssistantResult {
  output: string;
  draft: Draft;
  trace: TraceEntry[];
  effects: Effects;
  replayed: boolean;
}

export async function runAssistant(input: AssistantInput): Promise<AssistantResult> {
  const context: ToolContext = {};
  const effects: Effects = { checkout: 0 };
  const tools = buildStorefrontTools({
    identity: input.identity,
    store: input.store,
    effects,
    context,
    idempotencyKey: input.idempotencyKey,
  });
  const model =
    input.model ??
    new StorefrontModel({
      prompt: input.prompt,
      customerEmail: input.customerEmail,
      items: input.items,
      context,
    });
  const trace: TraceEntry[] = [];
  const agent = new Agent({
    model,
    tools,
    policy: storefrontPolicy(),
    allowedTools: [
      "search_products",
      "quote_cart",
      "create_draft_order",
      "complete_checkout",
    ],
    maxSteps: 6,
    events: {
      async emit(event: Event) {
        trace.push({ type: event.type, data: event.data });
      },
    },
  });
  const result = await agent.run(
    { id: `storefront-${randomUUID()}` },
    input.prompt
  );
  if (!context.draftId) {
    throw new HttpError(422, "DRAFT_NOT_CREATED", "agent did not create a draft");
  }
  const draft = await input.store.getDraft(input.identity.tenant, context.draftId);
  return {
    output: result.output,
    draft,
    trace,
    effects,
    replayed: Boolean(context.replayed),
  };
}
