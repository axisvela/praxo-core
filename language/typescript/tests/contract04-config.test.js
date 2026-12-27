const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const api = require("../dist/contract04");
const legacy = require("../dist/portableconfig");

const spec = path.resolve(__dirname, "../../../spec");
const allow = { authorize: () => ({ allowed: true }) };
const content = () => ({ message: { role: "assistant", content: "done" } });
function fixture(document, capabilities) {
  let factories = 0, calls = 0;
  const bindings = {
    model: () => { factories++; return { generate: async () => { calls++; return content(); } }; },
    tool: name => ({ name, description: name, invoke: () => "ok" }),
    policy: () => allow,
    capabilities: capabilities ?? document?.agent?.requirements ?? ["final-tool-reauthorization"],
    extensionInstaller: {
      plan: id => ({ id, version: "1.0.0", digest: "sha256:fixture" }),
      verify: () => true, install: plan => ({ id: plan.id }),
      activate: () => {}, cleanup: () => {},
    },
    mcpServers: Object.fromEntries((Array.isArray(document?.mcpServers) ? document.mcpServers : [])
      .filter(item => item && typeof item.binding === "string").map(item => [item.binding, {
        id: item.id, binding: item.binding, capabilities: item.capabilities ?? [],
      }])),
  };
  return { bindings, factories: () => factories, calls: () => calls };
}
const read = file => fs.readFileSync(path.join(spec, file));

test("contract04 public loader consumes all 40 version-isolated config cases", async () => {
  const manifest = JSON.parse(read("contract-0.4.0/config-manifest.json"));
  assert.equal(manifest.cases.length, 40);
  for (const item of manifest.cases) {
    const raw = Buffer.from(read(`portable-config/${item.file}`).toString("latin1")
      .replaceAll('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"'), "latin1");
    let doc;
    try { doc = JSON.parse(raw.toString("utf8")); } catch { doc = {}; }
    const f = fixture(doc);
    let rejected = false;
    try {
      const result = await api.load(raw, { bindings: f.bindings, allowNoPolicy: !!item.hostAllowNoPolicy });
      assert.equal(item.valid, true, `${item.file}: accepted invalid case`);
      assert.equal(await result.agent.run({ id: item.file }, "run").then(r => r.output), "done");
      assert.deepEqual(await result.report.release(), []);
    } catch (error) {
      if (!(error instanceof api.PortableConfigError)) throw error;
      rejected = true;
      assert.equal(item.valid, false, `${item.file}: ${JSON.stringify(error.diagnostics)}`);
      const actual = new Set(error.diagnostics.map(d => `${d.stage}/${d.code}`));
      for (const expected of item.expect) assert.ok(actual.has(`${expected.stage}/${expected.code}`), item.file);
      assert.equal(f.factories(), 0);
    }
    assert.equal(rejected, !item.valid, item.file);
  }
});

test("contract04 public loader consumes eight MCP configuration scenarios", async () => {
  const vectors = JSON.parse(read("contract-0.4.0/configuration.json"));
  assert.equal(vectors.cases.length, 8);
  const decisions = {
    CONFIG_CONTRACT_UNSUPPORTED: "contract-denied", CONFIG_CAPABILITY_UNSUPPORTED: "capability-denied",
    CONFIG_BINDING_UNRESOLVED: "binding-denied", CONFIG_SCHEMA_INVALID: "schema-denied",
  };
  for (const item of vectors.cases) {
    const doc = structuredClone(vectors.document);
    if (item.required !== undefined) doc.mcpServers[0].required = item.required;
    if (item.inlineCommand) doc.mcpServers[0].command = item.inlineCommand;
    const f = fixture(doc, item.hostCapabilities);
    const instance = structuredClone(vectors.binding);
    if (item.bindings === "mismatched") instance.id = "wrong.v1";
    if (item.bindings === "missing-capability") instance.capabilities = ["tools.list"];
    f.bindings.mcpServers = item.bindings === "absent" ? {} : { [instance.binding]: instance };
    let actual;
    try {
      const options = { bindings: f.bindings };
      const result = item.installedContract === "0.3.0"
        ? legacy.loadWithReport(JSON.stringify(doc), options) : await api.load(JSON.stringify(doc), options);
      actual = { decision: "accepted", skipped: result.report.skippedMcpServers };
      assert.equal(f.calls(), 0);
      assert.equal((await result.agent.run({ id: item.id }, "run")).output, "done");
      await result.report.release();
    } catch (error) {
      assert.ok(error instanceof api.PortableConfigError);
      actual = { decision: decisions[error.diagnostics[0].code], skipped: [] };
      assert.equal(f.factories(), 0);
    }
    assert.deepEqual(actual, item.expect, item.id);
  }
});

test("legacy and contract04 version routes remain isolated", async () => {
  const old = read("portable-config/example.catalog-read.json").toString();
  const current = old.replaceAll('"contractVersion": "0.3.0"', '"contractVersion": "0.4.0"');
  const f = fixture(JSON.parse(old));
  assert.ok(legacy.loadWithReport(old, { bindings: f.bindings }).agent);
  assert.throws(() => legacy.loadWithReport(current, { bindings: f.bindings }), api.PortableConfigError);
  await assert.rejects(api.load(old, { bindings: f.bindings }), api.PortableConfigError);
  const result = await api.load(current, { bindings: f.bindings });
  assert.match(result.report.revision, /^[a-f0-9]{64}$/);
  await result.report.release();
});

module.exports = { fixture, spec };
