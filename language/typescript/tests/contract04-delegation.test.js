const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const api = require("../dist/contract04");
const vectors = JSON.parse(fs.readFileSync(path.resolve(__dirname, "../../../spec/contract-0.4.0/delegation.json")));
class PolicyError extends Error {}
const policy = (denied = [], error = false) => ({
  authorize: action => {
    if (error) throw new PolicyError("fixture");
    return { allowed: !denied.includes(action.toolName) };
  },
});
function traceRoot(config) {
  let effects = 0, modelCalls = 0;
  const tools = config.tools.map(name => ({ name, description: name, invoke: () => { effects++; return "ok"; } }));
  const root = api.newRoot({
    generate: async () => { modelCalls++; return { message: { role: "assistant", content: "done" } }; },
  }, tools, config.delegable, config.ceiling, policy(config.deniedTools, config.policyError),
  { ...config.limits, maxDepth: config.maxDepth });
  return { root, effects: () => effects, modelCalls: () => modelCalls };
}

test("17 shared delegation traces execute native public reservations and dispatch", async () => {
  assert.equal(vectors.cases.length, 17);
  for (const vector of vectors.cases) {
    const cfg = { ...vectors.root, ...vector.root, limits: { ...vectors.root.limits, ...vector.root?.limits } };
    const f = traceRoot(cfg), nodes = new Map([["root", f.root]]), reservations = new Map();
    for (const step of vector.steps) {
      let actual;
      try {
        const node = nodes.get(step.id);
        if (step.op === "launch") {
          const input = { prompt: "run", tools: step.tools };
          for (const name of ["depth", "limits", "allowNoPolicy"]) if (Object.hasOwn(step, name)) input[name] = step[name];
          const parsed = api.parseLaunch(JSON.stringify(input));
          const parent = nodes.get(step.parent);
          if (!parent) throw new api.DelegationError("parent-denied");
          nodes.set(step.id, parent.child(parsed.tools, policy(step.deniedTools)));
          actual = "admitted";
        } else if (step.op === "cancel") {
          node.cancel();
          actual = "cancelled";
        } else if (step.op === "reserve") {
          reservations.set(step.reservation, await node.reserve(step.unit, step.tool));
          actual = "reserved";
        } else if (step.op === "dispatch") {
          await reservations.get(step.reservation).dispatch();
          actual = "dispatched";
        } else if (step.op === "release") {
          reservations.get(step.reservation).release();
          actual = "released";
        } else if (step.op === "call") {
          await (await node.reserve(step.unit, step.tool)).dispatch();
          actual = "dispatched";
        } else assert.fail(step.op);
      } catch (error) {
        if (error instanceof api.DelegationError) actual = error.reason;
        else if (error instanceof PolicyError) actual = "policy-error";
        else throw error;
      }
      assert.equal(actual, step.expect, `${vector.id}: ${JSON.stringify(step)}`);
    }
    assert.equal(f.effects(), vector.expect.effects, vector.id);
    assert.deepEqual(f.root.usage(), vector.expect.consumed, vector.id);
    f.root.cancel();
  }
});

test("atomic concurrent reservation and final policy reauthorization", async () => {
  let allowed = true, effects = 0;
  const root = api.newRoot({ generate: async () => ({ message: { role: "assistant", content: "ok" } }) },
    [{ name: "read", description: "", invoke: () => { effects++; } }], ["read"], ["read"],
    { authorize: async () => ({ allowed }) }, { childRuns: 1, modelCalls: 1, toolCalls: 1, maxDepth: 1 });
  const attempts = await Promise.allSettled(Array.from({ length: 16 }, () => root.reserve("toolCalls", "read")));
  const ready = attempts.filter(item => item.status === "fulfilled");
  assert.equal(ready.length, 1);
  assert.equal(effects, 0);
  allowed = false;
  await assert.rejects(ready[0].value.dispatch(), error => error.reason === "policy-denied");
  allowed = true;
  await (await root.reserve("toolCalls", "read")).dispatch();
  assert.equal(effects, 1);
  await assert.rejects(root.reserve("toolCalls", "read"), error => error.reason === "budget-denied");
  root.cancel();
});

