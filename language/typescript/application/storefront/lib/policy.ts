import { FuncHook } from "@axisvela/praxo-core";

const READ_TOOLS = new Set(["search_products", "quote_cart"]);
const DRAFT_TOOLS = new Set(["create_draft_order"]);
const DENIED_TOOLS = new Set(["complete_checkout"]);

export function storefrontPolicy(): FuncHook {
  return new FuncHook((action) => {
    if (action.kind === "model.generate") {
      return { allowed: true };
    }
    if (action.kind === "tool.invoke") {
      const name = action.toolName ?? "";
      if (DENIED_TOOLS.has(name)) {
        return {
          allowed: false,
          reason: "payment and checkout are never executed by the agent",
        };
      }
      if (READ_TOOLS.has(name) || DRAFT_TOOLS.has(name)) {
        return { allowed: true };
      }
    }
    return { allowed: false, reason: "unsupported action" };
  });
}
