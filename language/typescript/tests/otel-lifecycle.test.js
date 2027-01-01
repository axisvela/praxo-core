const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

function response(content) {
  return { message: { role: "assistant", content } };
}

class ScriptModel {
  constructor({ toolCall = true, error } = {}) {
    this.toolCall = toolCall;
    this.error = error;
    this.calls = 0;
  }

  async generate() {
    this.calls += 1;
    await new Promise((resolve) => setTimeout(resolve, 2));
    if (this.error) throw this.error;
    if (this.toolCall && this.calls === 1) {
      return {
        message: {
          role: "assistant",
          content: "",
          toolCalls: [
            { id: "c1", name: "echo", arguments: { value: "x" } },
          ],
        },
      };
    }
    return response("done");
  }
}

function makeAgent({
  observer,
  model = new ScriptModel(),
  tools,
  policy,
  events,
} = {}) {
  const registry = tools ?? new praxo.Registry();
  if (registry.size === 0) {
    registry.register({
      name: "echo",
      description: "echo",
      async invoke() {
        await new Promise((resolve) => setTimeout(resolve, 2));
        return "ok";
      },
    });
  }
  return new praxo.Agent({
    model,
    tools: registry,
    policy: policy ?? { authorize: () => ({ allowed: true }) },
    scope: { mode: "named", names: ["echo"] },
    lifecycle: observer,
    events,
  });
}

function capture(status = 200, body = "") {
  const calls = [];
  const transport = (request) => {
    calls.push(request);
    return { status, body };
  };
  return { calls, transport };
}

function attrs(span) {
  return Object.fromEntries(
    span.attributes.map((item) => [item.key, item.value.stringValue])
  );
}

function byName(spans) {
  const grouped = {};
  for (const span of spans) {
    (grouped[span.name] ??= []).push(span);
  }
  return grouped;
}

test("core lifecycle observer records governed execution", async () => {
  const events = [];
  const observer = { observeLifecycle: (event) => events.push(event) };
  const agent = makeAgent({ observer });
  await agent.run({ id: "session-1" }, "run");
  const counts = {};
  for (const event of events) {
    const key = `${event.kind}:${event.phase}:${event.outcome ?? ""}`;
    counts[key] = (counts[key] ?? 0) + 1;
    assert.ok(event.runId);
    assert.ok(event.rootRunId);
    assert.equal(event.sessionId, "session-1");
  }
  for (const key of [
    "run:start:",
    "run:end:completed",
    "modelAction:start:",
    "modelAction:end:completed",
    "modelAttempt:start:",
    "modelAttempt:end:completed",
    "toolAction:start:",
    "toolAction:end:completed",
    "toolAttempt:start:",
    "toolAttempt:end:completed",
    "policy:start:",
    "policy:end:completed",
  ]) {
    assert.ok(counts[key] > 0, key);
  }
  const policyAction = events.find(
    (event) => event.kind === "policy" && event.actionId
  ).actionId;
  const modelAction = events.find(
    (event) => event.kind === "modelAction" && event.actionId
  ).actionId;
  const toolAction = events.find(
    (event) => event.kind === "toolAction" && event.actionId
  ).actionId;
  assert.ok([modelAction, toolAction].includes(policyAction));
  const runStart = events.find(
    (event) => event.kind === "run" && event.phase === "start"
  );
  const runEnd = events.find(
    (event) => event.kind === "run" && event.phase === "end"
  );
  assert.equal(runStart.runId, runEnd.runId);
  assert.equal(runEnd.attemptId, "");
});

test("core lifecycle observer records policy denial", async () => {
  const events = [];
  const agent = makeAgent({
    observer: { observeLifecycle: (event) => events.push(event) },
    model: new ScriptModel({ toolCall: false }),
    policy: { authorize: () => ({ allowed: false, reason: "blocked" }) },
  });
  await assert.rejects(agent.run({ id: "session-1" }, "run"), praxo.PolicyDeniedError);
  const denied = events.filter((event) => event.outcome === "policy-denied");
  assert.ok(denied.some((event) => event.kind === "run"));
  assert.ok(denied.some((event) => event.kind === "policy"));
  assert.ok(
    denied.every(
      (event) =>
        event.error.code === "AGENT_POLICY_DENIED" &&
        event.error.category === "governance"
    )
  );
});

