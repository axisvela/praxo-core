const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

class ScriptModel {
  constructor(responses) {
    this.responses = [...responses];
    this.requests = [];
  }

  async generate(request) {
    this.requests.push(request);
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
    return args;
  }
}

class VersionedTool {
  constructor(name, version) {
    this.name = name;
    this.description = version;
    this.version = version;
    this.calls = [];
  }

  spec() {
    return {
      name: this.name,
      description: this.version,
      parameters: { type: "object" },
    };
  }

  async invoke(args) {
    this.calls.push(args);
    return this.version;
  }
}

function registry(...names) {
  const tools = new praxo.Registry();
  const tracked = {};
  for (const name of names) {
    const tool = new RecordingTool(name);
    tracked[name] = tool;
    tools.register(tool);
  }
  return { tools, tracked };
}

function allowPolicy() {
  return { async authorize() { return { allowed: true }; } };
}

function content(text) {
  return { message: { role: "assistant", content: text, toolCalls: [] } };
}

function toolCall(name) {
  return {
    message: {
      role: "assistant",
      content: "",
      toolCalls: [{ id: "c1", name, arguments: { value: "x" } }],
    },
  };
}

test("governed requires policy", () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      scope: { mode: "none" },
    })
  );
});

test("governed requires scope", () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      policy: allowPolicy(),
    })
  );
});

test("policy opt-out is independent", async () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      allowNoPolicy: true,
    })
  );
  const agent = new praxo.Agent({
    model: new ScriptModel([content("ok")]),
    governed: true,
    allowNoPolicy: true,
    scope: { mode: "none" },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "ok");
});

test("none scope exposes no tools", async () => {
  const { tools, tracked } = registry("echo");
  const agent = new praxo.Agent({
    model: new ScriptModel([toolCall("echo")]),
    tools,
    governed: true,
    policy: allowPolicy(),
    scope: { mode: "none" },
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"));
  assert.deepEqual(tracked.echo.calls, []);
});

test("named scope filters tools", async () => {
  const { tools, tracked } = registry("echo", "other");
  const agent = new praxo.Agent({
    model: new ScriptModel([toolCall("echo"), content("final")]),
    tools,
    governed: true,
    policy: allowPolicy(),
    scope: { mode: "named", names: ["echo"] },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "final");
  assert.equal(tracked.echo.calls.length, 1);
  assert.deepEqual(tracked.other.calls, []);
});

test("named scope rejects unregistered tools", () => {
  const { tools } = registry("echo");
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      tools,
      governed: true,
      policy: allowPolicy(),
      scope: { mode: "named", names: ["missing"] },
    })
  );
});

test("all-registered snapshot is frozen", async () => {
  const { tools, tracked } = registry("echo");
  const agent = new praxo.Agent({
    model: new ScriptModel([toolCall("late")]),
    tools,
    governed: true,
    policy: allowPolicy(),
    scope: { mode: "all-registered" },
  });
  const late = new RecordingTool("late");
  tools.register(late);
  assert.deepEqual([...agent.governedTools], ["echo"]);
  assert.equal(agent.governedTools.has("late"), false);
  await assert.rejects(agent.run({ id: "s1" }, "go"), /tool late is not allowed/);
  assert.deepEqual(agent.options.model.requests[0].tools.map((spec) => spec.name), ["echo"]);
  assert.deepEqual(late.calls, []);
  assert.deepEqual(tracked.echo.calls, []);
});

test("governed binds tool instances at assembly", async () => {
  for (const scope of [
    { mode: "named", names: ["echo"] },
    { mode: "all-registered" },
  ]) {
    const original = new VersionedTool("echo", "original");
    const replacement = new VersionedTool("echo", "replacement");
    const tools = new praxo.Registry();
    tools.register(original);
    const model = new ScriptModel([toolCall("echo"), content("done")]);
    const agent = new praxo.Agent({
      model,
      tools,
      governed: true,
      policy: allowPolicy(),
      scope,
    });
    tools.register(replacement);
    const result = await agent.run({ id: "s1" }, "go");
    assert.equal(result.output, "done");
    assert.equal(model.requests[0].tools[0].description, "original");
    assert.equal(original.calls.length, 1);
    assert.deepEqual(replacement.calls, []);
  }
});

