const assert = require("node:assert/strict");
const http = require("node:http");
const test = require("node:test");

const {
  AbortError,
  AnthropicModel,
  GeminiModel,
  PROVIDER_BASE_URLS,
  openAICompatibleConfig,
} = require("../dist");

const ANTHROPIC = {
  content: [
    { type: "text", text: "hello" },
    { type: "tool_use", id: "tool-1", name: "echo", input: { text: "hi" } },
  ],
  stop_reason: "end_turn",
  usage: {
    input_tokens: 3,
    output_tokens: 4,
    cache_read_input_tokens: 2,
  },
};

const ANTHROPIC_STREAM = [
  { type: "message_start", message: { usage: { input_tokens: 3 } } },
  {
    type: "content_block_start",
    index: 0,
    content_block: { type: "text", text: "" },
  },
  {
    type: "content_block_delta",
    index: 0,
    delta: { type: "text_delta", text: "he" },
  },
  {
    type: "content_block_delta",
    index: 0,
    delta: { type: "text_delta", text: "llo" },
  },
  {
    type: "content_block_start",
    index: 1,
    content_block: {
      type: "tool_use",
      id: "tool-1",
      name: "echo",
      input: {},
    },
  },
  {
    type: "content_block_delta",
    index: 1,
    delta: { type: "input_json_delta", partial_json: '{"text":' },
  },
  {
    type: "content_block_delta",
    index: 1,
    delta: { type: "input_json_delta", partial_json: '"hi"}' },
  },
  {
    type: "message_delta",
    delta: { stop_reason: "end_turn" },
    usage: { output_tokens: 4 },
  },
  { type: "message_stop" },
];

const GEMINI = {
  candidates: [
    {
      content: {
        role: "model",
        parts: [
          { text: "hello" },
          { functionCall: { name: "echo", args: { text: "hi" } } },
        ],
      },
      finishReason: "STOP",
    },
  ],
  usageMetadata: {
    promptTokenCount: 3,
    candidatesTokenCount: 4,
    cachedContentTokenCount: 2,
  },
};

const GEMINI_STREAM = [
  { candidates: [{ content: { parts: [{ text: "he" }] } }] },
  { candidates: [{ content: { parts: [{ text: "llo" }] } }] },
  {
    candidates: [
      {
        content: {
          parts: [{ functionCall: { name: "echo", args: { text: "hi" } } }],
        },
        finishReason: "STOP",
      },
    ],
    usageMetadata: { promptTokenCount: 3, candidatesTokenCount: 4 },
  },
];

function startServer(state) {
  return new Promise((resolve) => {
    const server = http.createServer((request, response) => {
      let body = "";
      request.on("data", (chunk) => {
        body += chunk;
      });
      request.on("end", () => {
        const payload = JSON.parse(body || "{}");
        if (request.url.startsWith("/v1/messages")) {
          state.anthropicHeaders = request.headers;
          state.anthropicBody = payload;
          if (payload.stream) {
            emit(response, ANTHROPIC_STREAM);
          } else {
            json(response, ANTHROPIC);
          }
          return;
        }
        state.geminiHeaders = request.headers;
        state.geminiBody = payload;
        if (request.url.includes(":streamGenerateContent")) {
          emit(response, GEMINI_STREAM);
        } else {
          json(response, GEMINI);
        }
      });
    });
    server.listen(0, "127.0.0.1", () => resolve(server));
  });
}

function json(response, payload) {
  response.writeHead(200, { "Content-Type": "application/json" });
  response.end(JSON.stringify(payload));
}

function emit(response, events) {
  response.writeHead(200, { "Content-Type": "text/event-stream" });
  for (const event of events) {
    response.write(`data: ${JSON.stringify(event)}\n\n`);
  }
  response.end();
}

function request() {
  return {
    messages: [
      { role: "system", content: "be brief" },
      { role: "user", content: "hi" },
    ],
    tools: [
      { name: "echo", description: "Echo", parameters: { type: "object" } },
    ],
    toolChoice: "auto",
    temperature: 0.2,
  };
}