test("OTel lifecycle records topology durations metrics and privacy", async () => {
  const { calls, transport } = capture();
  const observer = new praxo.Lifecycle({ transport });
  const agent = makeAgent({ observer });
  const remote = {
    traceId: "0123456789abcdef0123456789abcdef",
    spanId: "0123456789abcdef",
    flags: "01",
    tracestate: "vendor=value",
  };
  const propagator = new praxo.W3CPropagator();
  await propagator.withContext(
    { traceparent: propagator.inject(remote).traceparent, tracestate: remote.tracestate },
    () => agent.run({ id: "session-1" }, "go")
  );
  const spans = byName(observer.spans);
  for (const name of [
    "agent.run",
    "policy.evaluate",
    "model.generate",
    "model.attempt",
    "tool.invoke",
    "tool.attempt",
  ]) {
    assert.ok(spans[name]?.length, name);
  }
  const run = spans["agent.run"][0];
  assert.equal(run.traceId, remote.traceId);
  assert.equal(run.parentSpanId, remote.spanId);
  assert.equal(run.traceState, "vendor=value");
  assert.equal(spans["model.generate"][0].parentSpanId, run.spanId);
  assert.equal(
    spans["model.attempt"][0].parentSpanId,
    spans["model.generate"][0].spanId
  );
  const toolAction = spans["tool.invoke"][0];
  assert.equal(toolAction.parentSpanId, run.spanId);
  assert.equal(
    spans["tool.attempt"][0].parentSpanId,
    toolAction.spanId
  );
  for (const span of observer.spans) {
    assert.ok(BigInt(span.endTimeUnixNano) >= BigInt(span.startTimeUnixNano));
    const values = attrs(span);
    for (const key of [
      "praxo.session.id",
      "praxo.run.id",
      "praxo.root_run.id",
      "praxo.parent_run.id",
      "praxo.action.id",
      "praxo.attempt.id",
    ]) {
      assert.equal(values[key], undefined);
    }
    for (const excluded of praxo.LIFECYCLE_PRIVACY_EXCLUDED) {
      assert.equal(values[excluded], undefined);
      assert.equal(values[`praxo.${excluded}`], undefined);
    }
  }
  assert.equal(attrs(run)["praxo.outcome"], "completed");
  assert.equal(attrs(run)["praxo.lifecycle.mode"], "lifecycle-v1");
  assert.equal(run.status.code, 1);
  const metricNames = observer.metrics.map((point) => point.name);
  for (const name of [
    "praxo.execution.runs",
    "praxo.execution.run.duration",
    "praxo.execution.attempts",
  ]) {
    assert.ok(metricNames.includes(name), name);
  }
  assert.ok(!metricNames.includes("praxo.execution.failures"));
  for (const point of observer.metrics) {
    for (const key of Object.keys(point.labels)) {
      assert.ok(
        ["outcome", "code", "category", "operation", "kind"].includes(key)
      );
    }
  }
  assert.equal(observer.activeCount, 0);
  await observer.flush();
  assert.equal(calls.length, 2);
  assert.equal(calls[0].url, "http://127.0.0.1:4318/v1/traces");
  assert.equal(calls[1].url, "http://127.0.0.1:4318/v1/metrics");
  const traces = JSON.parse(calls[0].body);
  const exported =
    traces.resourceSpans[0].scopeSpans[0].spans;
  assert.equal(exported.length, observer.spans.length);
  const metrics = JSON.parse(calls[1].body);
  const names =
    metrics.resourceMetrics[0].scopeMetrics[0].metrics.map(
      (metric) => metric.name
    );
  assert.ok(!names.includes("praxo.execution.failures"));
  assert.ok(!calls[0].body.includes("prompt"));
});

test("OTel lifecycle correlation opt-in and policy denied status", async () => {
  const observer = new praxo.Lifecycle({ includeCorrelationIds: true });
  const agent = makeAgent({
    observer,
    model: new ScriptModel({ toolCall: false }),
    policy: { authorize: () => ({ allowed: false, reason: "blocked" }) },
  });
  await assert.rejects(agent.run({ id: "session-1" }, "go"), praxo.PolicyDeniedError);
  const spans = byName(observer.spans);
  const run = spans["agent.run"][0];
  const values = attrs(run);
  assert.equal(values["praxo.outcome"], "policy-denied");
  assert.equal(values["praxo.session.id"], "session-1");
  assert.ok(values["praxo.run.id"]);
  assert.equal(run.status.code, 0);
  const policySpan = spans["policy.evaluate"][0];
  const policyValues = attrs(policySpan);
  assert.equal(policyValues["praxo.outcome"], "policy-denied");
  assert.equal(policyValues["praxo.error.code"], "AGENT_POLICY_DENIED");
  assert.equal(policyValues["praxo.error.category"], "governance");
  assert.equal(policySpan.status.code, 0);
});