test("legacy and scope conflict", () => {
  const { tools } = registry("echo");
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      tools,
      governed: true,
      policy: allowPolicy(),
      allowedTools: ["echo"],
      scope: { mode: "named", names: ["echo"] },
    })
  );
});

test("policy conflict", () => {
  assert.throws(() =>
    new praxo.Agent({
      model: new ScriptModel([content("ok")]),
      governed: true,
      requirePolicy: true,
      allowNoPolicy: true,
      scope: { mode: "none" },
    })
  );
});

test("default is governed", () => {
  assert.throws(() =>
    new praxo.Agent({ model: new ScriptModel([content("ok")]) })
  );
});

test("legacy option restores permissive", async () => {
  const agent = new praxo.Agent({
    legacy: true,
    model: new ScriptModel([content("ok")]),
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "ok");
});

for (const entry of [{}, { legacy: true }, { governed: false }]) {
  for (const duringModel of [false, true]) {
    test(`original options cannot remove policy ${JSON.stringify(entry)} callback=${duringModel}`, async () => {
      const { tools, tracked } = registry("echo");
      const actions = [];
      const policy = {
        async authorize(action) {
          actions.push(action.kind);
          return { allowed: action.kind !== "tool.invoke", reason: "tool denied" };
        },
      };
      const options = {
        model: new ScriptModel([toolCall("echo"), content("bypassed")]),
        tools,
        policy,
        scope: { mode: "named", names: ["echo"] },
        ...entry,
      };
      function mutate() {
        delete options.policy;
        options.allowNoPolicy = true;
        options.legacy = true;
        options.governed = false;
        options.scope.names.length = 0;
        options.scope.mode = "all-registered";
      }
      if (duringModel) options.middleware = [{ beforeModel: mutate }];
      const agent = new praxo.Agent(options);
      if (!duringModel) mutate();
      assert.notEqual(agent.options, options);
      assert.equal(agent.options.model, options.model);
      assert.equal(agent.options.tools, tools);
      assert.equal(agent.options.policy, policy);
      await assert.rejects(agent.run({ id: "s1" }, "go"), praxo.PolicyDeniedError);
      assert.deepEqual(actions, ["model.generate", "tool.invoke"]);
      assert.deepEqual(tracked.echo.calls, []);
    });
  }
}

for (const entry of ["named", "allowed", "legacy", "ungoverned"]) {
  test(`original scope lists cannot widen access ${entry}`, async () => {
    const { tools, tracked } = registry("echo", "other");
    const names = ["echo"];
    const options = {
      model: new ScriptModel([toolCall("other"), content("bypassed")]),
      tools,
      policy: allowPolicy(),
      scope: entry === "named" ? { mode: "named", names } : undefined,
      allowedTools: entry !== "named" ? names : undefined,
      legacy: entry === "legacy",
      governed: entry !== "ungoverned",
    };
    const agent = new praxo.Agent(options);
    names.length = 0;
    names.push("other");
    await assert.rejects(agent.run({ id: "s1" }, "go"), /tool other is not allowed/);
    assert.deepEqual(options.model.requests[0].tools.map((spec) => spec.name), ["echo"]);
    assert.deepEqual(tracked.echo.calls, []);
    assert.deepEqual(tracked.other.calls, []);
  });
}

test("original interrupt and configuration containers are owned", async () => {
  const { tools, tracked } = registry("echo");
  const options = {
    model: new ScriptModel([toolCall("echo"), content("bypassed")]),
    tools,
    policy: allowPolicy(),
    scope: { mode: "named", names: ["echo"] },
    interruptOn: ["echo"],
    onInterrupt: () => false,
    responseFormat: { schema: { required: ["value"] } },
    context: new praxo.ContextBudget(1000),
    memoryFiles: [],
    modelMiddleware: [],
    allowedTools: [],
  };
  options.middleware = [{
    beforeModel() {
      options.interruptOn.length = 0;
      options.onInterrupt = () => true;
      options.responseFormat.schema.required.length = 0;
      options.context.maxTokens = 0;
    },
  }];
  const agent = new praxo.Agent(options);
  options.middleware.length = 0;
  for (const name of ["memoryFiles", "middleware", "modelMiddleware", "allowedTools", "interruptOn"]) {
    assert.notEqual(agent.options[name], options[name]);
  }
  await assert.rejects(agent.run({ id: "s1" }, "go"), praxo.ApprovalDeniedError);
  assert.deepEqual(agent.options.responseFormat.schema, { required: ["value"] });
  assert.equal(agent.options.context.maxTokens, 1000);
  assert.deepEqual(tracked.echo.calls, []);
});

for (const entry of [{}, { legacy: true }, { governed: false }]) {
  for (const duringModel of [false, true]) {
    test(`public options cannot remove policy ${JSON.stringify(entry)} callback=${duringModel}`, async () => {
      const { tools, tracked } = registry("echo");
      const actions = [];
      const policy = {
        async authorize(action) {
          actions.push(action.kind);
          return { allowed: action.kind !== "tool.invoke", reason: "tool denied" };
        },
      };
      function mutate() {
        agent.options.policy = undefined;
        agent.options.allowNoPolicy = true;
        agent.options.requirePolicy = false;
        agent.options.legacy = true;
        agent.options.governed = false;
      }
      const model = new ScriptModel([toolCall("echo"), content("bypassed")]);
      const agent = new praxo.Agent({
        model,
        tools,
        policy,
        scope: { mode: "named", names: ["echo"] },
        middleware: duringModel ? [{ beforeModel: mutate }] : [],
        ...entry,
      });
      assert.equal(agent.options.model, model);
      assert.equal(agent.options.tools, tools);
      assert.equal(agent.options.policy, policy);
      if (!duringModel) mutate();
      await assert.rejects(agent.run({ id: "s1" }, "go"), praxo.PolicyDeniedError);
      assert.equal(agent.options.policy, undefined);
      assert.deepEqual(actions, ["model.generate", "tool.invoke"]);
      assert.deepEqual(tracked.echo.calls, []);
    });
  }
}

for (const entry of ["named", "allowed", "legacy", "ungoverned"]) {
  for (const duringModel of [false, true]) {
    test(`public options cannot widen scope ${entry} callback=${duringModel}`, async () => {
      const { tools, tracked } = registry("echo", "other");
      function mutate() {
        agent.options.allowedTools.length = 0;
        agent.options.allowedTools = ["other"];
        if (agent.options.scope) {
          agent.options.scope.names.push("other");
          agent.options.scope.mode = "all-registered";
        }
        agent.options.allowNoPolicy = true;
        agent.options.requireToolScope = false;
        agent.options.governed = false;
        agent.options.legacy = true;
      }
      const model = new ScriptModel([toolCall("other"), content("bypassed")]);
      const agent = new praxo.Agent({
        model,
        tools,
        policy: allowPolicy(),
        scope: entry === "named" ? { mode: "named", names: ["echo"] } : undefined,
        allowedTools: entry !== "named" ? ["echo"] : [],
        legacy: entry === "legacy",
        governed: entry !== "ungoverned",
        middleware: duringModel ? [{ beforeModel: mutate }] : [],
      });
      if (!duringModel) mutate();
      await assert.rejects(agent.run({ id: "s1" }, "go"), /tool other is not allowed/);
      assert.deepEqual(model.requests[0].tools.map((spec) => spec.name), ["echo"]);
      assert.deepEqual(tracked.echo.calls, []);
      assert.deepEqual(tracked.other.calls, []);
    });
  }
}

test("public configuration does not share execution containers", async () => {
  const { tools, tracked } = registry("echo");
  function mutate() {
    agent.options.interruptOn.length = 0;
    agent.options.onInterrupt = () => true;
    agent.options.responseFormat.schema.required.length = 0;
    agent.options.context.maxTokens = 0;
    agent.options.middleware.length = 0;
    agent.options.modelMiddleware.length = 0;
  }
  const model = new ScriptModel([toolCall("echo"), content("bypassed")]);
  const agent = new praxo.Agent({
    model,
    tools,
    policy: allowPolicy(),
    scope: { mode: "named", names: ["echo"] },
    interruptOn: ["echo"],
    onInterrupt: () => false,
    responseFormat: { schema: { required: ["value"] } },
    context: new praxo.ContextBudget(1000),
    middleware: [{ beforeModel: mutate }],
    modelMiddleware: [],
  });
  await assert.rejects(agent.run({ id: "s1" }, "go"), praxo.ApprovalDeniedError);
  assert.deepEqual(model.requests[0].responseFormat.schema, { required: ["value"] });
  assert.deepEqual(tracked.echo.calls, []);
});