test("Anthropic non-streaming generation", async (t) => {
  const state = {};
  const server = await startServer(state);
  t.after(() => server.close());
  const { port } = server.address();
  const model = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${port}`,
  });
  const response = await model.generate(request());
  assert.equal(response.message.content, "hello");
  assert.equal(response.message.toolCalls[0].id, "tool-1");
  assert.deepEqual(response.message.toolCalls[0].arguments, { text: "hi" });
  assert.equal(response.usage.cachedTokens, 2);
  assert.equal(response.finishReason, "end_turn");
  assert.equal(state.anthropicHeaders["x-api-key"], "ak");
  assert.equal(state.anthropicHeaders["anthropic-version"], "2023-06-01");
  assert.equal(state.anthropicBody.system, "be brief");
  assert.deepEqual(state.anthropicBody.tools[0].input_schema, {
    type: "object",
  });
  assert.deepEqual(state.anthropicBody.tool_choice, { type: "auto" });
});

test("Anthropic SSE streaming", async (t) => {
  const state = {};
  const server = await startServer(state);
  t.after(() => server.close());
  const { port } = server.address();
  const model = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${port}`,
  });
  const deltas = [];
  const response = await model.generateStream(request(), (delta) =>
    deltas.push(delta)
  );
  assert.deepEqual(deltas, ["he", "llo"]);
  assert.equal(response.message.content, "hello");
  assert.deepEqual(response.message.toolCalls[0].arguments, { text: "hi" });
  assert.equal(response.usage.outputTokens, 4);
});

test("Gemini non-streaming generation", async (t) => {
  const state = {};
  const server = await startServer(state);
  t.after(() => server.close());
  const { port } = server.address();
  const model = new GeminiModel({
    apiKey: "gk",
    model: "gemini-test",
    baseUrl: `http://127.0.0.1:${port}`,
  });
  const response = await model.generate(request());
  assert.equal(response.message.content, "hello");
  assert.equal(response.message.toolCalls[0].name, "echo");
  assert.deepEqual(response.message.toolCalls[0].arguments, { text: "hi" });
  assert.equal(response.usage.inputTokens, 3);
  assert.equal(response.finishReason, "STOP");
  assert.equal(state.geminiHeaders["x-goog-api-key"], "gk");
  assert.deepEqual(state.geminiBody.system_instruction, {
    parts: [{ text: "be brief" }],
  });
  assert.equal(
    state.geminiBody.toolConfig.functionCallingConfig.mode,
    "AUTO"
  );
});

test("Gemini SSE streaming", async (t) => {
  const state = {};
  const server = await startServer(state);
  t.after(() => server.close());
  const { port } = server.address();
  const model = new GeminiModel({
    apiKey: "gk",
    model: "gemini-test",
    baseUrl: `http://127.0.0.1:${port}`,
  });
  const deltas = [];
  const response = await model.generateStream(request(), (delta) =>
    deltas.push(delta)
  );
  assert.deepEqual(deltas, ["he", "llo"]);
  assert.deepEqual(response.message.toolCalls[0].arguments, { text: "hi" });
  assert.equal(response.finishReason, "STOP");
});

test("provider presets cover OpenAI-compatible providers", () => {
  assert.equal(
    openAICompatibleConfig("deepseek", "deepseek-chat").baseUrl,
    PROVIDER_BASE_URLS.deepseek
  );
  assert.equal(
    openAICompatibleConfig("kimi", "moonshot-v1-8k").baseUrl,
    PROVIDER_BASE_URLS.kimi
  );
  assert.throws(() => openAICompatibleConfig("unknown", "model"));
});

