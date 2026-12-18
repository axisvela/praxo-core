const assert = require("node:assert/strict");
const http = require("node:http");
const test = require("node:test");

const {
  AbortError,
  OpenAICompatibleModel,
} = require("../dist");

function startServer() {
  return new Promise((resolve) => {
    const server = http.createServer((request, response) => {
      let body = "";
      request.on("data", (chunk) => {
        body += chunk;
      });
      request.on("end", () => {
        const payload = JSON.parse(body || "{}");
        const messages = payload.messages || [];
        const prompt = messages.length
          ? messages[messages.length - 1].content
          : undefined;
        if (payload.stream) {
          response.writeHead(200, {
            "Content-Type": "text/event-stream",
          });
          if (prompt === "truncate") {
            response.end(
              'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n'
            );
            return;
          }
          if (prompt === "half") {
            response.end('data: {"choices":[{"delta":');
            return;
          }
          const chunks = [
            { choices: [{ delta: { role: "assistant", content: "he" } }] },
            { choices: [{ delta: { content: "llo" } }] },
            {
              choices: [
                {
                  delta: {
                    tool_calls: [
                      {
                        index: 0,
                        id: "c1",
                        function: {
                          name: "echo",
                          arguments: '{"text":',
                        },
                      },
                    ],
                  },
                },
              ],
            },
            {
              choices: [
                {
                  delta: {
                    tool_calls: [
                      { index: 0, function: { arguments: '"hi"}' } },
                    ],
                  },
                  finish_reason: "stop",
                },
              ],
            },
            {
              choices: [],
              usage: { prompt_tokens: 3, completion_tokens: 4 },
            },
          ];
          for (const chunk of chunks) {
            response.write(`data: ${JSON.stringify(chunk)}\n\n`);
          }
          response.end("data: [DONE]\n\n");
          return;
        }
        response.writeHead(200, { "Content-Type": "application/json" });
        response.end(
          JSON.stringify({
            choices: [
              {
                message: {
                  role: "assistant",
                  content: "hello",
                  tool_calls: [
                    {
                      id: "c1",
                      function: {
                        name: "echo",
                        arguments: '{"text":"hi"}',
                      },
                    },
                  ],
                },
                finish_reason: "stop",
              },
            ],
            usage: { prompt_tokens: 3, completion_tokens: 4 },
          })
        );
      });
    });
    server.listen(0, "127.0.0.1", () => resolve(server));
  });
}

function startCaptureServer() {
  const captured = [];
  const server = http.createServer((request, response) => {
    let body = "";
    request.on("data", (chunk) => {
      body += chunk;
    });
    request.on("end", () => {
      captured.push(JSON.parse(body || "{}"));
      response.writeHead(200, { "Content-Type": "application/json" });
      response.end(
        JSON.stringify({
          choices: [
            {
              message: { role: "assistant", content: "ok" },
              finish_reason: "stop",
            },
          ],
          usage: {},
        })
      );
    });
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () =>
      resolve({ server, captured })
    );
  });
}

test("OpenAI-compatible request uses tool wire names", async (t) => {
  const { server, captured } = await startCaptureServer();
  t.after(() => server.close());
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  await model.generate({
    messages: [
      {
        role: "assistant",
        content: "",
        toolCalls: [{ id: "c1", name: "echo", arguments: { text: "hi" } }],
      },
      { role: "tool", content: "ok", toolId: "c1" },
    ],
  });
  const [assistant, tool] = captured[0].messages;
  assert.equal(assistant.tool_calls[0].id, "c1");
  assert.equal(assistant.tool_calls[0].type, "function");
  assert.equal(assistant.tool_calls[0].function.name, "echo");
  assert.deepEqual(
    JSON.parse(assistant.tool_calls[0].function.arguments),
    { text: "hi" }
  );
  assert.equal(assistant.toolCalls, undefined);
  assert.equal(tool.tool_call_id, "c1");
  assert.equal(tool.toolId, undefined);
});

test("OpenAI-compatible non-streaming generation", async (t) => {
  const server = await startServer();
  t.after(() => server.close());
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    apiKey: "k",
    model: "test",
  });
  const response = await model.generate({
    messages: [{ role: "user", content: "hi" }],
  });
  assert.equal(response.message.content, "hello");
  assert.equal(response.message.toolCalls[0].name, "echo");
  assert.deepEqual(response.message.toolCalls[0].arguments, { text: "hi" });
  assert.equal(response.usage.inputTokens, 3);
  assert.equal(response.usage.outputTokens, 4);
});

test("OpenAI-compatible SSE streaming", async (t) => {
  const server = await startServer();
  t.after(() => server.close());
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  const deltas = [];
  const response = await model.generateStream(
    { messages: [{ role: "user", content: "hi" }] },
    (delta) => deltas.push(delta)
  );
  assert.deepEqual(deltas, ["he", "llo"]);
  assert.equal(response.message.content, "hello");
  assert.equal(response.message.toolCalls[0].name, "echo");
  assert.deepEqual(response.message.toolCalls[0].arguments, { text: "hi" });
  assert.equal(response.usage.outputTokens, 4);
});

