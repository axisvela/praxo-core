const assert = require("node:assert/strict");
const path = require("node:path");

const praxo = require("@axisvela/praxo-core");
const pkg = require("@axisvela/praxo-core/package.json");

class ToolCallingModel {
  constructor(toolName, args, onRequest) {
    this.toolName = toolName;
    this.args = args;
    this.onRequest = onRequest;
    this.step = 0;
  }

  async generate(request) {
    if (this.onRequest) {
      this.onRequest(request);
    }
    this.step += 1;
    if (this.step === 1) {
      return {
        message: {
          role: "assistant",
          content: "",
          toolCalls: [{ id: "call-1", name: this.toolName, arguments: this.args }],
        },
      };
    }
    return { message: { role: "assistant", content: "done" } };
  }
}

const allowPolicy = {
  authorize: () => ({ allowed: true }),
};

function toolRegistry(name, onInvoke) {
  const tools = new praxo.Registry();
  tools.register(new praxo.FuncTool(name, name, onInvoke));
  return tools;
}

async function checkGovernedDefaults() {
  let allowedEffects = 0;
  const allowTools = toolRegistry("echo", (args) => {
    allowedEffects += 1;
    return args;
  });
  const allowAgent = new praxo.Agent({
    model: new ToolCallingModel("echo", { text: "hi" }),
    tools: allowTools,
    policy: allowPolicy,
    scope: { mode: "named", names: ["echo"] },
  });
  const allowResult = await allowAgent.run({ id: "installed-allow" }, "hello");
  assert.equal(allowResult.output, "done");
  assert.equal(allowedEffects, 1, "allowed call must run exactly once");

  assert.throws(
    () =>
      new praxo.Agent({
        model: new ToolCallingModel("echo", {}),
        tools: allowTools,
        scope: { mode: "none" },
      }),
    /policy required/
  );
  assert.throws(
    () =>
      new praxo.Agent({
        model: new ToolCallingModel("echo", {}),
        tools: allowTools,
        policy: allowPolicy,
      }),
    /explicit tool scope required/
  );
}

async function checkDeniedToolHasNoEffect() {
  let deniedEffects = 0;
  const denyTools = toolRegistry("blocked", (args) => {
    deniedEffects += 1;
    return args;
  });
  const authorizations = [];
  const denyModel = new ToolCallingModel("blocked", {});
  const denyAgent = new praxo.Agent({
    model: denyModel,
    tools: denyTools,
    scope: { mode: "named", names: ["blocked"] },
    policy: {
      authorize: (action) => {
        authorizations.push(action.kind);
        return action.kind === "tool.invoke"
          ? { allowed: false, reason: "blocked by policy" }
          : { allowed: true };
      },
    },
  });
  await assert.rejects(
    () => denyAgent.run({ id: "installed-deny" }, "hello"),
    (error) => error.code === "AGENT_POLICY_DENIED"
  );
  assert.equal(deniedEffects, 0, "denied call must produce zero effects");
  assert.equal(denyModel.step, 1, "tool authorization must be exercised");
  assert.deepEqual(authorizations, ["model.generate", "tool.invoke"]);
}

async function checkNoneScopeExposesNoTools() {
  let hiddenEffects = 0;
  let advertised = null;
  const hiddenTools = toolRegistry("hidden", () => {
    hiddenEffects += 1;
    return "unexpected";
  });
  const agent = new praxo.Agent({
    model: new ToolCallingModel("hidden", {}, (request) => {
      advertised = request.tools;
    }),
    tools: hiddenTools,
    policy: allowPolicy,
    scope: { mode: "none" },
  });
  await assert.rejects(
    () => agent.run({ id: "installed-none" }, "hello"),
    /not allowed/
  );
  assert.deepEqual(advertised, [], "None scope must not advertise tools");
  assert.equal(hiddenEffects, 0, "None scope must produce zero effects");
}

