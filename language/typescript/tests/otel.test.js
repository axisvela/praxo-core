const assert = require("node:assert/strict");
const http = require("node:http");
const test = require("node:test");

const { OtelMetrics, OtelSink } = require("../dist");

function event(overrides = {}) {
  return {
    type: "tool.call",
    sessionId: "s1",
    runId: "run-123",
    data: { name: "echo", secret: "hidden" },
    at: "2026-11-10T07:00:00.000Z",
    ...overrides,
  };
}

function capture(status = 200, body = "") {
  const calls = [];
  const transport = (request) => {
    calls.push(request);
    return { status, body };
  };
  return { calls, transport };
}

function spanOf(call) {
  return JSON.parse(call.body).resourceSpans[0].scopeSpans[0].spans[0];
}

test("OTel sink posts an OTLP span with allowed attributes", async () => {
  const { calls, transport } = capture();
  const sink = new OtelSink({
    endpoint: "http://otel.test/v1/traces",
    serviceName: "praxo-test",
    transport,
    allowedDataKeys: ["name"],
    includeCorrelationIds: true,
  });
  await sink.emit(event());
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, "POST");
  assert.equal(calls[0].url, "http://otel.test/v1/traces");
  assert.equal(calls[0].headers["content-type"], "application/json");
  const payload = JSON.parse(calls[0].body);
  assert.equal(
    payload.resourceSpans[0].resource.attributes[0].value.stringValue,
    "praxo-test"
  );
  const span = spanOf(calls[0]);
  assert.equal(span.name, "praxo.tool.call");
  assert.equal(span.traceId.length, 32);
  assert.equal(span.spanId.length, 16);
  assert.equal(span.startTimeUnixNano, span.endTimeUnixNano);
  const attributes = Object.fromEntries(
    span.attributes.map((item) => [item.key, item.value.stringValue])
  );
  assert.equal(attributes["praxo.event.type"], "tool.call");
  assert.equal(attributes["praxo.session.id"], "s1");
  assert.equal(attributes["praxo.run.id"], "run-123");
  assert.equal(attributes["praxo.event.data.name"], "echo");
  assert.equal(attributes["praxo.event.data.secret"], undefined);
});

test("OTel sink omits correlation ids by default", async () => {
  const { calls, transport } = capture();
  const sink = new OtelSink({ transport });
  await sink.emit(event());
  const span = spanOf(calls[0]);
  const attributes = Object.fromEntries(
    span.attributes.map((item) => [item.key, item.value.stringValue])
  );
  assert.equal(attributes["praxo.session.id"], undefined);
  assert.equal(attributes["praxo.run.id"], undefined);
});

test("OTel sink identifiers are deterministic", async () => {
  const { calls, transport } = capture();
  const sink = new OtelSink({ transport });
  await sink.emit(event());
  await sink.emit(event());
  assert.equal(spanOf(calls[0]).traceId, spanOf(calls[1]).traceId);
  assert.equal(spanOf(calls[0]).spanId, spanOf(calls[1]).spanId);
});

test("OTel sink rejects non-2xx responses", async () => {
  const sink = new OtelSink({ transport: capture(503, "down").transport });
  await assert.rejects(() => sink.emit(event()));
});

test("OTel metrics records only bounded failure labels", async () => {
  const { calls, transport } = capture();
  const metrics = new OtelMetrics({
    endpoint: "http://otel.test/v1/metrics",
    serviceName: "praxo-test",
    transport,
  });
  await metrics.recordFailure({
    code: "AGENT_MAX_STEPS",
    category: "resource",
    operation: "run.execute",
  });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, "http://otel.test/v1/metrics");
  const payload = JSON.parse(calls[0].body);
  const resource = payload.resourceMetrics[0].resource;
  assert.equal(
    resource.attributes[0].value.stringValue,
    "praxo-test"
  );
  const metric = payload.resourceMetrics[0].scopeMetrics[0].metrics[0];
  assert.equal(metric.name, "praxo.execution.failures");
  const point = metric.sum.dataPoints[0];
  const attributes = Object.fromEntries(
    point.attributes.map((item) => [item.key, item.value.stringValue])
  );
  assert.deepEqual(attributes, {
    code: "AGENT_MAX_STEPS",
    category: "resource",
    operation: "run.execute",
  });
  assert.equal(point.asInt, "1");
  assert.equal(metric.sum.aggregationTemporality, 2);
  assert.equal(metric.sum.isMonotonic, true);
});

test("OTel metrics rejects unbounded labels before transport", async () => {
  const { calls, transport } = capture();
  const metrics = new OtelMetrics({ transport });
  await assert.rejects(() =>
    metrics.recordFailure({
      code: "AGENT_MAX_STEPS",
      category: "resource",
      operation: "run.execute",
      run_id: "run-123",
    })
  );
  assert.equal(calls.length, 0);
});

test("OTel metrics rejects non-2xx responses", async () => {
  const metrics = new OtelMetrics({
    transport: capture(503, "down").transport,
  });
  await assert.rejects(() =>
    metrics.recordFailure({
      code: "AGENT_MAX_STEPS",
      category: "resource",
      operation: "run.execute",
    })
  );
});

test("OTel default transports refuse redirects", async (t) => {
  let targetHits = 0;
  const target = http.createServer((req, res) => {
    targetHits += 1;
    req.resume();
    res.writeHead(200);
    res.end();
  });
  await new Promise((resolve) => target.listen(0, "127.0.0.1", resolve));
  t.after(() => target.close());
  const targetUrl = `http://127.0.0.1:${target.address().port}/capture`;

  const source = http.createServer((req, res) => {
    req.resume();
    req.on("end", () => {
      res.writeHead(302, { location: targetUrl });
      res.end();
    });
  });
  await new Promise((resolve) => source.listen(0, "127.0.0.1", resolve));
  t.after(() => source.close());
  const sourceUrl = `http://127.0.0.1:${source.address().port}`;

  const sink = new OtelSink({ endpoint: `${sourceUrl}/v1/traces` });
  await assert.rejects(() => sink.emit(event()));
  const metrics = new OtelMetrics({ endpoint: `${sourceUrl}/v1/metrics` });
  await assert.rejects(() =>
    metrics.recordFailure({
      code: "AGENT_MAX_STEPS",
      category: "resource",
      operation: "run.execute",
    })
  );
  assert.equal(targetHits, 0);
});