test("OpenAI-compatible stream rejects truncation", async (t) => {
  const server = await startServer();
  t.after(() => server.close());
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  await assert.rejects(
    model.generateStream(
      {
        messages: [{ role: "user", content: "truncate" }],
      },
      () => {}
    ),
    /stream ended before completion/
  );
});

test("OpenAI-compatible stream rejects half packet", async (t) => {
  const server = await startServer();
  t.after(() => server.close());
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  await assert.rejects(
    model.generateStream(
      {
        messages: [{ role: "user", content: "half" }],
      },
      () => {}
    ),
    SyntaxError
  );
});

test("OpenAI-compatible adapter honors AbortSignal", async () => {
  const controller = new AbortController();
  controller.abort();
  const model = new OpenAICompatibleModel({
    baseUrl: "http://127.0.0.1:1/v1",
    model: "test",
  });
  await assert.rejects(
    model.generate({
      messages: [{ role: "user", content: "hi" }],
      signal: controller.signal,
    }),
    (error) => error instanceof AbortError
  );
});

function bounded(promise, message, ms = 3000) {
  let timer;
  const timeout = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(message)), ms);
  });
  return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
}

function startUsageServer() {
  const captured = [];
  const server = http.createServer((request, response) => {
    let body = "";
    request.on("data", (chunk) => {
      body += chunk;
    });
    request.on("end", () => {
      const payload = JSON.parse(body || "{}");
      captured.push(payload);
      const messages = payload.messages || [];
      const prompt = messages.length
        ? messages[messages.length - 1].content
        : "";
      const requested = Boolean(
        payload.stream_options && payload.stream_options.include_usage
      );
      if (!payload.stream) {
        response.writeHead(200, { "Content-Type": "application/json" });
        const out = {
          choices: [
            {
              message: { role: "assistant", content: "ok" },
              finish_reason: "stop",
            },
          ],
        };
        if (prompt === "nonstream_partial") {
          out.usage = { prompt_tokens: 2 };
        } else if (prompt === "nonstream_invalid") {
          out.usage = { prompt_tokens: true, completion_tokens: -1 };
        } else if (prompt !== "nonstream_missing") {
          out.usage =
            prompt === "nonstream_zero"
              ? { prompt_tokens: 0, completion_tokens: 0 }
              : { prompt_tokens: 2, completion_tokens: 3 };
        }
        response.end(JSON.stringify(out));
        return;
      }
      if (prompt === "reject_stream_options" && requested) {
        response.writeHead(400, { "Content-Type": "application/json" });
        response.end('{"error":{"message":"stream_options unsupported"}}');
        return;
      }
      response.writeHead(200, { "Content-Type": "text/event-stream" });
      const finishLine =
        'data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\n';
      if (prompt === "hook_close" || prompt === "bad_json" || prompt === "cancel") {
        response.write(
          prompt === "bad_json"
            ? "data: not-json\n\n"
            : 'data: {"choices":[{"delta":{"content":"he"}}]}\n\n'
        );
        return;
      }
      response.write(finishLine);
      if (requested && prompt === "requested") {
        response.write(
          'data: {"choices":[],"usage":{"prompt_tokens":5,"completion_tokens":6}}\n\n'
        );
      } else if (requested && prompt === "zero") {
        response.write(
          'data: {"choices":[],"usage":{"prompt_tokens":0,"completion_tokens":0}}\n\n'
        );
      } else if (requested && prompt === "end") {
        response.write(
          'data: {"choices":[],"usage":{"prompt_tokens":4,"completion_tokens":5}}\n\n'
        );
      }
      if (prompt === "end") {
        response.end();
      } else {
        response.end("data: [DONE]\n\n");
      }
    });
  });
  return new Promise((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve({ server, captured }));
  });
}

function startHangingSseServer(payload) {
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
    server.listen(0, "127.0.0.1", () =>
      resolve({ server, closed })
    );
  });
}

test("OpenAI-compatible streaming requests usage and distinguishes measured zero from unknown", async (t) => {
  const { server, captured } = await startUsageServer();
  t.after(() => server.close());
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  const stream = async (prompt) =>
    model.generateStream(
      { messages: [{ role: "user", content: prompt }] },
      () => {}
    );
  const measured = await stream("requested");
  assert.equal(captured[0].stream_options.include_usage, true);
  assert.equal(measured.usage.inputTokens, 5);
  assert.equal(measured.usage.outputTokens, 6);

  const zero = await stream("zero");
  assert.deepEqual(zero.usage, { inputTokens: 0, outputTokens: 0, cachedTokens: 0 });

  const missing = await stream("missing");
  assert.equal(missing.usage, undefined);

  const ended = await stream("end");
  assert.equal(ended.usage.inputTokens, 4);
  assert.equal(ended.usage.outputTokens, 5);

  const beforeRetry = captured.length;
  const retried = await stream("reject_stream_options");
  assert.equal(retried.usage, undefined);
  assert.equal(captured.length, beforeRetry + 2);
  assert.equal(
    captured[beforeRetry].stream_options.include_usage,
    true
  );
  assert.equal(captured[beforeRetry + 1].stream_options, undefined);

  const nonstreamMissing = await model.generate({
    messages: [{ role: "user", content: "nonstream_missing" }],
  });
  assert.equal(nonstreamMissing.usage, undefined);
  const nonstreamZero = await model.generate({
    messages: [{ role: "user", content: "nonstream_zero" }],
  });
  assert.deepEqual(nonstreamZero.usage, {
    inputTokens: 0,
    outputTokens: 0,
    cachedTokens: 0,
  });
  for (const prompt of ["nonstream_partial", "nonstream_invalid"]) {
    const response = await model.generate({
      messages: [{ role: "user", content: prompt }],
    });
    assert.equal(response.usage, undefined, prompt);
  }
});

