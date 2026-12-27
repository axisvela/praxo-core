const assert = require("node:assert/strict");
const test = require("node:test");
const api = require("../dist/contract04");

function definition() {
  return {
    apiVersion: "praxo.config/v1", contractVersion: "0.4.0",
    agent: {
      model: { adapter: "fixture", model: "fixture" },
      governance: { policy: { mode: "required", binding: "policy.read.v1" }, toolScope: { mode: "none" } },
    },
    mcpServers: [
      { id: "first.v1", binding: "mcp.first.v1", transport: "host-bound", capabilities: ["tools.call"] },
      { id: "second.v1", binding: "mcp.second.v1", transport: "host-bound", capabilities: ["tools.call"] },
    ],
  };
}
function base(log) {
  return {
    model: () => { log.push("model"); return { generate: async () => ({ message: { role: "assistant", content: "ok" } }) }; },
    tool: () => { throw new Error(); },
    policy: () => ({ authorize: () => ({ allowed: true }) }),
    mcpPlanner: (id, binding) => ({
      binding: { id, binding, capabilities: ["tools.call"] },
      open: async () => { log.push(`open:${id}`); return { close: () => log.push(`close:${id}`) }; },
    }),
  };
}
const tick = () => new Promise(resolve => setImmediate(resolve));

test("all MCP identities preflight before model factories or transport opens", async () => {
  const log = [], bindings = base(log), plan = bindings.mcpPlanner;
  bindings.mcpPlanner = (id, binding) => {
    const item = plan(id, binding);
    if (id === "second.v1") item.binding.id = "wrong.v1";
    return item;
  };
  await assert.rejects(api.load(JSON.stringify(definition()), { bindings }), api.ConfigurationError);
  assert.deepEqual(log, []);
});

test("owned cleanup is reverse, idempotent; borrowed transports are untouched", async () => {
  const log = [];
  const result = await api.load(JSON.stringify(definition()), { bindings: base(log) });
  await result.report.release();
  await result.report.release();
  assert.deepEqual(log, ["model", "open:first.v1", "open:second.v1", "close:second.v1", "close:first.v1"]);
  const bindings = base(log);
  delete bindings.mcpPlanner;
  bindings.mcpServers = Object.fromEntries(definition().mcpServers.map(server => [server.binding, {
    id: server.id, binding: server.binding, capabilities: ["tools.call"], value: { close: () => assert.fail("borrowed") },
  }]));
  await (await api.load(JSON.stringify(definition()), { bindings })).report.release();
});

test("late transport acquisition after timeout is still closed", async () => {
  const log = [], bindings = base(log);
  let resolve;
  bindings.mcpPlanner = (id, binding) => ({
    binding: { id, binding, capabilities: ["tools.call"] },
    open: () => new Promise(done => { resolve = done; }),
  });
  await assert.rejects(api.load(JSON.stringify(definition()), {
    bindings, openTimeoutMs: 10, cleanupTimeoutMs: 10,
  }), error => error.diagnostics.some(item => item.code === "CONFIG_CLEANUP_INCOMPLETE"));
  resolve({ close: () => log.push("late-close") });
  await tick();
  assert.deepEqual(log, ["model", "late-close"]);
});

test("extension verify precedes all installs and activation failures clean partial resources", async () => {
  for (const mode of ["verify", "activate", "success"]) {
    const log = [], bindings = base(log), doc = definition();
    doc.extensions = [{ id: "example.first.v1" }, { id: "example.second.v1" }];
    bindings.extensionInstaller = {
      plan: id => ({ id }),
      verify: plan => { if (mode === "verify" && plan.id === "example.second.v1") throw new Error("secret"); },
      install: plan => { log.push(`install:${plan.id}`); return { id: plan.id }; },
      activate: value => { if (mode === "activate" && value.id === "example.second.v1") throw new Error("secret"); },
      cleanup: value => log.push(`cleanup:${value.id}`),
    };
    if (mode === "success") {
      const result = await api.load(JSON.stringify(doc), { bindings });
      await result.report.release();
    } else {
      await assert.rejects(api.load(JSON.stringify(doc), { bindings }), error =>
        !error.message.includes("secret") && error.diagnostics[0].code === "CONFIG_EXTENSION_UNRESOLVED");
    }
    if (mode === "verify") assert.deepEqual(log, []);
    else assert.deepEqual(log.slice(-4), [
      "cleanup:example.second.v1", "cleanup:example.first.v1", "close:second.v1", "close:first.v1",
    ]);
  }
});

test("cancelled preparation has zero effects and late abort retains cleanup ownership", async () => {
  const log = [], controller = new AbortController();
  controller.abort();
  await assert.rejects(api.load(JSON.stringify(definition()), {
    bindings: base(log), signal: controller.signal,
  }), api.PortableConfigError);
  assert.deepEqual(log, []);
});

test("cleanup errors remain secondary and open-time cancellation closes late partial resources", async () => {
  const log = [], bindings = base(log), doc = definition();
  let finish;
  const controller = new AbortController();
  bindings.mcpPlanner = (id, binding) => ({
    binding: { id, binding, capabilities: ["tools.call"] },
    open: () => new Promise(resolve => {
      finish = resolve;
      controller.abort();
    }),
  });
  await assert.rejects(api.load(JSON.stringify(doc), {
    bindings, signal: controller.signal, cleanupTimeoutMs: 10,
  }), error => error.diagnostics[0].code === "CONFIG_BINDING_UNRESOLVED" &&
    error.diagnostics.some(item => item.code === "CONFIG_CLEANUP_INCOMPLETE"));
  finish({ close: () => log.push("late-close") });
  await tick();
  assert.deepEqual(log, ["model", "late-close"]);
  const broken = base([]);
  const original = broken.mcpPlanner;
  broken.mcpPlanner = (id, binding) => {
    const plan = original(id, binding);
    plan.open = () => ({ close: () => { throw new Error("secret close detail"); } });
    return plan;
  };
  broken.extensionInstaller = {
    plan: id => ({ id }), verify: () => true, install: () => { throw new Error("secret install detail"); },
    activate() {}, cleanup() {},
  };
  doc.extensions = [{ id: "example.fail.v1" }];
  await assert.rejects(api.load(JSON.stringify(doc), { bindings: broken }), error =>
    error.diagnostics[0].code === "CONFIG_EXTENSION_UNRESOLVED" &&
    error.diagnostics.some(item => item.code === "CONFIG_CLEANUP_FAILED") &&
    !JSON.stringify(error.diagnostics).includes("secret"));
});
