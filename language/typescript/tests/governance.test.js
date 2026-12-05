const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

class ScriptModel {
  constructor(responses) {
    this.responses = [...responses];
  }

  async generate() {
    return this.responses.shift();
  }
}

class RecordingTool {
  constructor(name) {
    this.name = name;
    this.description = name;
    this.calls = [];
  }

  async invoke(args) {
    this.calls.push(args);
    return args;
  }
}

function registry(...names) {
  const tools = new praxo.Registry();
  const tracked = {};
  for (const name of names) {
    const tool = new RecordingTool(name);
    tracked[name] = tool;
    tools.register(tool);
  }
  return { tools, tracked };
}

function allowPolicy() {
  return { async authorize() { return { allowed: true }; } };
}

function content(text) {
  return { message: { role: "assistant", content: text, toolCalls: [] } };
}

function toolCall(name) {
  return {
    message: {
      role: "assistant",
      content: "",
      toolCalls: [{ id: "c1", name, arguments: { value: "x" } }],
    },
  };
}

test("governed requires policy", () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      scope: { mode: "none" },
    })
  );
});

test("governed requires scope", () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      policy: allowPolicy(),
    })
  );
});

test("policy opt-out is independent", async () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      allowNoPolicy: true,
    })
  );
  const agent = new praxo.Agent({
    model: new ScriptModel([content("ok")]),
    governed: true,
    allowNoPolicy: true,
    scope: { mode: "none" },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "ok");
});

test("none scope exposes no tools", async () => {
  const { tools, tracked } = registry("echo");
  const agent = new praxo.Agent({
    model: new ScriptModel([toolCall("echo")]),
    tools,
    governed: true,
    policy: allowPolicy(),
    scope: { mode: "none" },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"));
  assert.deepEqual(tracked.echo.calls, []);
});

test("named scope filters tools", async () => {
  const { tools, tracked } = registry("echo", "other");
  const agent = new praxo.Agent({
    model: new ScriptModel([toolCall("echo"), content("final")]),
    tools,
    governed: true,
    policy: allowPolicy(),
    scope: { mode: "named", names: ["echo"] },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "final");
  assert.equal(tracked.echo.calls.length, 1);
  assert.deepEqual(tracked.other.calls, []);
});

test("named scope rejects unregistered tools", () => {
  const { tools } = registry("echo");
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      tools,
      governed: true,
      policy: allowPolicy(),
      scope: { mode: "named", names: ["missing"] },
    })
  );
});

test("all-registered snapshot is frozen", () => {
  const { tools } = registry("echo");
  const agent = new praxo.Agent({
    model: new ScriptModel([toolCall("late")]),
    tools,
    governed: true,
    policy: allowPolicy(),
    scope: { mode: "all-registered" },
  });
  tools.register(new RecordingTool("late"));
  assert.deepEqual([...agent.governedTools], ["echo"]);
  assert.equal(agent.governedTools.has("late"), false);
});

test("legacy and scope conflict", () => {
  const { tools } = registry("echo");
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      tools,
      governed: true,
      policy: allowPolicy(),
      allowedTools: ["echo"],
      scope: { mode: "named", names: ["echo"] },
    })
  );
});

test("policy conflict", () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      requirePolicy: true,
      allowNoPolicy: true,
      scope: { mode: "none" },
    })
  );
});

test("default is governed", () => {
  assert.throws(() =>
    new praxo.Agent({ model: new ScriptModel([content("ok")]) })
  );
});

test("legacy option restores permissive", async () => {
  const agent = new praxo.Agent({
    legacy: true,
    model: new ScriptModel([content("ok")]),
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "ok");
});
