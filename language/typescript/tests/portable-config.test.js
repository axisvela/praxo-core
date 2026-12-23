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

function makeBindings({
  model, tools = {}, policy, capabilities = [], extensions = {}, extensionInstaller,
}) {
  return {
    model: () => model,
    tool: (name) => {
      if (!(name in tools)) throw new Error("unknown tool");
      return tools[name];
    },
    policy: policy ? () => policy : undefined,
    capabilities,
    extensions,
    extensionInstaller,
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

test("package validator matches the shared MCP manifest", () => {
  const manifest = JSON.parse(
    fs.readFileSync(path.join(PROPOSAL, "fixtures", "mcp-manifest.json"), "utf8")
  );
  for (const item of manifest.cases) {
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

test("strict numeric profile rejects nested overflow", () => {
  const manifest = JSON.parse(
    fs.readFileSync(path.join(PROPOSAL, "strict-numeric", "manifest.json"), "utf8")
  );
  for (const item of manifest.cases) {
    const diagnostics = portable.validateFile(path.join(PROPOSAL, item.file), {
      allowNoPolicy: Boolean(item.allowNoPolicy),
    });
    for (const expected of item.expect) {
      assert.ok(
        codes(diagnostics).has(`${expected.stage}/${expected.code}`),
        `${item.file}: ${JSON.stringify(diagnostics)}`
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

test("rejects an unsupported contract version", () => {
  const data = read("example.catalog-read.json").toString().replace('"0.3.0"', '"9.9.9"');
  assert.throws(
    () =>
      portable.load(data, {
        bindings: makeBindings({
          model: new ScriptModel([content("done")]),
          tools: { "catalog.lookup": new RecordingTool("catalog.lookup") },
          policy: allowPolicy,
          capabilities: ["final-tool-reauthorization"],
        }),
      }),
    (error) =>
      error instanceof portable.PortableConfigError &&
      error.diagnostics.some((item) => item.code === "CONFIG_CONTRACT_UNSUPPORTED")
  );
});

test("default maxSteps respects the host ceiling before binding", () => {
  const document = JSON.parse(read("example.catalog-read.json").toString());
  delete document.agent.limits;
  let calls = 0;
  const bindings = {
    model: () => {
      calls += 1;
      return new ScriptModel([content("done")]);
    },
    tool: (name) => new RecordingTool(name),
    policy: () => allowPolicy,
    capabilities: ["final-tool-reauthorization"],
  };
  assert.throws(
    () => portable.load(JSON.stringify(document), { bindings, maxStepsCeiling: 4 }),
    (error) =>
      error instanceof portable.PortableConfigError &&
      error.diagnostics.some((item) => item.code === "CONFIG_LIMIT_EXCEEDS_CEILING")
  );
  assert.equal(calls, 0);
});

test("model hints are forwarded to the host binder", () => {
  let seen;
  const bindings = {
    model: () => new ScriptModel([content("done")]),
    modelWithHints: (adapter, name, hints) => {
      seen = { adapter, name, hints };
      return new ScriptModel([content("done")]);
    },
    tool: (name) => new RecordingTool(name),
    policy: () => allowPolicy,
    capabilities: ["final-tool-reauthorization"],
  };
  portable.load(read("example.catalog-read.json"), { bindings });
  assert.deepEqual(seen, {
    adapter: "openai-compatible",
    name: "example-model",
    hints: {
      baseUrl: "https://models.example.com/v1",
      credentialEnv: "PRAXO_API_KEY",
      timeoutMs: 30000,
    },
  });
});

test("extension installer follows plan-install-activate order", () => {
  const events = [];
  const installer = {
    plan(id) {
      events.push(`plan:${id}`);
      return { id, version: "1.0.0", digest: "sha256:test" };
    },
    install(plan) {
      events.push(`install:${plan.id}`);
      return plan.id;
    },
    activate(installed) {
      events.push(`activate:${installed}`);
    },
  };
  const { report } = portable.loadWithReport(read("valid/with-extensions.json"), {
    bindings: makeBindings({
      model: new ScriptModel([content("done")]),
      policy: allowPolicy,
      extensionInstaller: installer,
    }),
  });
  assert.deepEqual(report.extensions, [
    "middleware.pii-redaction.v1",
    "memory.vector.v1",
  ]);
  assert.deepEqual(events, [
    "plan:middleware.pii-redaction.v1",
    "plan:memory.vector.v1",
    "install:middleware.pii-redaction.v1",
    "activate:middleware.pii-redaction.v1",
    "install:memory.vector.v1",
    "activate:memory.vector.v1",
  ]);
});

test("failed extension runs cleanup without replacing the primary error", () => {
  for (const mode of ["install", "activate"]) {
    for (const cleanupError of [false, true]) {
      const events = [];
      const installer = {
        plan: (id) => ({ id }),
        install(plan) {
          events.push(`install:${plan.id}`);
          if (mode === "install" && plan.id === "memory.vector.v1") {
            throw new Error("install failed");
          }
          return plan.id;
        },
        activate(installed) {
          events.push(`activate:${installed}`);
          if (mode === "activate" && installed === "memory.vector.v1") {
            throw new Error("activate failed");
          }
        },
        cleanup(installed) {
          events.push(`cleanup:${installed}`);
          if (cleanupError) throw new Error("cleanup failed");
        },
      };
      assert.throws(
        () => portable.loadWithReport(read("valid/with-extensions.json"), {
          bindings: makeBindings({
            model: new ScriptModel([content("done")]),
            policy: allowPolicy,
            extensionInstaller: installer,
          }),
        }),
        (error) => error instanceof portable.PortableConfigError &&
          error.diagnostics.some((item) => item.code === "CONFIG_EXTENSION_UNRESOLVED")
      );
      assert.ok(events.includes("cleanup:middleware.pii-redaction.v1"),
        `${mode}/${cleanupError}: ${events}`);
      if (mode === "activate") {
        assert.ok(events.includes("cleanup:memory.vector.v1"), events.join(","));
      }
    }
  }
});

test("input size and nesting depth are bounded", () => {
  const tooLarge = " ".repeat(portable.MAX_INPUT_BYTES + 1);
  assert.ok(portable.validate(tooLarge).some((item) => item.code === "CONFIG_JSON_TOO_LARGE"));
  const deep = '{"agent":' + "[".repeat(portable.MAX_DEPTH) + "]".repeat(portable.MAX_DEPTH) + "}";
  assert.ok(portable.validate(deep).some((item) => item.code === "CONFIG_JSON_TOO_DEEP"));
});

test("missing bindings reject before extension installation", () => {
  const document = JSON.parse(read("example.catalog-read.json"));
  document.extensions = [{ id: "middleware.pii-redaction.v1" }];
  for (const missing of ["model", "tool", "policy"]) {
    const effects = [];
    const bindings = {
      model: () => new ScriptModel([content("done")]),
      tool: (name) => new RecordingTool(name),
      policy: () => allowPolicy,
      capabilities: ["final-tool-reauthorization"],
      extensionInstaller: {
        plan: (id) => ({ id }),
        install: (plan) => { effects.push("install"); return plan; },
        activate: () => effects.push("activate"),
      },
    };
    bindings[missing] = () => undefined;
    assert.throws(() => portable.load(JSON.stringify(document), { bindings }),
      (error) => error instanceof portable.PortableConfigError &&
        error.diagnostics.some((item) => item.code === "CONFIG_BINDING_UNRESOLVED"));
    assert.deepEqual(effects, [], missing);
  }
});

test("later required extension rejects before any extension effects", () => {
  const document = JSON.parse(read("valid/with-extensions.json"));
  document.extensions[1].required = true;
  for (const mode of ["installer", "resolver", "mismatched-plan"]) {
    const effects = [];
    const bindings = makeBindings({
      model: new ScriptModel([content("done")]), policy: allowPolicy,
      extensions: { "middleware.pii-redaction.v1": () => effects.push("resolve") },
    });
    if (mode !== "resolver") bindings.extensionInstaller = {
      plan(id) {
        if (id === "memory.vector.v1") {
          if (mode === "mismatched-plan") return { id: "wrong.id.v1" };
          throw new Error("unsupported");
        }
        return { id };
      },
      install: (plan) => { effects.push("install"); return plan; },
      activate: () => effects.push("activate"),
    };
    assert.throws(() => portable.load(JSON.stringify(document), { bindings }), portable.PortableConfigError);
    assert.deepEqual(effects, [], mode);
  }
});

test("MCP server binding resolves required and skips optional unresolved", () => {
  const binding = {
    id: "calendar.calendar-read.v1",
    binding: "calendar.remote.v1",
    capabilities: ["tools.list", "tools.call"],
    value: { connected: true },
  };
  const { report } = portable.loadWithReport(read("valid/with-mcp-servers.json"), {
    bindings: {
      ...makeBindings({
        model: new ScriptModel([content("done")]),
        tools: { "catalog.lookup": new RecordingTool("catalog.lookup") },
        policy: allowPolicy,
        capabilities: ["final-tool-reauthorization"],
      }),
      mcpServers: { "calendar.remote.v1": binding },
    },
  });
  assert.deepEqual(report.mcpServers, ["calendar.calendar-read.v1"]);
  assert.deepEqual(report.skippedMcpServers, []);

  assert.throws(
    () => portable.load(read("valid/with-mcp-servers.json"), {
      bindings: makeBindings({
        model: new ScriptModel([content("done")]),
        tools: { "catalog.lookup": new RecordingTool("catalog.lookup") },
        policy: allowPolicy,
        capabilities: ["final-tool-reauthorization"],
      }),
    }),
    (error) => error instanceof portable.PortableConfigError &&
      error.diagnostics.some((item) => item.code === "CONFIG_BINDING_UNRESOLVED")
  );

  const document = JSON.parse(read("valid/with-mcp-servers.json"));
  document.mcpServers[0].required = false;
  const optional = portable.loadWithReport(JSON.stringify(document), {
    bindings: makeBindings({
      model: new ScriptModel([content("done")]),
      tools: { "catalog.lookup": new RecordingTool("catalog.lookup") },
      policy: allowPolicy,
      capabilities: ["final-tool-reauthorization"],
    }),
  });
  assert.deepEqual(optional.report.mcpServers, []);
  assert.deepEqual(optional.report.skippedMcpServers, ["calendar.calendar-read.v1"]);
});

test("MCP capability mismatch rejects required and skips optional", () => {
  const base = {
    model: new ScriptModel([content("done")]),
    tools: { "catalog.lookup": new RecordingTool("catalog.lookup") },
    policy: allowPolicy,
    capabilities: ["final-tool-reauthorization"],
  };
  const binding = {
    id: "calendar.calendar-read.v1",
    binding: "calendar.remote.v1",
    capabilities: ["tools.list"],
  };
  assert.throws(
    () => portable.load(read("valid/with-mcp-servers.json"), {
      bindings: { ...makeBindings(base), mcpServers: { "calendar.remote.v1": binding } },
    }),
    (error) => error instanceof portable.PortableConfigError &&
      error.diagnostics.some((item) => item.code === "CONFIG_BINDING_UNRESOLVED")
  );
});

test("nested nonfinite numbers reject before binding", () => {
  const document = JSON.parse(read("valid/with-extensions.json"));
  document.extensions[0].config = { nested: [{ value: 1234567 }] };
  for (const number of ["1e999", "-1e999", "NaN", "Infinity", "-Infinity"]) {
    const data = JSON.stringify(document).replace("1234567", number);
    assert.deepEqual([...codes(portable.validate(data))], ["parse/CONFIG_JSON_INVALID"]);
    const calls = [];
    assert.throws(() => portable.load(data, { bindings: {
      model: () => calls.push("model"), tool: () => calls.push("tool"),
    } }), portable.PortableConfigError);
    assert.deepEqual(calls, []);
  }
  assert.deepEqual(portable.validate(JSON.stringify(document).replace("1234567", "1e100")), []);
});
