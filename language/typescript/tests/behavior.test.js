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

test("malformed schema shapes are rejected", () => {
  const invalid = [
    "[]",
    '{"type":42}',
    '{"required":true}',
    '{"properties":[]}',
    '{"items":false}',
    '{"minimum":"x"}',
    '{"minLength":1.5}',
    '{"properties":{"absent":{"type":42}}}',
  ];
  for (const raw of invalid) {
    assert.throws(() => praxo.fromJson(raw), /schema/);
  }
  assert.throws(() => praxo.validate(null, 1), /schema/);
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

function bounded(promise, message, ms = 3000) {
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(message)), ms);
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

function toolCallModel(calls) {
  let step = 0;
  return {
    async generate() {
      step += 1;
      if (step === 1) {
        return {
          message: { role: "assistant", content: "", toolCalls: calls },
        };
      }
      return { message: { role: "assistant", content: "final" } };
    },
  };
}

test("parallel cancellation waits for started workers and observes real results once", async () => {
  const controller = new AbortController();
  let release;
  const gate = new Promise((resolve) => {
    release = resolve;
  });
  let bothStarted;
  const started = new Promise((resolve) => {
    bothStarted = resolve;
  });
  let startedCount = 0;
  const invoked = [];
  const observed = [];
  const tools = new praxo.Registry();
  tools.register({
    name: "work",
    description: "work",
    async invoke(args) {
      invoked.push(args.index);
      startedCount += 1;
      if (startedCount === 2) bothStarted();
      await gate;
      return { index: args.index, done: true };
    },
  });
  const agent = new praxo.Agent({
    legacy: true,
    signal: controller.signal,
    maxParallelTools: 2,
    tools,
    model: toolCallModel(
      [0, 1, 2, 3].map((index) => ({
        id: `c${index}`,
        name: "work",
        arguments: { index },
      }))
    ),
    middleware: [
      {
        afterTool(call, result) {
          observed.push({ id: call.call.id, ...result });
        },
      },
    ],
  });
  const run = agent.run({ id: "s1" }, "go");
  await bounded(started, "parallel workers did not start");
  controller.abort();
  release();
  await assert.rejects(run, praxo.AbortError);
  assert.deepEqual(invoked, [0, 1]);
  assert.deepEqual(
    observed.map((item) => item.id),
    ["c0", "c1"]
  );
  for (const item of observed) {
    assert.equal(item.error, undefined);
    assert.equal(item.value.done, true);
  }
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(observed.length, 2);
});

test("cancellation preserves completed sibling result while another worker settles", async () => {
  const controller = new AbortController();
  let secondStarted;
  const started = new Promise((resolve) => {
    secondStarted = resolve;
  });
  let release;
  const gate = new Promise((resolve) => {
    release = resolve;
  });
  const observed = [];
  const tools = new praxo.Registry();
  tools.register({
    name: "work",
    description: "work",
    async invoke(args) {
      if (args.index === 0) return { index: 0, real: true };
      secondStarted();
      await gate;
      return { index: 1, settled: true };
    },
  });
  const agent = new praxo.Agent({
    legacy: true,
    signal: controller.signal,
    maxParallelTools: 2,
    tools,
    model: toolCallModel([
      { id: "c0", name: "work", arguments: { index: 0 } },
      { id: "c1", name: "work", arguments: { index: 1 } },
    ]),
    middleware: [
      {
        afterTool(call, result) {
          observed.push({ id: call.call.id, value: result.value });
        },
      },
    ],
  });
  const run = agent.run({ id: "s1" }, "go");
  await bounded(started, "second worker did not start");
  controller.abort();
  await new Promise((resolve) => setTimeout(resolve, 10));
  release();
  await assert.rejects(run, praxo.AbortError);
  assert.deepEqual(observed, [
    { id: "c0", value: { index: 0, real: true } },
    { id: "c1", value: { index: 1, settled: true } },
  ]);
});

test("tool primary error survives observer failure once with secondary diagnostic", async () => {
  const primary = new Error("tool primary");
  const secondary = new Error("observer secondary");
  let observations = 0;
  const tools = new praxo.Registry();
  tools.register({
    name: "boom",
    description: "boom",
    async invoke() {
      throw primary;
    },
  });
  const agent = new praxo.Agent({
    legacy: true,
    tools,
    model: toolCallModel([{ id: "c1", name: "boom", arguments: {} }]),
    middleware: [
      {
        afterTool() {
          observations += 1;
          throw secondary;
        },
      },
    ],
  });
  const error = await agent.run({ id: "s1" }, "go").then(
    () => {
      throw new Error("expected failure");
    },
    (caught) => caught
  );
  assert.equal(error, primary);
  assert.equal(error.cause, secondary);
  assert.equal(observations, 1);
});

test("observer can intentionally convert a tool error result", async () => {
  let observations = 0;
  const seen = [];
  let step = 0;
  const tools = new praxo.Registry();
  tools.register({
    name: "boom",
    description: "boom",
    async invoke() {
      throw new Error("tool boom");
    },
  });
  const agent = new praxo.Agent({
    legacy: true,
    tools,
    model: {
      async generate(request) {
        step += 1;
        if (step === 1) {
          return {
            message: {
              role: "assistant",
              content: "",
              toolCalls: [{ id: "c1", name: "boom", arguments: {} }],
            },
          };
        }
        const tool = request.messages.find((message) => message.role === "tool");
        seen.push(JSON.parse(tool.content));
        return { message: { role: "assistant", content: "final" } };
      },
    },
    middleware: [
      {
        afterTool(_call, result) {
          observations += 1;
          result.error = undefined;
          result.value = { converted: true };
        },
      },
    ],
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "final");
  assert.deepEqual(seen, [{ converted: true }]);
  assert.equal(observations, 1);
});

test("maxTokens accumulates measured usage and fails closed on unknown usage", async () => {
  let step = 0;
  const tools = new praxo.Registry();
  tools.register(new praxo.FuncTool("echo", "Echo", (args) => args));
  const measured = new praxo.Agent({
    legacy: true,
    tools,
    maxTokens: 10,
    model: {
      async generate() {
        step += 1;
        if (step === 1) {
          return {
            message: {
              role: "assistant",
              content: "",
              toolCalls: [{ id: "c1", name: "echo", arguments: {} }],
            },
            usage: praxo.usage(4, 4),
          };
        }
        return {
          message: { role: "assistant", content: "done" },
          usage: praxo.usage(1, 2),
        };
      },
    },
  });
  await assert.rejects(
    measured.run({ id: "s1" }, "go"),
    (error) => error instanceof praxo.MaxTokensError
  );

  const unknownBudget = new praxo.Agent({
    legacy: true,
    maxTokens: 5,
    model: {
      async generate() {
        return { message: { role: "assistant", content: "done" } };
      },
    },
  });
  await assert.rejects(
    unknownBudget.run({ id: "s1" }, "go"),
    (error) =>
      error instanceof praxo.MaxTokensError &&
      /usage unavailable/.test(error.message)
  );

  const unknownUnbudgeted = new praxo.Agent({
    legacy: true,
    model: {
      async generate() {
        return { message: { role: "assistant", content: "done" } };
      },
    },
  });
  const result = await unknownUnbudgeted.run({ id: "s1" }, "go");
  assert.equal(result.output, "done");
  assert.equal(result.usage, undefined);
});

test("schema portable pattern subset matches RE2 anchors and classes", () => {
  const valid = (pattern, data) =>
    praxo.validate({ type: "string", pattern }, data).length === 0;
  assert.equal(valid("^a+$", "aaa"), true);
  assert.equal(valid("^a+$", "aaa\n"), false);
  assert.equal(valid("^.$", "é"), true);
  assert.equal(valid("^.$", "\n"), false);
  assert.equal(valid("^\\d+$", "123"), true);
  assert.equal(valid("^\\d+$", "١٢٣"), false);
  assert.equal(valid("^\\w+$", "abc_1"), true);
  assert.equal(valid("^\\w+$", "é"), false);
  assert.equal(valid("^\\s$", " "), true);
  assert.equal(valid("^\\s$", "\u00a0"), false);
  assert.equal(valid("^é$", "é"), true);
  assert.equal(valid("^[é-ê]+$", "éê"), true);
  assert.equal(valid("^\\bword\\b$", "word"), true);
  assert.equal(valid("^\\bword\\b$", "xword"), false);
  assert.equal(valid("(?:ab)+", "abab"), true);
});

test("schema enum applies without type and compares JSON composites", () => {
  assert.equal(praxo.validate({ enum: ["a", "b"] }, "a").length, 0);
  assert.equal(praxo.validate({ enum: ["a", "b"] }, "c").length, 1);
  assert.equal(praxo.validate({ enum: ["a", null] }, null).length, 0);
  assert.equal(praxo.validate({ enum: ["a"] }, null).length, 1);
  assert.equal(
    praxo.validate({ enum: [{ a: 1 }, ["x", 2]] }, { a: 1 }).length,
    0
  );
  assert.equal(
    praxo.validate({ enum: [{ a: 1 }, ["x", 2]] }, ["x", 2]).length,
    0
  );
  assert.equal(
    praxo.validate({ enum: [{ a: 1 }, ["x", 2]] }, { a: 2 }).length,
    1
  );
  assert.equal(
    praxo.validate({ enum: [{ a: 1 }, ["x", 2]] }, ["x", 3]).length,
    1
  );
  assert.equal(
    praxo.validate({ type: "string", enum: ["a", null] }, null).length,
    1
  );
});

test("schema accepts unambiguous real-world portable patterns", () => {
  const cases = [
    ["^[a-z][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*)+\\.[a-z][0-9]+$", "com.example.echo.v1"],
    ["^[0-9]+\\.[0-9]+\\.[0-9]+$", "1.2.3"],
    ["^[A-Za-z_][A-Za-z0-9_]*$", "API_KEY_1"],
    ["^[a-z0-9][a-z0-9.-]*$", "example.com"],
    ["^https?://", "https://example.com"],
    ["^(foo|bar)+$", "foobar"],
    ["^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\\.[a-zA-Z]{2,}$", "a.b+tag@example.com"],
    ["^\\d{4}-\\d{2}-\\d{2}$", "2026-12-18"],
    ["^(ab+c)+$", "abbcabc"],
    ["^[a-z]+([0-9]+)?$", "abc123"],
  ];
  for (const [pattern, data] of cases) {
    assert.equal(
      praxo.validate({ type: "string", pattern }, data).length,
      0,
      pattern
    );
  }
});

test("schema rejects pathological backtracking structures", () => {
  for (const pattern of [
    "(a+)+$",
    "(a*)*",
    "(a|a)+$",
    "(a|aa)+$",
    "(a?)+",
    "(\\w+|\\d+)+$",
    "a+a+a+a+b",
    "(a{2,3})+",
    "(".repeat(40) + "a" + ")".repeat(40),
  ]) {
    const errors = praxo.validate({ type: "string", pattern }, "aaaa");
    assert.equal(errors.length, 1, pattern);
    assert.match(errors[0].message, /invalid pattern/, pattern);
  }
});

test("schema rejects unsupported portable pattern syntax", () => {
  for (const pattern of [
    "a(?=b)",
    "(?<!a)b",
    "(a)\\1",
    "(?i)a",
    "[[:alpha:]]",
    "a++",
    "\\q",
    "\\p{L}",
    "\\P{L}",
    "\\p{Han}",
    "\\A",
    "a\\z",
    "\\v",
    "\\a",
    "\\x{41}",
    "a{1001}",
    "a**",
    "(?:a",
    "a)",
  ]) {
    const errors = praxo.validate({ type: "string", pattern }, "a");
    assert.equal(errors.length, 1, pattern);
    assert.match(errors[0].message, /invalid pattern/, pattern);
  }
});
