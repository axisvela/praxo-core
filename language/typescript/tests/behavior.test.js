const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

test("schema integer rejects fractions", () => {
  const schema = { type: "integer" };
  assert.equal(praxo.validate(schema, 2).length, 0);
  assert.equal(praxo.validate(schema, 2.5).length, 1);
});

test("schema length counts Unicode code points", () => {
  const schema = { type: "string", minLength: 2, maxLength: 2 };
  assert.equal(praxo.validate(schema, "你好").length, 0);
  assert.equal(praxo.validate(schema, "你").length, 1);
});

test("model call limit fails closed", async () => {
  class Model {
    async generate() {
      return {
        message: {
          role: "assistant",
          content: "",
          toolCalls: [{ id: "c1", name: "echo", arguments: {} }],
        },
      };
    }
  }
  const tools = new praxo.Registry();
  tools.register(new praxo.FuncTool("echo", "Echo", (args) => args));
  const agent = new praxo.Agent({ legacy: true,
    model: new Model(),
    tools,
    modelCallLimit: 1,
  });
  await assert.rejects(
    agent.run({ id: "s1" }, "go"),
    (error) => error instanceof praxo.ModelCallLimitError
  );
});

test("tool call limit fails closed", async () => {
  class Model {
    async generate() {
      return {
        message: {
          role: "assistant",
          content: "",
          toolCalls: [
            { id: "c1", name: "echo", arguments: {} },
            { id: "c2", name: "echo", arguments: {} },
          ],
        },
      };
    }
  }
  const tools = new praxo.Registry();
  tools.register(new praxo.FuncTool("echo", "Echo", (args) => args));
  const agent = new praxo.Agent({ legacy: true,
    model: new Model(),
    tools,
    toolCallLimit: 1,
  });
  await assert.rejects(
    agent.run({ id: "s1" }, "go"),
    (error) => error instanceof praxo.ToolCallLimitError
  );
});

test("call limit state is isolated by run", () => {
  const middleware = praxo.callLimitMiddleware(1, 0);
  middleware.beforeRun({ runId: "a" });
  middleware.beforeRun({ runId: "b" });
  middleware.beforeModel({
    runId: "a",
    sessionId: "s1",
    request: { messages: [] },
  });
  middleware.beforeModel({
    runId: "b",
    sessionId: "s1",
    request: { messages: [] },
  });
});

test("maxParallelTools starts tools concurrently and keeps order", async () => {
  class Model {
    constructor() {
      this.requests = [];
      this.step = 0;
    }

    async generate(request) {
      this.requests.push(request);
      this.step += 1;
      if (this.step === 1) {
        return {
          message: {
            role: "assistant",
            content: "",
            toolCalls: [
              { id: "c1", name: "barrier", arguments: { value: 1 } },
              { id: "c2", name: "barrier", arguments: { value: 2 } },
            ],
          },
        };
      }
      return { message: { role: "assistant", content: "done" } };
    }
  }
  class BarrierTool {
    constructor() {
      this.name = "barrier";
      this.description = "waits for both calls";
      this.calls = [];
      this.started = 0;
      this.bothStarted = new Promise((resolve) => {
        this.release = resolve;
      });
    }

    async invoke(args) {
      this.calls.push(args);
      this.started += 1;
      if (this.started === 2) this.release();
      await this.bothStarted;
      return args;
    }
  }
  const tool = new BarrierTool();
  const tools = new praxo.Registry();
  tools.register(tool);
  const model = new Model();
  const agent = new praxo.Agent({ legacy: true,
    model,
    tools,
    maxParallelTools: 2,
  });
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(
      () => reject(new Error("tools did not start in parallel")),
      2000
    );
  });
  try {
    const result = await Promise.race([
      agent.run({ id: "s1" }, "go"),
      timeout,
    ]);
    assert.equal(result.output, "done");
  } finally {
    clearTimeout(timer);
  }
  assert.deepEqual(tool.calls, [{ value: 1 }, { value: 2 }]);
  const toolMessages = model.requests[1].messages.filter(
    (message) => message.role === "tool"
  );
  assert.deepEqual(
    toolMessages.map((message) => message.toolId),
    ["c1", "c2"]
  );
});

test("stream callback failure aborts run", async () => {
  class Model {
    async generate() {
      return { message: { role: "assistant", content: "done" } };
    }

    async generateStream(request, onDelta) {
      onDelta("he");
      return { message: { role: "assistant", content: "done" } };
    }
  }
  const agent = new praxo.Agent({ legacy: true,
    model: new Model(),
    onDelta: () => {
      throw new Error("stream down");
    },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), /stream down/);
});

test("context budget fails closed", async () => {
  const agent = new praxo.Agent({ legacy: true,
    model: {
      async generate() {
        return { message: { role: "assistant", content: "done" } };
      },
    },
    systemPrompt: "x".repeat(1000),
    context: new praxo.ContextBudget(10),
  });
  await assert.rejects(
    agent.run({ id: "s1" }, "go"),
    (error) => error instanceof praxo.ContextBudgetError
  );
});