test("OTel lifecycle failure status and attempt labels", async () => {
  const observer = new praxo.Lifecycle();
  const agent = makeAgent({
    observer,
    model: new ScriptModel({ toolCall: false, error: new Error("secret body") }),
  });
  await assert.rejects(agent.run({ id: "session-1" }, "go"), /secret body/);
  const spans = byName(observer.spans);
  assert.equal(spans["agent.run"][0].status.code, 2);
  assert.ok(!JSON.stringify(observer.spans).includes("secret body"));
  const attempt = spans["model.attempt"][0];
  assert.equal(attrs(attempt)["praxo.outcome"], "failed");
  assert.ok(attrs(attempt)["praxo.error.code"]);
  assert.equal(attempt.status.code, 2);
  assert.ok(
    observer.metrics.some(
      (point) =>
        point.name === "praxo.execution.attempts" &&
        point.labels.kind === "modelAttempt" &&
        point.labels.outcome === "failed"
    )
  );
});

test("OTel lifecycle links and W3C propagation fail closed", async () => {
  const link = {
    traceId: "11111111111111111111111111111111",
    spanId: "1111111111111111",
    flags: "01",
  };
  const observer = new praxo.Lifecycle({
    links: (event) => (event.kind === "run" ? [link] : []),
  });
  const agent = makeAgent({
    observer,
    model: new ScriptModel({ toolCall: false }),
  });
  await agent.run({ id: "session-1" }, "go");
  assert.equal(byName(observer.spans)["agent.run"][0].links[0].traceId, link.traceId);
  const propagator = new praxo.W3CPropagator();
  const remote = {
    traceId: "0123456789abcdef0123456789abcdef",
    spanId: "0123456789abcdef",
    flags: "01",
    tracestate: "vendor=value,other=two",
  };
  const headers = propagator.inject(remote);
  assert.equal(
    headers.traceparent,
    "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"
  );
  assert.equal(headers.tracestate, "vendor=value,other=two");
  assert.equal(headers.baggage, undefined);
  const extracted = propagator.extract({ ...headers, baggage: "tenant=secret" });
  assert.equal(extracted.traceId, remote.traceId);
  assert.equal(extracted.spanId, remote.spanId);
  assert.equal(extracted.tracestate, remote.tracestate);
  assert.deepEqual(propagator.inject(), {});
  propagator.use(headers, () => {
    assert.equal(praxo.currentTraceContext().traceId, remote.traceId);
  });
  assert.equal(praxo.currentTraceContext(), undefined);
  for (const bad of [
    { traceparent: "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01" },
    { traceparent: "00-" + "0".repeat(32) + "-0123456789abcdef-01" },
    {
      traceparent:
        "00-" + "0".repeat(31) + "1-" + "0".repeat(16) + "-01",
    },
    {
      traceparent: "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
      tracestate: "vendor=one,vendor=two",
    },
    { traceparent: "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01\n" },
  ]) {
    assert.throws(() => propagator.extract(bad), praxo.InvalidTraceParentError);
  }
});

test("OTel lifecycle deduplicates legacy event projection", async () => {
  const { calls, transport } = capture();
  const observer = new praxo.Lifecycle({ transport });
  const agent = makeAgent({ observer, events: observer });
  await agent.run({ id: "session-1" }, "go");
  await observer.flush();
  const traceBodies = calls
    .filter((call) => call.url.endsWith("/v1/traces"))
    .map((call) => call.body);
  assert.equal(traceBodies.length, 1);
  const names = new Set(
    JSON.parse(traceBodies[0]).resourceSpans[0].scopeSpans[0].spans.map(
      (span) => span.name
    )
  );
  assert.ok(!names.has("praxo.run.started"));
  assert.ok(!names.has("praxo.run.completed"));
  assert.ok(!names.has("praxo.tool.call"));
  assert.ok(names.has("agent.run"));
  const metricBodies = calls
    .filter((call) => call.url.endsWith("/v1/metrics"))
    .map((call) => call.body);
  const metricNames = new Set(
    JSON.parse(metricBodies[0]).resourceMetrics[0].scopeMetrics[0].metrics.map(
      (metric) => metric.name
    )
  );
  assert.ok(!metricNames.has("praxo.execution.failures"));
});

test("OTel lifecycle validates mode and failed flush", async () => {
  assert.throws(() => new praxo.Lifecycle({ mode: "legacy" }), praxo.PraxoError);
  const observer = new praxo.Lifecycle({
    transport: capture(503, "down").transport,
  });
  const agent = makeAgent({
    observer,
    model: new ScriptModel({ toolCall: false }),
  });
  await agent.run({ id: "session-1" }, "go");
  await assert.rejects(observer.flush(), praxo.PraxoError);
});
