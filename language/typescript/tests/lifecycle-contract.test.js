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
