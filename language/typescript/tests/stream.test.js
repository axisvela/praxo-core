const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

function content(text) {
  return { message: { role: "assistant", content: text, toolCalls: [] } };
}

function toolCall(name, args = { value: "x" }) {
  return {
    message: {
      role: "assistant",
      content: "",
      toolCalls: [{ id: "c1", name, arguments: args }],
    },
  };
}

class ScriptModel {
  constructor(responses) {
    this.responses = [...responses];
    this.requests = [];
  }

  async generate(request) {
    this.requests.push(request);
    return this.responses.shift();
  }
}

class RecordingTool {
  constructor(name, error) {
    this.name = name;
    this.description = name;
    this.error = error;
    this.calls = [];
  }

  async invoke(args) {
    this.calls.push({ ...args });
    if (this.error) throw this.error;
    return { ...args };
  }
}

class RecordingSink {
  constructor(timeline) {
    this.events = [];
    this.timeline = timeline;
  }

  async emit(event) {
    this.events.push(event);
    if (this.timeline) this.timeline.push(`event:${event.type}`);
  }
}

const allowPolicy = { async authorize() { return { allowed: true }; } };

test("emits typed stream projections with expected data and order", async () => {
  const tools = new praxo.Registry();
  const tool = new RecordingTool("echo");
  tools.register(tool);
  const timeline = [];
  const sink = new RecordingSink(timeline);
  const parts = [];
  const agent = new praxo.Agent({
    legacy: true,
    model: new ScriptModel([toolCall("echo"), content("final")]),
    tools,
    events: sink,
    systemPrompt: "sys",
    onStream(part) {
      parts.push(part);
      timeline.push(`stream:${part.kind}`);
    },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "final");
  assert.deepEqual(
    parts.map((part) => part.kind),
    [
      praxo.STREAM_VALUES,
      praxo.STREAM_MESSAGES,
      praxo.STREAM_TASKS,
      praxo.STREAM_TASKS,
      praxo.STREAM_UPDATES,
      praxo.STREAM_MESSAGES,
      praxo.STREAM_CHECKPOINT,
    ]
  );
  for (const part of parts) {
    assert.match(part.runId, /^run-/);
    assert.equal(part.sessionId, "s1");
    assert.equal(typeof part.at, "string");
  }
  assert.deepEqual(parts[0].data, { prompt: "go", messages: 2 });
  assert.equal(parts[0].step, 0);
  assert.equal(parts[1].data.toolCalls[0].name, "echo");
  assert.equal(parts[1].step, 1);
  assert.deepEqual(parts[2].data, {
    status: "start",
    name: "echo",
    arguments: { value: "x" },
  });
  assert.equal(parts[2].step, 1);
  assert.deepEqual(parts[3].data, {
    status: "end",
    name: "echo",
    result: { value: "x" },
  });
  assert.equal(parts[3].step, 1);
  assert.deepEqual(parts[4].data, { messages: 4, tool: "echo" });
  assert.equal(parts[4].step, 1);
  assert.equal(parts[5].data.content, "final");
  assert.equal(parts[5].step, 2);
  assert.equal(parts[6].step, 2);
  assert.equal(parts[6].data, result);
  assert.deepEqual(timeline, [
    `stream:${praxo.STREAM_VALUES}`,
    "event:run.started",
    `stream:${praxo.STREAM_MESSAGES}`,
    "event:tool.call",
    `stream:${praxo.STREAM_TASKS}`,
    `stream:${praxo.STREAM_TASKS}`,
    `stream:${praxo.STREAM_UPDATES}`,
    `stream:${praxo.STREAM_MESSAGES}`,
    `stream:${praxo.STREAM_CHECKPOINT}`,
    "event:run.completed",
  ]);
  assert.deepEqual(
    sink.events.map((event) => event.type),
    ["run.started", "tool.call", "run.completed"]
  );
});

test("failed tool emits task end error and no checkpoint", async () => {
  const tools = new praxo.Registry();
  tools.register(new RecordingTool("boom", new Error("tool failed")));
  const sink = new RecordingSink();
  const parts = [];
  const agent = new praxo.Agent({
    legacy: true,
    model: new ScriptModel([toolCall("boom")]),
    tools,
    events: sink,
    onStream(part) {
      parts.push(part);
    },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), /tool failed/);
  const ends = parts.filter(
    (part) =>
      part.kind === praxo.STREAM_TASKS && part.data.status === "end"
  );
  assert.equal(ends.length, 1);
  assert.equal(ends[0].data.name, "boom");
  assert.equal(ends[0].data.error, "tool failed");
  assert.ok("result" in ends[0].data);
  assert.equal(
    parts.some((part) => part.kind === praxo.STREAM_CHECKPOINT),
    false
  );
  assert.equal(
    parts.some((part) => part.kind === praxo.STREAM_UPDATES),
    false
  );
  assert.deepEqual(
    sink.events.map((event) => event.type),
    ["run.started", "tool.call", "run.failed"]
  );
});

test("legacy stream callback failure aborts and propagates", async () => {
  const sentinel = new Error("stream down");
  const model = new ScriptModel([content("unused")]);
  const sink = new RecordingSink();
  const agent = new praxo.Agent({
    legacy: true,
    model,
    events: sink,
    onStream() {
      throw sentinel;
    },
  });
  await assert.rejects(
    agent.run({ id: "s1" }, "go"),
    (error) => error === sentinel
  );
  assert.equal(model.requests.length, 0);
  assert.deepEqual(
    sink.events.map((event) => event.type),
    ["run.failed"]
  );
});

test("governed stream callback failure classifies stream delivery", async () => {
  const sentinel = new Error("stream down");
  const model = new ScriptModel([content("ok")]);
  const sink = new RecordingSink();
  const agent = new praxo.Agent({
    model,
    policy: allowPolicy,
    scope: { mode: "none" },
    events: sink,
    onStream() {
      throw sentinel;
    },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), (error) => {
    assert.ok(error instanceof praxo.StreamDeliveryError);
    assert.equal(error.code, "STREAM_DELIVERY_FAILED");
    assert.equal(error.cause, sentinel);
    const classified = praxo.classifyError(error, "run.execute");
    assert.deepEqual(classified, {
      code: "STREAM_DELIVERY_FAILED",
      category: "transport",
      operation: "stream.deliver",
    });
    return true;
  });
  assert.equal(model.requests.length, 0);
  assert.deepEqual(
    sink.events.map((event) => event.type),
    ["run.failed"]
  );
});

test("governed checkpoint callback failure has no completed event", async () => {
  const sentinel = new Error("checkpoint down");
  const sink = new RecordingSink();
  const parts = [];
  const agent = new praxo.Agent({
    model: new ScriptModel([content("ok")]),
    policy: allowPolicy,
    scope: { mode: "none" },
    events: sink,
    onStream(part) {
      parts.push(part);
      if (part.kind === praxo.STREAM_CHECKPOINT) throw sentinel;
    },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), (error) => {
    assert.ok(error instanceof praxo.StreamDeliveryError);
    assert.equal(error.cause, sentinel);
    return true;
  });
  assert.equal(parts.at(-1).kind, praxo.STREAM_CHECKPOINT);
  assert.deepEqual(
    sink.events.map((event) => event.type),
    ["run.started", "run.failed"]
  );
});

test("parallel stream callback failure preserves earlier tool error", async () => {
  const primary = new Error("boom primary");
  const tools = new praxo.Registry();
  tools.register(new RecordingTool("boom", primary));
  tools.register(new RecordingTool("ok"));
  const model = new ScriptModel([
    {
      message: {
        role: "assistant",
        content: "",
        toolCalls: [
          { id: "c1", name: "boom", arguments: {} },
          { id: "c2", name: "ok", arguments: {} },
        ],
      },
    },
  ]);
  const agent = new praxo.Agent({
    legacy: true,
    model,
    tools,
    maxParallelTools: 2,
    onStream(part) {
      if (
        part.kind === praxo.STREAM_TASKS &&
        part.data.status === "end" &&
        part.data.name === "ok"
      ) {
        throw new Error("stream down");
      }
    },
  });
  await assert.rejects(
    agent.run({ id: "s1" }, "go"),
    (error) => error === primary
  );
});

test("async stream callback is awaited", async () => {
  const parts = [];
  const agent = new praxo.Agent({
    legacy: true,
    model: new ScriptModel([content("ok")]),
    async onStream(part) {
      await Promise.resolve();
      parts.push(part);
    },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "ok");
  assert.deepEqual(
    parts.map((part) => part.kind),
    [
      praxo.STREAM_VALUES,
      praxo.STREAM_MESSAGES,
      praxo.STREAM_CHECKPOINT,
    ]
  );
});
