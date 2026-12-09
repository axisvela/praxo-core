import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const praxo = require("../../../typescript/dist/index.js");

const ticketFixture = {
  ticket_id: "ticket-100",
  tenant: "acme",
  status: "open",
  summary: "Delivery is late and the customer wants an ETA.",
};

export async function runChat({
  ticket = "ticket-100",
  mode = "review",
  fail = false,
} = {}) {
  let reads = 0;
  let drafts = 0;
  const registry = new praxo.Registry();

  registry.register(
    new praxo.FuncTool(
      "lookup_ticket",
      "Read one fixed support ticket; no mailbox or customer database access.",
      (args) => {
        reads += 1;
        if (fail) throw new Error("TICKET_STORE_UNAVAILABLE");
        if (args.ticket_id !== "ticket-100") {
          throw new Error("ticket outside scope");
        }
        return ticketFixture;
      },
    ),
  );
  registry.register(
    new praxo.FuncTool(
      "draft_reply",
      "Draft a review-only customer reply; never sends a message.",
      (args) => {
        drafts += 1;
        if (args.action !== "review_reply") {
          throw new Error("only a review reply is allowed");
        }
        return {
          reply_id: "reply-100",
          ticket_id: "ticket-100",
          action: "review_reply",
          status: "draft_only",
          review_required: true,
          messages_sent: 0,
        };
      },
    ),
  );

  const model = {
    async generate(request) {
      const toolMessages = (request.messages ?? []).filter(
        (message) => message.role === "tool",
      );
      if (mode === "send") {
        return {
          message: {
            role: "assistant",
            content: "",
            toolCalls: [
              {
                id: "send-1",
                name: "send_reply",
                arguments: { ticket_id: "ticket-100" },
              },
            ],
          },
        };
      }
      if (toolMessages.length === 0) {
        return {
          message: {
            role: "assistant",
            content: "",
            toolCalls: [
              {
                id: "ticket-1",
                name: "lookup_ticket",
                arguments: { ticket_id: ticket },
              },
            ],
          },
        };
      }
      if (toolMessages.length === 1) {
        return {
          message: {
            role: "assistant",
            content: "",
            toolCalls: [
              {
                id: "reply-1",
                name: "draft_reply",
                arguments: {
                  ticket_id: "ticket-100",
                  action: "review_reply",
                },
              },
            ],
          },
        };
      }
      const snapshot = JSON.parse(toolMessages[0].content);
      const reply = JSON.parse(toolMessages[1].content);
      return {
        message: {
          role: "assistant",
          content: JSON.stringify({
            ticket: snapshot,
            reply,
            messages_sent: 0,
          }),
        },
      };
    },
  };

  const policy = {
    authorize(action) {
      if (action.kind === "model.generate") return { allowed: true };
      if (action.kind !== "tool.invoke") {
        return { allowed: false, reason: "unsupported action" };
      }
      if (action.arguments?.ticket_id !== "ticket-100") {
        return { allowed: false, reason: "only ticket-100 is in scope" };
      }
      if (
        action.toolName === "lookup_ticket" ||
        (action.toolName === "draft_reply" &&
          action.arguments?.action === "review_reply")
      ) {
        return { allowed: true };
      }
      return { allowed: false, reason: "review-only tools" };
    },
  };

  try {
    const result = await new praxo.Agent({
      model,
      tools: registry,
      policy,
      allowedTools: ["lookup_ticket", "draft_reply"],
      maxSteps: 5,
      requirePolicy: true,
      requireToolScope: true,
      legacy: true,
    }).run(
      { id: "javascript-support-chatbot" },
      "Answer the support ticket and draft a review-only reply.",
    );
    return { output: result.output, reads, drafts, error: null };
  } catch (error) {
    return { output: null, reads, drafts, error: error.code ?? error.message };
  }
}