test("Anthropic refuses cross-origin redirects", async (t) => {
  let hits = 0;
  const target = http.createServer((req, res) => {
    hits += 1;
    res.writeHead(200, { "content-type": "application/json" });
    res.end("{}");
  });
  await new Promise((resolve) => target.listen(0, "127.0.0.1", resolve));
  t.after(() => target.close());
  const targetPort = target.address().port;
  const redirect = http.createServer((req, res) => {
    res.writeHead(302, { location: `http://127.0.0.1:${targetPort}/` });
    res.end();
  });
  await new Promise((resolve) => redirect.listen(0, "127.0.0.1", resolve));
  t.after(() => redirect.close());
  const redirectPort = redirect.address().port;
  const model = new AnthropicModel({
    apiKey: "secret",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${redirectPort}`,
  });
  await assert.rejects(model.generate(request()));
  assert.equal(hits, 0);
});

function bounded(promise, message, ms = 3000) {
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(message)), ms);
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

function startAnthropicStreamServer(payload) {
  let closedResolve;
  const closed = new Promise((resolve) => {
    closedResolve = resolve;
  });
  const server = http.createServer((request, response) => {
    request.resume();
    request.on("end", () => {
      response.on("close", () => closedResolve());
      response.writeHead(200, { "Content-Type": "text/event-stream" });
      response.write(payload);
    });
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve({ server, closed }));
  });
}

function anthropicEvents(events, includeStop = true) {
  const all = [...events];
  if (includeStop) all.push({ type: "message_stop" });
  return all
    .map((event) => `data: ${JSON.stringify(event)}\n\n`)
    .join("");
}

test("Anthropic stream releases reader and closes unfinished connection after message_stop", async (t) => {
  const payload = anthropicEvents([
    { type: "message_start", message: { usage: { input_tokens: 1 } } },
    {
      type: "content_block_start",
      index: 0,
      content_block: { type: "text", text: "ok" },
    },
    {
      type: "message_delta",
      delta: { stop_reason: "end_turn" },
      usage: { output_tokens: 2 },
    },
  ]);
  const { server, closed } = await startAnthropicStreamServer(payload);
  t.after(() => {
    server.closeAllConnections?.();
    server.close();
  });
  const model = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${server.address().port}`,
  });
  const response = await model.generateStream(request(), () => {});
  assert.equal(response.message.content, "ok");
  await bounded(closed, "Anthropic connection stayed open after message_stop");
});

test("Anthropic stream cleans up after callback, parse and cancellation errors", async (t) => {
  const callbackPayload = anthropicEvents(
    [
      {
        type: "content_block_delta",
        index: 0,
        delta: { type: "text_delta", text: "he" },
      },
    ],
    false
  );
  const first = await startAnthropicStreamServer(callbackPayload);
  const model = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${first.server.address().port}`,
  });
  const callbackError = new Error("anthropic callback failed");
  await assert.rejects(
    model.generateStream(request(), () => {
      throw callbackError;
    }),
    (error) => error === callbackError
  );
  await bounded(first.closed, "Anthropic connection stayed open after callback error");
  first.server.closeAllConnections?.();
  first.server.close();

  const second = await startAnthropicStreamServer("data: not-json\n\n");
  t.after(() => {
    second.server.closeAllConnections?.();
    second.server.close();
  });
  const secondModel = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${second.server.address().port}`,
  });
  await assert.rejects(
    secondModel.generateStream(request(), () => {}),
    SyntaxError
  );
  await bounded(second.closed, "Anthropic connection stayed open after parse error");

  const third = await startAnthropicStreamServer(
    anthropicEvents(
      [
        {
          type: "content_block_delta",
          index: 0,
          delta: { type: "text_delta", text: "he" },
        },
      ],
      false
    )
  );
  t.after(() => {
    third.server.closeAllConnections?.();
    third.server.close();
  });
  const controller = new AbortController();
  const thirdModel = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${third.server.address().port}`,
  });
  await assert.rejects(
    thirdModel.generateStream(
      { ...request(), signal: controller.signal },
      () => controller.abort()
    ),
    (error) => error instanceof AbortError
  );
  await bounded(third.closed, "Anthropic connection stayed open after cancellation");
});

test("Anthropic cleanup failure does not replace primary stream error", async () => {
  const originalFetch = global.fetch;
  try {
    let released = false;
    let read = false;
    global.fetch = async () => ({
      ok: true,
      status: 200,
      body: {
        getReader: () => ({
          async read() {
            if (!read) {
              read = true;
              return {
                done: false,
                value: new TextEncoder().encode(
                  anthropicEvents(
                    [
                      {
                        type: "content_block_delta",
                        index: 0,
                        delta: { type: "text_delta", text: "he" },
                      },
                    ],
                    false
                  )
                ),
              };
            }
            return { done: false, value: new Uint8Array() };
          },
          async cancel() {
            throw new Error("anthropic cancel cleanup failed");
          },
          releaseLock() {
            released = true;
          },
        }),
      },
    });
    const model = new AnthropicModel({
      apiKey: "ak",
      model: "claude-test",
      baseUrl: "http://127.0.0.1:1",
    });
    const primary = new Error("anthropic primary");
    await assert.rejects(
      model.generateStream(request(), () => {
        throw primary;
      }),
      (error) => error === primary
    );
    assert.equal(released, true);
  } finally {
    global.fetch = originalFetch;
  }
});
