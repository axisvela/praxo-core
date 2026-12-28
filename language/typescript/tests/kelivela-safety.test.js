const assert = require("node:assert/strict");
const test = require("node:test");
const praxo = require("../dist");
const adapter = require("../dist/adapters/kelivela");

const config = {
  endpoint: "http://127.0.0.1:18080", token: "fixture",
  templateId: "fixture", templateVersion: "1",
};

function fixture() {
  const calls = [];
  const client = {
    async createSandbox(key) { calls.push(["create", key]); return { id: "owned", state: "creating" }; },
    async waitSandbox() { throw new Error("ready failed"); },
    async closeSandbox(id, key) { calls.push(["close", id, key]); return { id, state: "closing" }; },
    async waitSandboxClosed(id) { calls.push(["confirm", id]); return { id, state: "closed" }; },
    async attachSandbox() { throw new Error("attach failed"); },
  };
  return { client, calls };
}

test("create ownership is cleaned up after readiness failure or a non-ready response", async () => {
  for (const fails of [true, false]) {
    const f = fixture();
    const primary = new Error("ready failed");
    f.client.waitSandbox = async () => {
      if (fails) throw primary;
      return { id: "owned", state: "failed" };
    };
    await assert.rejects(adapter.openSession(config, "create", f.client), error =>
      fails ? error === primary : error instanceof adapter.APIError);
    assert.deepEqual(f.calls.map(call => call[0]), ["create", "close", "confirm"]);
    assert.equal(f.calls[1][1], "owned");
    assert.ok(f.calls[1][2]);
  }
});

test("cleanup failure remains secondary to the original readiness error", async () => {
  for (const phase of ["closeSandbox", "waitSandboxClosed"]) {
    const f = fixture();
    const primary = new Error("ready failed");
    const cleanup = new Error("cleanup failed");
    f.client.waitSandbox = async () => { throw primary; };
    f.client[phase] = async () => { throw cleanup; };
    await assert.rejects(adapter.openSession(config, "create", f.client), error => {
      assert.equal(error, primary);
      assert.deepEqual(praxo.secondaryErrors(error), [cleanup]);
      return true;
    });
  }
});

test("cleanup timeout reports unknown without claiming the remote sandbox is closed", async t => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const f = fixture();
  const primary = new Error("ready failed");
  let started;
  const closing = new Promise(resolve => { started = resolve; });
  let finish;
  const pending = new Promise(resolve => { finish = resolve; });
  f.client.waitSandbox = async () => { throw primary; };
  f.client.closeSandbox = async id => {
    f.calls.push(["close", id]);
    started();
    return pending;
  };
  const outcome = adapter.openSession(config, "create", f.client).then(
    value => ({ value }), error => ({ error })
  );
  await closing;
  t.mock.timers.tick(30_000);
  const { error } = await outcome;
  finish({ id: "owned", state: "closing" });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(error, primary);
  assert.match(praxo.secondaryErrors(error)[0].message, /unknown.*timed out/);
  assert.equal(f.calls.some(call => call[0] === "confirm"), false);
});

test("a non-closed cleanup response is not accepted as confirmation", async () => {
  const f = fixture();
  f.client.waitSandboxClosed = async id => ({ id, state: "closing" });
  const session = new adapter.Session(f.client, { id: "owned", state: "ready" }, "destroy", 50);
  await assert.rejects(session.close(), error =>
    error instanceof adapter.APIError && /unknown/.test(error.message));
});

test("detach, create failure and failed attach do not destroy unowned resources", async () => {
  const detached = fixture();
  await assert.rejects(adapter.openSession({ ...config, cleanup: "detach" }, "create", detached.client));
  assert.deepEqual(detached.calls.map(call => call[0]), ["create"]);
  const uncreated = fixture();
  uncreated.client.createSandbox = async () => { throw new Error("create outcome unknown"); };
  await assert.rejects(adapter.openSession(config, "create", uncreated.client));
  assert.deepEqual(uncreated.calls, []);
  const borrowed = fixture();
  await assert.rejects(adapter.attachSession(config, "borrowed", borrowed.client));
  assert.deepEqual(borrowed.calls, []);
});

test("APIError is a normal error class", () => {
  const error = new adapter.APIError(400, "BAD", "message", { requestId: "r", operationId: "o" });
  assert.ok(error instanceof Error);
  assert.ok(error instanceof adapter.APIError);
  assert.equal(error.name, "APIError");
  assert.equal(error.status, 400);
  assert.equal(error.code, "BAD");
  assert.equal(error.requestId, "r");
  assert.equal(error.operationId, "o");
  assert.equal({ name: "APIError", status: 400, code: "BAD" } instanceof adapter.APIError, false);
});
