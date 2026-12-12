const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const praxo = require("../dist");
const portable = require("../dist/portableconfig.js");

const PROPOSAL = path.join(__dirname, "..", "..", "..", "spec", "proposals", "portable-config");
const MANIFEST = JSON.parse(
  fs.readFileSync(path.join(PROPOSAL, "fixtures", "manifest.json"), "utf8")
);

function codes(diagnostics) {
  return new Set(diagnostics.map((item) => `${item.stage}/${item.code}`));
}

class ScriptModel {
  constructor(responses) {
    this.responses = responses.slice();
  }

  async generate() {
    return this.responses.shift();
  }
}

class RecordingTool {
  constructor(name) {
    this.name = name;
    this.description = name;
    this.calls = [];
  }

  async invoke(args) {
    this.calls.push(args);
    return { ok: true };
  }
}

const allowPolicy = { authorize: () => ({ allowed: true }) };
const denyToolPolicy = {
  authorize: (action) => ({ allowed: action.kind !== "tool.invoke", reason: "tool denied" }),
};

function content(text) {
  return { message: { role: "assistant", content: text } };
}

function toolCall(name) {
  return {
    message: {
      role: "assistant",
      toolCalls: [{ id: "c1", name, arguments: { value: "x" } }],
    },
  };
}

function makeBindings({ model, tools = {}, policy, capabilities = [], extensions = {} }) {
  return {
    model: () => model,
    tool: (name) => {
      if (!(name in tools)) throw new Error("unknown tool");
      return tools[name];
    },
    policy: policy ? () => policy : undefined,
    capabilities,
    extensions,
  };
}

function read(name) {
  return fs.readFileSync(path.join(PROPOSAL, name));
}

test("package validator matches the shared manifest", () => {
  for (const item of MANIFEST.cases) {
    const diagnostics = portable.validateFile(path.join(PROPOSAL, item.file), {
      allowNoPolicy: Boolean(item.hostAllowNoPolicy),
    });
    assert.equal(diagnostics.length === 0, item.valid, JSON.stringify(diagnostics));
    for (const expected of item.expect ?? []) {
      assert.ok(
        codes(diagnostics).has(`${expected.stage}/${expected.code}`),
        JSON.stringify(diagnostics)
      );
    }
  }
});

test("load executes a declared tool once", async () => {
  const tool = new RecordingTool("catalog.lookup");
  const agent = portable.load(read("example.catalog-read.json"), {
    bindings: makeBindings({
      model: new ScriptModel([toolCall("catalog.lookup"), content("done")]),
      tools: { "catalog.lookup": tool },
      policy: allowPolicy,
      capabilities: ["final-tool-reauthorization"],
    }),
  });
  const result = await agent.run({ id: "s" }, "go");
  assert.equal(result.output, "done");
  assert.equal(tool.calls.length, 1);
});

test("policy denial has zero tool effects", async () => {
  const tool = new RecordingTool("catalog.lookup");
  const agent = portable.load(read("example.catalog-read.json"), {
    bindings: makeBindings({
      model: new ScriptModel([toolCall("catalog.lookup"), content("done")]),
      tools: { "catalog.lookup": tool },
      policy: denyToolPolicy,
      capabilities: ["final-tool-reauthorization"],
    }),
  });
  await assert.rejects(agent.run({ id: "s" }, "go"), praxo.PolicyDeniedError);
  assert.equal(tool.calls.length, 0);
});

test("required extension rejects without a host binding", () => {
  assert.throws(
    () =>
      portable.load(read("valid/with-extensions.json"), {
        bindings: makeBindings({ model: new ScriptModel([content("done")]), policy: allowPolicy }),
      }),
    (error) =>
      error instanceof portable.PortableConfigError &&
      error.diagnostics.some((item) => item.code === "CONFIG_EXTENSION_UNSUPPORTED")
  );
});

test("optional extension is skipped", () => {
  const { report } = portable.loadWithReport(read("valid/with-extensions.json"), {
    bindings: makeBindings({
      model: new ScriptModel([content("done")]),
      policy: allowPolicy,
      extensions: { "middleware.pii-redaction.v1": (config) => config },
    }),
  });
  assert.deepEqual(report.extensions, ["middleware.pii-redaction.v1"]);
  assert.deepEqual(report.skippedExtensions, ["memory.vector.v1"]);
});

test("required extension resolves", () => {
  const { report } = portable.loadWithReport(read("valid/with-extensions.json"), {
    bindings: makeBindings({
      model: new ScriptModel([content("done")]),
      policy: allowPolicy,
      extensions: {
        "middleware.pii-redaction.v1": (config) => config,
        "memory.vector.v1": (config) => config,
      },
    }),
  });
  assert.deepEqual(report.skippedExtensions, []);
  assert.ok(report.extensions.includes("memory.vector.v1"));
});
