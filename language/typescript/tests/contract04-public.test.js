const assert = require("node:assert/strict");
const test = require("node:test");
const api = require("../dist/contract04");
const rootApi = require("../dist");
const pkg = require("../package.json");
const { PolicyDeniedError } = require("../dist/errors");

function definition() {
  return {
    apiVersion: "praxo.config/v1", contractVersion: "0.4.0",
    agent: {
      model: { adapter: "fixture", model: "fixture" },
      governance: {
        policy: { mode: "required", binding: "policy.read.v1" }, toolScope: { mode: "named", names: ["read"] },
      },
      tools: [{ name: "read", binding: "tool.read.v1" }], requirements: ["final-tool-reauthorization"],
    },
  };
}

test("package root contract04 namespace matches submodule and runs governed host", async () => {
  assert.equal(rootApi.SPEC_VERSION, "0.4.0");
  assert.equal(rootApi.SDK_VERSION, pkg.version);
  assert.equal(typeof rootApi.contract04, "object");
  assert.equal(rootApi.contract04.SPEC_VERSION, "0.4.0");
  assert.equal(rootApi.contract04.load, api.load);
  assert.equal(rootApi.contract04.buildHost, api.buildHost);
  assert.equal(rootApi.contract04.newRoot, api.newRoot);
  assert.equal(rootApi.contract04.parseLimits, api.parseLimits);
  assert.equal(rootApi.contract04.DelegationManager, api.DelegationManager);

  const host = await rootApi.contract04.buildHost(JSON.stringify(definition()), {
    bindings: {
      model: () => ({
        generate: async (request) =>
          request.messages.some((message) => message.role === "tool")
            ? { message: { role: "assistant", content: "done" } }
            : { message: { role: "assistant", toolCalls: [{ id: "r1", name: "read", arguments: {} }] } },
      }),
      tool: () => ({ name: "read", description: "read", invoke: () => "ok" }),
      policy: () => ({ authorize: () => ({ allowed: true }) }),
      capabilities: ["final-tool-reauthorization"],
    },
    limits: { childRuns: 1, modelCalls: 4, toolCalls: 1, maxDepth: 1 },
    delegable: ["read"], ceiling: ["read"], workers: 1, capacity: 4,
  });
  try {
    assert.equal((await host.agent.run({ id: "root-ns-main" }, "run")).output, "done");
  } finally {
    assert.equal(await host.close(), true);
  }
});

test("contract04 public host drives real main and child Agent allow/deny paths", async () => {
  for (const allowed of [true, false]) {
    let effects = 0, factories = 0, calls = 0;
    const host = await api.buildHost(JSON.stringify(definition()), {
      bindings: {
        model: () => {
          factories++;
          return { generate: async request => {
            calls++;
            if (request.messages.some(message => message.role === "tool")) {
              return { message: { role: "assistant", content: "done" } };
            }
            return { message: { role: "assistant", toolCalls: [{ id: "r1", name: "read", arguments: {} }] } };
          } };
        },
        tool: (name, binding) => {
          assert.equal(name, "read");
          assert.equal(binding, "tool.read.v1");
          return { name, description: "read", invoke: () => { effects++; return "ok"; } };
        },
        policy: () => ({ authorize: () => ({ allowed }) }),
        capabilities: ["final-tool-reauthorization"],
      },
      limits: { childRuns: 1, modelCalls: 4, toolCalls: 1, maxDepth: 1 },
      delegable: ["read"], ceiling: ["read"], workers: 1, capacity: 4,
    });
    try {
      assert.match(host.revision, /^[a-f0-9]{64}$/);
      if (allowed) assert.equal((await host.agent.run({ id: "main" }, "run")).output, "done");
      else await assert.rejects(host.agent.run({ id: "main" }, "run"), PolicyDeniedError);
      const child = host.launchChild(host.rootHandle, '{"prompt":"run","tools":["read"]}');
      if (allowed) assert.equal(await host.waitChild(child), "done");
      else await assert.rejects(host.waitChild(child), /did not complete/);
      assert.equal(effects, allowed ? 2 : 0);
      assert.equal(calls, allowed ? 4 : 0);
      assert.equal(factories, 1);
      for (const input of [
        '{"prompt":"widen","tools":["write"]}', '{"prompt":"reset","tools":[],"limits":{}}',
        '{"prompt":"exhausted","tools":["read"]}',
      ]) assert.throws(() => host.launchChild(host.rootHandle, input), api.DelegationError);
    } finally { assert.equal(await host.close(), true); }
  }
});

test("host snapshots dependencies and delegation options before asynchronous resource preparation", async () => {
  let resume, effects = 0;
  const source = { generate: async request => request.messages.some(item => item.role === "tool")
    ? { message: { role: "assistant", content: "done" } }
    : { message: { role: "assistant", toolCalls: [{ id: "r1", name: "read", arguments: {} }] } } };
  const tool = { name: "read", description: "read", invoke: () => { effects++; return "ok"; } };
  const policy = { authorize: () => ({ allowed: true }) };
  const doc = definition();
  doc.mcpServers = [{ id: "read.v1", binding: "mcp.read.v1", transport: "host-bound" }];
  const options = {
    bindings: {
      model: () => source, tool: () => tool, policy: () => policy, capabilities: ["final-tool-reauthorization"],
      mcpPlanner: (id, binding) => ({
        binding: { id, binding }, open: () => new Promise(resolve => { resume = resolve; }),
      }),
    },
    limits: { childRuns: 1, modelCalls: 4, toolCalls: 1, maxDepth: 1 },
    delegable: [], ceiling: ["read"], workers: 1, capacity: 4,
  };
  const pending = api.buildHost(JSON.stringify(doc), options);
  await new Promise(resolve => setImmediate(resolve));
  options.delegable.push("read");
  options.limits.childRuns = 100;
  source.generate = () => assert.fail("model rebound");
  tool.invoke = () => assert.fail("tool rebound");
  policy.authorize = () => ({ allowed: false });
  resume({ close() {} });
  const host = await pending;
  try {
    assert.equal((await host.agent.run({ id: "frozen" }, "run")).output, "done");
    assert.equal(effects, 1);
    assert.throws(() => host.launchChild(host.rootHandle, '{"prompt":"read","tools":["read"]}'),
      error => error.reason === "scope-denied");
  } finally { assert.equal(await host.close(), true); }
});