test("queued cancellation and opaque handle ownership do not refund admission", async () => {
  let unblock, calls = 0;
  const root = api.newRoot({ generate: async () => {
    calls++;
    await new Promise(resolve => { unblock = resolve; });
    return { message: { role: "assistant", content: "done" } };
  } }, [], [], [], policy(), { childRuns: 2, modelCalls: 2, toolCalls: 0, maxDepth: 1 });
  const manager = new api.DelegationManager(root, 1, 4);
  const first = manager.launch(manager.root, "first", []);
  await new Promise(resolve => setImmediate(resolve));
  const second = manager.launch(manager.root, "second", []);
  manager.cancel(second);
  assert.equal((await manager.wait(second)).status, "canceled");
  assert.throws(() => manager.launch(manager.root, "third", []), error => error.reason === "budget-denied");
  assert.throws(() => manager.cancel({ id: first.id }), error => error.reason === "parent-denied");
  assert.equal(await manager.close(10), false);
  assert.equal(calls, 1);
  unblock();
  assert.equal((await manager.wait(first)).status, "canceled");
  assert.equal(await manager.close(), true);
  assert.deepEqual(root.usage(), { childRuns: 2, modelCalls: 1, toolCalls: 0 });
});

test("frozen root limits/scopes, input envelopes and policy mutation fail closed", async () => {
  const limits = { childRuns: 1, modelCalls: 2, toolCalls: 1, maxDepth: 1 };
  const tools = [{ name: "read", description: "", invoke: () => assert.fail("not dispatched") }];
  const root = api.newRoot({ generate: async () => ({ message: { role: "assistant", content: "done" } }) },
    tools, ["read"], ["read"], { authorize: action => {
      if (action.arguments) action.arguments.value = "changed";
      return { allowed: true };
    } }, limits);
  limits.childRuns = 100;
  tools.push({ name: "write", description: "", invoke() {} });
  assert.throws(() => root.child(["write"]), error => error.reason === "scope-denied");
  root.child([]);
  assert.throws(() => root.child([]), error => error.reason === "budget-denied");
  await assert.rejects(root.reserve("toolCalls", "read", { value: "initial" }), error => error.reason === "policy-denied");
  assert.equal(root.usage().toolCalls, 0);
  for (const raw of [
    '{"prompt":"x","prompt":"y","tools":[]}', '{"prompt":"x","tools":[],"unknown":1}',
    '{"prompt":"x","tools":[],"limits":{}}',
  ]) assert.throws(() => api.parseLaunch(raw), api.DelegationError);
  for (const raw of [
    '{"childRuns":true,"modelCalls":0,"toolCalls":0,"maxDepth":1}',
    '{"childRuns":1,"modelCalls":0,"toolCalls":0,"maxDepth":1,"x":0}',
  ]) assert.throws(() => api.parseLimits(raw), api.DelegationError);
  root.cancel();
});

test("two real child Agents share one tool budget under concurrent workers", async () => {
  let effects = 0;
  const root = api.newRoot({ generate: async request => {
    if (request.messages.some(item => item.role === "tool")) {
      return { message: { role: "assistant", content: "done" } };
    }
    return { message: { role: "assistant", toolCalls: [{ id: "r1", name: "read", arguments: {} }] } };
  } }, [{ name: "read", description: "read", invoke: async () => {
    effects++;
    await new Promise(resolve => setImmediate(resolve));
    return "ok";
  } }], ["read"], ["read"], policy(), { childRuns: 2, modelCalls: 4, toolCalls: 1, maxDepth: 1 });
  const manager = new api.DelegationManager(root, 2, 4);
  const children = [manager.launch(manager.root, "one", ["read"]), manager.launch(manager.root, "two", ["read"])];
  const results = await Promise.all(children.map(child => manager.wait(child)));
  assert.ok(results.some(item => item.status === "completed"));
  assert.equal(effects, 1);
  assert.equal(root.usage().childRuns, 2);
  assert.equal(root.usage().toolCalls, 1);
  assert.equal(await manager.close(), true);
});

test("queue-full rejection does not consume admission and cancelled queued work never starts", async () => {
  let calls = 0;
  const root = api.newRoot({ generate: async () => { calls++; assert.fail("queued work ran"); } },
    [], [], [], policy(), { childRuns: 2, modelCalls: 1, toolCalls: 0, maxDepth: 1 });
  const manager = new api.DelegationManager(root, 1, 1);
  const first = manager.launch(manager.root, "first", []);
  assert.throws(() => manager.launch(manager.root, "full", []), error => error.reason === "queue-full");
  assert.equal(root.usage().childRuns, 1);
  manager.cancel(first);
  assert.equal((await manager.wait(first)).status, "canceled");
  assert.equal(await manager.close(), true);
  assert.equal(calls, 0);
});
