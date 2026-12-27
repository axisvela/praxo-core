import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const praxo = require("../../typescript/dist/index.js");

let effects = 0;
const model = {
  async generate(request) {
    const toolResult = request.messages.find((message) => message.role === "tool");
    if (toolResult) {
      return {
        message: {
          role: "assistant",
          content: `hello from JavaScript: ${toolResult.content}`,
        },
      };
    }
    return {
      message: {
        role: "assistant",
        toolCalls: [{ id: "echo-1", name: "echo", arguments: { text: "allowed" } }],
      },
    };
  },
};

const registry = new praxo.Registry();
registry.register(
  new praxo.FuncTool("echo", "Echo arguments", (arguments_) => {
    effects += 1;
    return arguments_.text;
  }),
);

function options(allow) {
  return {
    model,
    tools: registry,
    maxSteps: 4,
    requirePolicy: true,
    requireToolScope: true,
    scope: { mode: "named", names: ["echo"] },
    policy: {
      authorize(action) {
        if (action.kind === "model.generate") return { allowed: true };
        if (action.kind === "tool.invoke" && action.toolName === "echo") {
          return { allowed: allow, reason: allow ? "sample echo" : "sample deny" };
        }
        return { allowed: false, reason: "unsupported action" };
      },
    },
  };
}

const allowed = await new praxo.Agent(options(true)).run(
  { id: "demo", messages: [] },
  "hello",
);
if (allowed.output !== 'hello from JavaScript: "allowed"' || effects !== 1) {
  throw new Error(`unexpected allowed result: ${allowed.output}, effects=${effects}`);
}

let denied = false;
try {
  await new praxo.Agent(options(false)).run(
    { id: "demo-denied", messages: [] },
    "hello",
  );
} catch (error) {
  denied = error instanceof praxo.PolicyDeniedError;
}
if (!denied || effects !== 1) {
  throw new Error(`deny path did not preserve zero additional effects: effects=${effects}`);
}
console.log(allowed.output);
