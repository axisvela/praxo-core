import {
  ROLE_ASSISTANT,
  type Model,
  type Request,
  type Response,
} from "@axisvela/praxo-core";

import type { ToolContext } from "./tools";
import type { CartItem } from "./types";

export interface StorefrontModelInput {
  prompt: string;
  customerEmail: string;
  items: CartItem[];
  context: ToolContext;
}

function toolResponse(
  step: number,
  name: string,
  args: Record<string, unknown>
): Response {
  return {
    message: {
      role: ROLE_ASSISTANT,
      toolCalls: [{ id: `call-${step}`, name, arguments: args }],
    },
  };
}

export class StorefrontModel implements Model {
  private step = 0;

  constructor(private readonly input: StorefrontModelInput) {}

  async generate(_request: Request): Promise<Response> {
    this.step += 1;
    if (this.step === 1) {
      return toolResponse(1, "search_products", { query: this.input.prompt });
    }
    if (this.step === 2) {
      return toolResponse(2, "quote_cart", { items: this.input.items });
    }
    if (this.step === 3) {
      return toolResponse(3, "create_draft_order", {
        customerEmail: this.input.customerEmail,
        items: this.input.items,
      });
    }
    return {
      message: {
        role: ROLE_ASSISTANT,
        content: `Draft order ${this.input.context.draftId ?? "(missing)"} is pending host review. No payment was executed.`,
      },
    };
  }
}