test("anthropic and gemini honor timeoutMs", async () => {
  const originalFetch = global.fetch;
  try {
    global.fetch = (_url, init) =>
      new Promise((_resolve, reject) => {
        init.signal.addEventListener("abort", () =>
          reject(new Error("aborted"))
        );
      });
    const request = { messages: [{ role: "user", content: "hi" }] };
    for (const Model of [praxo.AnthropicModel, praxo.GeminiModel]) {
      const model = new Model({ apiKey: "k", model: "m", timeoutMs: 20 });
      await assert.rejects(
        model.generate(request),
        (error) => error instanceof praxo.AbortError
      );
    }
  } finally {
    global.fetch = originalFetch;
  }
});

test("model summarizer carries prior summary", async () => {
  const captured = [];
  const summarizer = new praxo.ModelSummarizer(
    {
      async generate(request) {
        captured.push(...request.messages);
        return { message: { role: "assistant", content: "new summary" } };
      },
    },
    "",
    64
  );
  const messages = [
    { role: "system", content: "[context summary: ORIGINAL_FACT]" },
    { role: "user", content: "u".repeat(800) },
    { role: "assistant", content: "a".repeat(800) },
    { role: "user", content: "latest" },
  ];
  const out = await summarizer.compact(
    messages,
    new praxo.ContextBudget(250, 1)
  );
  assert.ok(
    captured.some((message) => message.content.includes("ORIGINAL_FACT"))
  );
  assert.ok(out.some((message) => message.content.includes("new summary")));
});

test("PII redacts summarizer and tool selection inputs", async () => {
  const summarizerMessages = [];
  let selectedQuery = "";
  const agent = new praxo.Agent({
    legacy: true,
    model: {
      async generate() {
        return { message: { role: "assistant", content: "done" } };
      },
    },
    piiRedactor: new praxo.PIIRedactor(praxo.defaultPiiRules()),
    toolSelector: {
      async select(query) {
        selectedQuery = query;
        return [];
      },
    },
    context: new praxo.ContextBudget(250, 1),
    compactor: new praxo.ModelSummarizer(
      {
        async generate(request) {
          summarizerMessages.push(...request.messages);
          return { message: { role: "assistant", content: "summary" } };
        },
      },
      "",
      64
    ),
  });
  await agent.run(
    {
      id: "s1",
      messages: [
        { role: "user", content: "email a@b.com " + "x".repeat(800) },
        { role: "assistant", content: "y".repeat(800) },
      ],
    },
    "contact a@b.com"
  );
  assert.ok(selectedQuery.includes("[REDACTED:email]"));
  assert.ok(!selectedQuery.includes("a@b.com"));
  assert.ok(summarizerMessages.length > 0);
  for (const message of summarizerMessages) {
    assert.ok(!String(message.content ?? "").includes("a@b.com"));
  }
  assert.ok(
    summarizerMessages.some((message) =>
      String(message.content ?? "").includes("[REDACTED:email]")
    )
  );
});

test("startup event failure runs afterRun cleanup", async () => {
  const trace = [];
  const agent = new praxo.Agent({ legacy: true,
    model: {
      async generate() {
        throw new Error("model must not run");
      },
    },
    events: {
      async emit(event) {
        if (event.type === "run.started") {
          throw new Error("sink unavailable");
        }
      },
    },
    middleware: [
      {
        name: "resource",
        beforeRun: () => trace.push("acquire"),
        afterRun: (result, error) => trace.push(`release:${error.message}`),
      },
    ],
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), /sink unavailable/);
  assert.deepEqual(trace, ["acquire", "release:sink unavailable"]);
});

test("concurrent runs keep unique run ids", async () => {
  const ids = [];
  const agent = new praxo.Agent({ legacy: true,
    model: {
      async generate() {
        return { message: { role: "assistant", content: "ok" } };
      },
    },
    events: {
      async emit(event) {
        if (event.type === "run.started") ids.push(event.runId);
      },
    },
    modelCallLimit: 1,
  });
  const results = await Promise.allSettled(
    Array.from({ length: 2000 }, () => agent.run({ id: "s1" }, "go"))
  );
  assert.equal(results.filter((item) => item.status === "rejected").length, 0);
  assert.equal(ids.length, 2000);
  assert.equal(new Set(ids).size, ids.length);
});

test("call limit releases failed run state", () => {
  const { cleanupRunScoped } = require("../dist/internal/runscope.js");
  const middleware = praxo.callLimitMiddleware(1, 0);
  middleware.beforeRun({ runId: "failed" });
  middleware.beforeModel({
    runId: "failed",
    sessionId: "s1",
    request: { messages: [] },
  });
  cleanupRunScoped([middleware], "failed");
  middleware.beforeModel({
    runId: "failed",
    sessionId: "s1",
    request: { messages: [] },
  });
});

test("tool selection releases failed run state", async () => {
  const { cleanupRunScoped } = require("../dist/internal/runscope.js");
  const middleware = praxo.toolSelectionMiddleware({
    select: () => ["echo"],
  });
  await middleware.beforeModel({
    runId: "failed",
    sessionId: "s1",
    request: {
      messages: [],
      tools: [{ name: "echo" }, { name: "other" }],
    },
  });
  cleanupRunScoped([middleware], "failed");
  middleware.beforeTool({
    runId: "failed",
    sessionId: "s1",
    call: { id: "c1", name: "other", arguments: {} },
  });
});