test("OpenAI-compatible stream releases reader and closes unfinished connection after DONE", async (t) => {
  const { server, closed } = await startHangingSseServer(
    'data: {"choices":[{"delta":{"content":"ok"},"finish_reason":"stop"}]}\n\n' +
      'data: {"choices":[],"usage":{"prompt_tokens":1,"completion_tokens":1}}\n\n' +
      "data: [DONE]\n\n"
  );
  t.after(() => {
    server.closeAllConnections?.();
    server.close();
  });
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  const response = await model.generateStream(
    { messages: [{ role: "user", content: "hi" }] },
    () => {}
  );
  assert.equal(response.message.content, "ok");
  await bounded(closed, "OpenAI-compatible connection stayed open after DONE");
});

test("OpenAI-compatible stream cleans up after callback and parse errors", async (t) => {
  const { server, closed } = await startHangingSseServer(
    'data: {"choices":[{"delta":{"content":"he"}}]}\n\n'
  );
  const { port } = server.address();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${port}/v1`,
    model: "test",
  });
  const callbackError = new Error("callback failed");
  await assert.rejects(
    model.generateStream(
      { messages: [{ role: "user", content: "hi" }] },
      () => {
        throw callbackError;
      }
    ),
    (error) => error === callbackError
  );
  await bounded(closed, "OpenAI-compatible connection stayed open after callback error");
  server.closeAllConnections?.();
  server.close();

  const second = await startHangingSseServer("data: not-json\n\n");
  t.after(() => {
    second.server.closeAllConnections?.();
    second.server.close();
  });
  const secondModel = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${second.server.address().port}/v1`,
    model: "test",
  });
  await assert.rejects(
    secondModel.generateStream(
      { messages: [{ role: "user", content: "hi" }] },
      () => {}
    ),
    SyntaxError
  );
  await bounded(second.closed, "OpenAI-compatible connection stayed open after parse error");
});

test("OpenAI-compatible stream rejects cancellation and closes connection", async (t) => {
  const { server, closed } = await startHangingSseServer(
    'data: {"choices":[{"delta":{"content":"he"}}]}\n\n'
  );
  t.after(() => {
    server.closeAllConnections?.();
    server.close();
  });
  const controller = new AbortController();
  const model = new OpenAICompatibleModel({
    baseUrl: `http://127.0.0.1:${server.address().port}/v1`,
    model: "test",
  });
  await assert.rejects(
    model.generateStream(
      {
        messages: [{ role: "user", content: "hi" }],
        signal: controller.signal,
      },
      () => {
        controller.abort();
      }
    ),
    (error) => error instanceof AbortError
  );
  await bounded(closed, "OpenAI-compatible connection stayed open after cancellation");
});

test("OpenAI-compatible cleanup errors do not replace primary errors", async () => {
  const originalFetch = global.fetch;
  try {
    const makeReader = (onRead) => {
      let released = false;
      return {
        get released() {
          return released;
        },
        reader: {
          read: onRead,
          async cancel() {
            throw new Error("cancel cleanup failed");
          },
          releaseLock() {
            released = true;
          },
        },
      };
    };
    const callbackState = makeReader(async () => {
      const value = new TextEncoder().encode(
        'data: {"choices":[{"delta":{"content":"x"}}]}\n\n'
      );
      callbackState.reader.read = async () => ({ done: false, value });
      return { done: false, value };
    });
    global.fetch = async () => ({
      ok: true,
      status: 200,
      body: {
        getReader: () => callbackState.reader,
      },
    });
    const model = new OpenAICompatibleModel({
      baseUrl: "http://127.0.0.1:1/v1",
      model: "test",
    });
    const primary = new Error("callback primary");
    await assert.rejects(
      model.generateStream(
        { messages: [{ role: "user", content: "hi" }] },
        () => {
          throw primary;
        }
      ),
      (error) => error === primary
    );
    assert.equal(callbackState.released, true);

    const budgetState = makeReader(async () => ({
      done: false,
      value: { byteLength: (64 << 20) + 1 },
    }));
    global.fetch = async () => ({
      ok: true,
      status: 200,
      body: {
        getReader: () => budgetState.reader,
      },
    });
    await assert.rejects(
      model.generateStream(
        { messages: [{ role: "user", content: "hi" }] },
        () => {}
      ),
      (error) => /stream exceeds size limit/.test(error.message)
    );
    assert.equal(budgetState.released, true);
  } finally {
    global.fetch = originalFetch;
  }
});
