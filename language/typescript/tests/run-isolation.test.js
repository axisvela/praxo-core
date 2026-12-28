const assert = require("node:assert/strict");
const test = require("node:test");
const { getEventListeners } = require("node:events");
const praxo = require("../dist");

function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
}

function response(content) {
  return { message: { role: "assistant", content } };
}

for (const finishFirst of ["a", "b"]) {
  test(`concurrent run signals, deadlines and outcomes are isolated (${finishFirst} finishes first)`, async t => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const admitted = { a: deferred(), b: deferred() };
    const policyRelease = { a: deferred(), b: deferred() };
    const started = { a: deferred(), b: deferred() };
    const release = { a: deferred(), b: deferred() };
    const signals = {};
    const events = [];
    const ledger = new praxo.MemoryOutcomeLedger();
    const agent = new praxo.Agent({
      model: { async generate(request) {
        const id = request.messages.at(-1).content;
        signals[id] = request.signal;
        started[id].resolve();
        await release[id].promise;
        return response(id);
      } },
      policy: { async authorize(action) {
        admitted[action.sessionId].resolve();
        await policyRelease[action.sessionId].promise;
        return { allowed: true };
      } },
      scope: { mode: "none" }, deadlineMs: 100,
      events: { async emit(event) { events.push(event); } }, outcomeLedger: ledger,
    });
    const collect = promise => promise.then(value => ({ value }), error => ({ error }));
    const a = collect(agent.run({ id: "a" }, "a"));
    await admitted.a.promise;
    t.mock.timers.tick(50);
    const b = collect(agent.run({ id: "b" }, "b"));
    await admitted.b.promise;
    policyRelease.a.resolve();
    await started.a.promise;
    policyRelease.b.resolve();
    await started.b.promise;
    const distinct = signals.a !== signals.b;
    if (finishFirst === "b") {
      release.b.resolve();
      await b;
    }
    t.mock.timers.tick(50);
    const onlyAAborted = signals.a.aborted && !signals.b.aborted;
    release.a.resolve();
    const resultA = await a;
    release.b.resolve();
    const resultB = await b;
    assert.equal(distinct, true);
    assert.equal(onlyAAborted, true);
    assert.ok(resultA.error instanceof praxo.DeadlineExceededError);
    assert.equal(resultB.value.output, "b");
    const records = ledger.allRecords();
    assert.equal(records.length, 2);
    assert.notEqual(records[0].runId, records[1].runId);
    assert.equal(records.find(item => item.sessionId === "a").reason, "AGENT_DEADLINE_EXCEEDED");
    assert.equal(records.find(item => item.sessionId === "b").state, "succeeded");
    assert.equal(events.some(item => item.sessionId === "a" && item.type === "run.completed"), false);
    assert.equal(praxo.deadlineExpired(), false);
  });
}

test("nested runs restore the outer signal without sharing it", async () => {
  const signals = {};
  let agent;
  agent = new praxo.Agent({
    model: { async generate(request) {
      const id = request.messages.at(-1).content;
      signals[id] = request.signal;
      if (id === "outer") {
        await agent.run({ id: "inner" }, "inner");
        return response("outer");
      }
      return response("inner");
    } },
    policy: { authorize: () => ({ allowed: true }) },
    scope: { mode: "none" }, deadlineMs: 60_000,
  });
  assert.equal((await agent.run({ id: "outer" }, "outer")).output, "outer");
  assert.notEqual(signals.inner, signals.outer);
});

test("a run cancelled during authorization never starts its model", async t => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const entered = deferred(), release = deferred();
  let calls = 0;
  const agent = new praxo.Agent({
    model: { async generate() { calls++; return response("late"); } },
    policy: { async authorize() {
      entered.resolve();
      await release.promise;
      return { allowed: true };
    } },
    scope: { mode: "none" }, deadlineMs: 100,
  });
  const running = agent.run({ id: "cancelled" }, "go").then(
    value => ({ value }), error => ({ error })
  );
  await entered.promise;
  t.mock.timers.tick(100);
  release.resolve();
  const result = await running;
  assert.ok(result.error instanceof praxo.DeadlineExceededError);
  assert.equal(calls, 0);
});

test("startup failure and parent cancellation release every run's listener", async () => {
  const parent = new AbortController();
  const started = { a: deferred(), b: deferred() };
  const release = deferred();
  let fail = true;
  const primary = new Error("startup failed");
  const agent = new praxo.Agent({
    model: { async generate(request) {
      started[request.messages.at(-1).content].resolve();
      await release.promise;
      return response("late");
    } },
    middleware: [{ beforeRun() { if (fail) throw primary; } }],
    policy: { authorize: () => ({ allowed: true }) },
    scope: { mode: "none" }, deadlineMs: 60_000, signal: parent.signal,
  });
  await assert.rejects(agent.run({ id: "failed" }, "failed"), error => error === primary);
  assert.equal(getEventListeners(parent.signal, "abort").length, 0);
  fail = false;
  const collect = promise => promise.then(value => ({ value }), error => ({ error }));
  const a = collect(agent.run({ id: "a" }, "a"));
  await started.a.promise;
  const b = collect(agent.run({ id: "b" }, "b"));
  await started.b.promise;
  assert.equal(getEventListeners(parent.signal, "abort").length, 2);
  parent.abort();
  release.resolve();
  assert.ok((await a).error instanceof praxo.AbortError);
  assert.ok((await b).error instanceof praxo.AbortError);
  assert.equal(getEventListeners(parent.signal, "abort").length, 0);
});