async function checkKelivelaOptionalAdapter() {
  const kelivela = require("@axisvela/praxo-core/dist/adapters/kelivela");
  let closed = 0;
  const fakeClient = {
    async createSandbox() {
      return { id: "sbx-smoke", state: "creating" };
    },
    async waitSandbox(id) {
      return { id, state: "ready" };
    },
    async closeSandbox(id) {
      closed++;
      return { id, state: "closed" };
    },
    async waitSandboxClosed(id) {
      return { id, state: "closed" };
    },
  };
  const session = await kelivela.openSession(
    {
      endpoint: "https://kelivela.invalid",
      token: "smoke",
      templateId: "base",
      templateVersion: "1",
    },
    "smoke-open",
    fakeClient
  );
  assert.equal(session.id, "sbx-smoke");
  assert.equal(session.tools().length, 5);
  await session.close();
  assert.equal(closed, 1);
  const primary = new Error("readiness failed");
  fakeClient.waitSandbox = async () => { throw primary; };
  await assert.rejects(kelivela.openSession({
    endpoint: "https://kelivela.invalid", token: "smoke",
    templateId: "base", templateVersion: "1",
  }, "failed-open", fakeClient), error => error === primary);
  assert.equal(closed, 2);
  assert.ok(new kelivela.APIError(400, "BAD", "fixture") instanceof kelivela.APIError);
}

async function checkMalformedDecisionsHaveNoEffect() {
  for (const result of [null, {}, { allowed: "false" }, { allowed: 1 }]) {
    let effects = 0;
    const agent = new praxo.Agent({
      model: new ToolCallingModel("echo", {}),
      tools: toolRegistry("echo", () => { effects++; }),
      scope: { mode: "named", names: ["echo"] },
      policy: { authorize: action =>
        action.kind === "tool.invoke" ? result : { allowed: true } },
    });
    await assert.rejects(agent.run({ id: "malformed" }, "go"), praxo.PolicyError);
    assert.equal(effects, 0);
  }
}

async function checkCancellationWaitsForExit() {
  let entered, release;
  const started = new Promise(resolve => { entered = resolve; });
  const gate = new Promise(resolve => { release = resolve; });
  const root = praxo.contract04.newRoot({
    async generate() {
      entered();
      await gate;
      return { message: { role: "assistant", content: "late" } };
    },
  }, [], [], [], { authorize: () => ({ allowed: true }) },
  { childRuns: 2, modelCalls: 2, toolCalls: 0, maxDepth: 1 });
  const manager = new praxo.contract04.DelegationManager(root, 1, 4);
  const handle = manager.launch(manager.root, "go", []);
  await started;
  try {
    manager.cancel(handle);
    const outcome = await manager.wait(handle, 1).then(
      value => ({ value }), error => ({ error })
    );
    release();
    const final = await manager.wait(handle, 1000);
    assert.ok(outcome.error, "cancel must not claim runner exit");
    assert.equal(final.status, "canceled");
    assert.equal(final.output, "");
    assert.equal(await manager.close(1000), true);
  } finally {
    release();
    await manager.close(1000);
  }
}

async function main() {
  assert.equal(pkg.name, "@axisvela/praxo-core");
  assert.equal(pkg.license, "MIT");
  assert.equal(praxo.SDK_VERSION, pkg.version);
  assert.equal(praxo.SPEC_VERSION, "0.5.0");
  assert.equal(typeof praxo.contract04, "object");
  assert.equal(praxo.contract04.SPEC_VERSION, "0.4.0");
  assert.equal(
    praxo.contract04.load,
    require("@axisvela/praxo-core/dist/contract04").load
  );
  const resolved = require.resolve("@axisvela/praxo-core");
  const expected = process.env.PRAXO_CONSUMER_ROOT;
  if (expected) {
    assert.ok(
      resolved.startsWith(path.resolve(expected) + path.sep),
      `resolved outside consumer: ${resolved}`
    );
  }

  assert.equal(praxo.currentCorrelation(), undefined);
  await checkGovernedDefaults();
  await checkDeniedToolHasNoEffect();
  await checkNoneScopeExposesNoTools();
  await checkMalformedDecisionsHaveNoEffect();
  await checkKelivelaOptionalAdapter();
  await checkCancellationWaitsForExit();
  console.log(`installed package smoke passed: ${resolved}`);
}

main().catch((error) => {
  console.error(`installed package smoke failed: ${error.message}`);
  process.exitCode = 1;
});
