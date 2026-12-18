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

function startGeminiStreamServer(payload, end = false) {
  let closedResolve;
  const closed = new Promise((resolve) => {
    closedResolve = resolve;
  });
  const server = http.createServer((req, res) => {
    req.resume();
    req.on("end", () => {
      res.on("close", () => closedResolve());
      res.writeHead(200, { "Content-Type": "text/event-stream" });
      if (end) res.end(payload);
      else res.write(payload);
    });
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve({ server, closed }));
  });
}

function geminiEvents(events) {
  return events.map((event) => `data: ${JSON.stringify(event)}\n\n`).join("");
}

function geminiModel(port) {
  return new GeminiModel({
    apiKey: "gk",
    model: "gemini-test",
    baseUrl: `http://127.0.0.1:${port}`,
  });
}

test("Gemini usage distinguishes missing, zero, partial and cumulative frames", async (t) => {
  const nonstream = [
    [
      { candidates: [{ content: { parts: [{ text: "ok" }] }, finishReason: "STOP" }] },
      undefined,
    ],
    [
      {
        candidates: [{ content: { parts: [{ text: "ok" }] }, finishReason: "STOP" }],
        usageMetadata: { promptTokenCount: 0, candidatesTokenCount: 0 },
      },
      { inputTokens: 0, outputTokens: 0, cachedTokens: 0 },
    ],
    [
      {
        candidates: [{ content: { parts: [{ text: "ok" }] }, finishReason: "STOP" }],
        usageMetadata: { promptTokenCount: 3 },
      },
      undefined,
    ],
  ];
  for (const [payload, expected] of nonstream) {
    const server = http.createServer((req, res) => {
      req.resume();
      req.on("end", () => json(res, payload));
    });
    await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
    const response = await geminiModel(server.address().port).generate(request());
    assert.deepEqual(response.usage, expected);
    await new Promise((resolve) => server.close(resolve));
  }

  const preserved = await startGeminiStreamServer(
    geminiEvents([
      { usageMetadata: { promptTokenCount: 3, candidatesTokenCount: 1 } },
      { candidates: [{ content: { parts: [{ text: "he" }] } }] },
      { candidates: [{ content: { parts: [{ text: "llo" }] }, finishReason: "STOP" }] },
    ])
  );
  t.after(() => preserved.server.close());
  const preservedResponse = await geminiModel(preserved.server.address().port)
    .generateStream(request(), () => {});
  assert.deepEqual(preservedResponse.usage, {
    inputTokens: 3,
    outputTokens: 1,
    cachedTokens: 0,
  });

  const missing = await startGeminiStreamServer(
    geminiEvents([
      { candidates: [{ content: { parts: [{ text: "he" }] } }] },
      { candidates: [{ content: { parts: [{ text: "llo" }] }, finishReason: "STOP" }] },
    ])
  );
  t.after(() => missing.server.close());
  const missingResponse = await geminiModel(missing.server.address().port)
    .generateStream(request(), () => {});
  assert.equal(missingResponse.usage, undefined);

  const partial = await startGeminiStreamServer(
    geminiEvents([
      { usageMetadata: { promptTokenCount: 3 } },
      { candidates: [{ content: { parts: [{ text: "he" }] }, finishReason: "STOP" }] },
    ])
  );
  t.after(() => partial.server.close());
  const partialResponse = await geminiModel(partial.server.address().port)
    .generateStream(request(), () => {});
  assert.equal(partialResponse.usage, undefined);
});

test("Gemini stream rejects truncation, half packets and prompt blocking", async (t) => {
  for (const payload of [
    "",
    geminiEvents([{ candidates: [{ content: { parts: [{ text: "he" }] } }] }]),
    'data: {"candidates":',
  ]) {
    const { server } = await startGeminiStreamServer(payload, true);
    await assert.rejects(
      geminiModel(server.address().port).generateStream(request(), () => {})
    );
    server.closeAllConnections?.();
    await new Promise((resolve) => server.close(resolve));
  }

  const blocked = await startGeminiStreamServer(
    geminiEvents([{ promptFeedback: { blockReason: "SAFETY" } }])
  );
  t.after(() => blocked.server.close());
  await assert.rejects(
    geminiModel(blocked.server.address().port).generateStream(request(), () => {}),
    /SAFETY/
  );

  const terminal = await startGeminiStreamServer(
    geminiEvents([
      {
        candidates: [{ finishReason: "SAFETY" }],
        usageMetadata: { promptTokenCount: 2, candidatesTokenCount: 0 },
      },
    ])
  );
  t.after(() => terminal.server.close());
  const response = await geminiModel(terminal.server.address().port)
    .generateStream(request(), () => {});
  assert.equal(response.finishReason, "SAFETY");
  assert.deepEqual(response.usage, { inputTokens: 2, outputTokens: 0, cachedTokens: 0 });
});

test("Gemini stream releases reader and closes connection on completion and errors", async (t) => {
  const completed = await startGeminiStreamServer(
    geminiEvents([
      { candidates: [{ content: { parts: [{ text: "ok" }] }, finishReason: "STOP" }] },
    ])
  );
  t.after(() => {
    completed.server.closeAllConnections?.();
    completed.server.close();
  });
  await geminiModel(completed.server.address().port).generateStream(request(), () => {});
  await bounded(completed.closed, "Gemini connection stayed open after completion");

  const callback = await startGeminiStreamServer(
    geminiEvents([{ candidates: [{ content: { parts: [{ text: "he" }] } }] }])
  );
  t.after(() => {
    callback.server.closeAllConnections?.();
    callback.server.close();
  });
  const callbackError = new Error("gemini callback failed");
  await assert.rejects(
    geminiModel(callback.server.address().port).generateStream(request(), () => {
      throw callbackError;
    }),
    (error) => error === callbackError
  );
  await bounded(callback.closed, "Gemini connection stayed open after callback error");

  const parse = await startGeminiStreamServer("data: not-json\n\n");
  t.after(() => {
    parse.server.closeAllConnections?.();
    parse.server.close();
  });
  await assert.rejects(
    geminiModel(parse.server.address().port).generateStream(request(), () => {}),
    SyntaxError
  );
  await bounded(parse.closed, "Gemini connection stayed open after parse error");
});

test("Anthropic usage is unknown when counts are omitted", async (t) => {
  const server = http.createServer((req, res) => {
    let body = "";
    req.on("data", (chunk) => {
      body += chunk;
    });
    req.on("end", () => {
      if (JSON.parse(body || "{}").stream) {
        res.writeHead(200, { "Content-Type": "text/event-stream" });
        res.end(
          'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"ok"}}\n\n' +
            'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}\n\n' +
            'data: {"type":"message_stop"}\n\n'
        );
      } else {
        json(res, {
          content: [{ type: "text", text: "ok" }],
          stop_reason: "end_turn",
        });
      }
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => server.close());
  const model = new AnthropicModel({
    apiKey: "ak",
    model: "claude-test",
    baseUrl: `http://127.0.0.1:${server.address().port}`,
  });
  const nonstream = await model.generate(request());
  assert.equal(nonstream.usage, undefined);
  const streamed = await model.generateStream(request(), () => {});
  assert.equal(streamed.usage, undefined);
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
