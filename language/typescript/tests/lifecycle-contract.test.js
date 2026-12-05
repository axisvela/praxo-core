const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

function content(text) {
  return { message: { role: "assistant", content: text, toolCalls: [] } };
}

test("completion delivery failure has a single terminal event", async () => {
  const types = [];
  let afterRunCalls = 0;
  const sink = {
    async emit(event) {
      types.push(event.type);
      if (event.type === "run.completed") throw new Error("sink unavailable");
    },
  };
  const agent = new praxo.Agent({
    legacy: true,
    model: { async generate() { return content("done"); } },
    events: sink,
    middleware: [
      {
        afterRun() {
          afterRunCalls += 1;
        },
      },
    ],
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), /sink unavailable/);
  assert.deepEqual(types, ["run.started", "run.completed"]);
  assert.equal(afterRunCalls, 1);
});

test("later batch outcomes are observed after an earlier failure", async () => {
  const after = [];
  const calls = { boom: 0, ok: 0 };
  const tools = new praxo.Registry();
  tools.register({
    name: "boom",
    description: "boom",
    async invoke() {
      calls.boom += 1;
      throw new Error("tool failed");
    },
  });
  tools.register({
    name: "ok",
    description: "ok",
    async invoke(args) {
      calls.ok += 1;
      return args;
    },
  });
  let step = 0;
  const model = {
    async generate() {
      step += 1;
      if (step === 1) {
        return {
          message: {
            role: "assistant",
            content: "",
            toolCalls: [
              { id: "c1", name: "boom", arguments: {} },
              { id: "c2", name: "ok", arguments: {} },
            ],
          },
        };
      }
      return content("final");
    },
  };
  const agent = new praxo.Agent({
    legacy: true,
    model,
    tools,
    maxParallelTools: 2,
    middleware: [
      {
        afterTool(call) {
          after.push(call.call.name);
        },
      },
    ],
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), /tool failed/);
  assert.deepEqual(after, ["boom", "ok"]);
  assert.equal(calls.boom, 1);
  assert.equal(calls.ok, 1);
});

test("cancellation during after-run stops completion", async () => {
  const controller = new AbortController();
  const types = [];
  const agent = new praxo.Agent({
    legacy: true,
    signal: controller.signal,
    model: { async generate() { return content("done"); } },
    events: { async emit(event) { types.push(event.type); } },
    middleware: [
      {
        afterRun() {
          controller.abort();
        },
      },
    ],
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), praxo.AbortError);
  assert.deepEqual(types, ["run.started", "run.failed"]);
});

test("cancellation during tool execution has a single terminal event", async () => {
  const controller = new AbortController();
  const types = [];
  const tools = new praxo.Registry();
  let invoked = 0;
  tools.register({
    name: "cancel",
    description: "cancel",
    async invoke() {
      invoked += 1;
      controller.abort();
      return null;
    },
  });
  let step = 0;
  const agent = new praxo.Agent({
    legacy: true,
    signal: controller.signal,
    tools,
    model: {
      async generate() {
        step += 1;
        if (step === 1) {
          return {
            message: {
              role: "assistant",
              content: "",
              toolCalls: [{ id: "c1", name: "cancel", arguments: {} }],
            },
          };
        }
        return content("done");
      },
    },
    events: {
      async emit(event) {
        types.push(event.type);
      },
    },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), praxo.AbortError);
  assert.equal(invoked, 1);
  assert.deepEqual(types, ["run.started", "tool.call", "run.failed"]);
});

test("history records final effective arguments", async () => {
  const invoked = [];
  const tools = new praxo.Registry();
  tools.register({
    name: "echo",
    description: "echo",
    async invoke(args) {
      invoked.push(args);
      return args;
    },
  });
  let step = 0;
  let observed;
  const model = {
    async generate(request) {
      step += 1;
      if (step === 1) {
        return {
          message: {
            role: "assistant",
            content: "",
            toolCalls: [{ id: "c1", name: "echo", arguments: { value: "original" } }],
          },
        };
      }
      for (let index = request.messages.length - 1; index >= 0; index -= 1) {
        const message = request.messages[index];
        if (message.role === "assistant" && message.toolCalls?.length) {
          observed = message.toolCalls[0].arguments;
          break;
        }
      }
      return content("final");
    },
  };
  const agent = new praxo.Agent({
    legacy: true,
    model,
    tools,
    middleware: [
      {
        beforeTool(call) {
          call.call.arguments = { value: "edited" };
        },
      },
    ],
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "final");
  assert.deepEqual(invoked, [{ value: "edited" }]);
  assert.deepEqual(observed, { value: "edited" });
});

test("primary error survives cleanup failure", async () => {
  const primary = new Error("primary failed");
  const types = [];
  const agent = new praxo.Agent({
    legacy: true,
    model: { async generate() { throw primary; } },
    events: { async emit(event) { types.push(event.type); } },
    middleware: [
      {
        afterRun() {
          throw new Error("cleanup failed");
        },
      },
    ],
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), (error) => error === primary);
  assert.deepEqual(types, ["run.started", "run.failed"]);
});
