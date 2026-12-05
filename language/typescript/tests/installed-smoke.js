const assert = require("node:assert/strict");
const path = require("node:path");

const praxo = require("@axisvela/praxo-core");
const pkg = require("@axisvela/praxo-core/package.json");

class ToolCallingModel {
  constructor(toolName, args) {
    this.toolName = toolName;
    this.args = args;
    this.step = 0;
  }

  async generate() {
    this.step += 1;
    if (this.step === 1) {
      return {
        message: {
          role: "assistant",
          content: "",
          toolCalls: [{ id: "call-1", name: this.toolName, arguments: this.args }],
        },
      };
    }
    return { message: { role: "assistant", content: "done" } };
  }
}

async function main() {
  assert.equal(praxo.SDK_VERSION, pkg.version);
  assert.equal(praxo.SPEC_VERSION, "0.2.0");
  const resolved = require.resolve("@axisvela/praxo-core");
  const expected = process.env.PRAXO_CONSUMER_ROOT;
  if (expected) {
    assert.ok(
      resolved.startsWith(path.resolve(expected) + path.sep),
      `resolved outside consumer: ${resolved}`
    );
  }

  let allowedEffects = 0;
  const allowTools = new praxo.Registry();
  allowTools.register(
    new praxo.FuncTool("echo", "Echo", (args) => {
      allowedEffects += 1;
      return args;
    })
  );
  const allowEvents = [];
  const allowAgent = new praxo.Agent({ legacy: true,
    model: new ToolCallingModel("echo", { text: "hi" }),
    tools: allowTools,
    events: { async emit(event) { allowEvents.push(event.type); } },
    policy: { authorize: () => ({ allowed: true }) },
    allowedTools: ["echo"],
    requirePolicy: true,
    requireToolScope: true,
  });
  const allowResult = await allowAgent.run({ id: "installed-allow" }, "hello");
  assert.equal(allowResult.output, "done");
  assert.equal(allowedEffects, 1, "allowed call must run exactly once");
  assert.deepEqual(allowEvents, [
    "run.started",
    "tool.call",
    "run.completed",
  ]);

  let deniedEffects = 0;
  const denyTools = new praxo.Registry();
  denyTools.register(
    new praxo.FuncTool("blocked", "Blocked", (args) => {
      deniedEffects += 1;
      return args;
    })
  );
  const denyAgent = new praxo.Agent({ legacy: true,
    model: new ToolCallingModel("blocked", {}),
    tools: denyTools,
    policy: {
      authorize: (action) =>
        action.kind === "tool.invoke"
          ? { allowed: false, reason: "blocked by policy" }
          : { allowed: true },
    },
    allowedTools: ["blocked"],
    requirePolicy: true,
    requireToolScope: true,
  });
  await assert.rejects(
    () => denyAgent.run({ id: "installed-deny" }, "hello"),
    /denied/
  );
  assert.equal(deniedEffects, 0, "denied call must produce zero effects");

  console.log(`installed package smoke passed: ${resolved}`);
}

main().catch((error) => {
  console.error(`installed package smoke failed: ${error.message}`);
  process.exitCode = 1;
});
