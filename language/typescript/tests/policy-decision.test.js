const assert = require("node:assert/strict");
const test = require("node:test");
const praxo = require("../dist");
const delegation = require("../dist/contract04");

const malformed = [
  null, undefined, false, true, 1, "false", {}, [],
  { allowed: "false" }, { allowed: "true" }, { allowed: 1 },
  { allowed: 0 }, { allowed: null }, { allowed: {} },
  { allowed: true, reason: {} },
  Object.assign(new Error("not a decision"), { allowed: true }),
  Object.assign([], { allowed: true }),
];

function response(calls = []) {
  return { message: { role: "assistant", content: "done", toolCalls: calls } };
}

function fixture(policy, overrides = {}) {
  let effects = 0;
  let generations = 0;
  const tools = new praxo.Registry();
  tools.register(new praxo.FuncTool("echo", "echo", () => { effects++; return "ok"; }));
  const agent = new praxo.Agent({
    model: { async generate(request) {
      generations++;
      return response(request.messages.some(item => item.role === "tool") ? [] : [
        { id: "call", name: "echo", arguments: { text: "original" } },
      ]);
    } },
    tools, policy, scope: { mode: "named", names: ["echo"] }, ...overrides,
  });
  return { agent, effects: () => effects, generations: () => generations };
}

for (const legacy of [false, true]) {
  test(`malformed policy results stop model and tool dispatch (legacy=${legacy})`, async () => {
    for (const decision of malformed) {
      for (const kind of ["model.generate", "tool.invoke"]) {
        const f = fixture(new praxo.FuncHook(action =>
          action.kind === kind ? decision : { allowed: true }
        ), { legacy });
        await assert.rejects(f.agent.run({ id: "strict" }, "go"), praxo.PolicyError);
        assert.equal(f.effects(), 0);
        assert.equal(f.generations(), kind === "model.generate" ? 0 : 1);
      }
    }
  });
}

test("valid policy denial and policy exceptions retain their distinct errors", async () => {
  const denied = fixture(new praxo.FuncHook(() => ({ allowed: false, reason: "no" })));
  await assert.rejects(denied.agent.run({ id: "denied" }, "go"), praxo.PolicyDeniedError);
  assert.equal(denied.effects(), 0);
  const failure = new Error("policy unavailable");
  const failing = fixture(new praxo.FuncHook(() => { throw failure; }));
  await assert.rejects(failing.agent.run({ id: "error" }, "go"), error => error === failure);
  assert.equal(failing.generations(), 0);
  const allowed = fixture(new praxo.FuncHook(() => ({ allowed: true })));
  assert.equal((await allowed.agent.run({ id: "allowed" }, "go")).output, "done");
  assert.equal(allowed.effects(), 1);
});

test("malformed final authorization cannot dispatch middleware or HITL edited calls", async () => {
  for (const edit of ["middleware", "hitl"]) {
    const f = fixture(new praxo.FuncHook(action =>
      action.arguments?.text === "changed" ? { allowed: "false" } : { allowed: true }
    ), edit === "middleware" ? {
      middleware: [{ beforeTool(item) { item.call.arguments.text = "changed"; } }],
    } : {
      interruptOn: ["echo"],
      onInterruptDecision() {
        return { action: praxo.INTERRUPT_EDIT, arguments: { text: "changed" } };
      },
    });
    await assert.rejects(f.agent.run({ id: edit }, "go"), praxo.PolicyError);
    assert.equal(f.effects(), 0);
  }
});

test("contract04 rejects malformed decisions at reservation and final dispatch", async () => {
  for (const decision of malformed) {
    for (const final of [false, true]) {
      let effects = 0;
      let result = { allowed: true };
      const root = delegation.newRoot({ async generate() { return response(); } },
        [{ name: "echo", description: "", invoke() { effects++; } }],
        ["echo"], ["echo"], { authorize: () => result },
        { childRuns: 1, modelCalls: 1, toolCalls: 1, maxDepth: 1 });
      try {
        let pending;
        if (final) pending = await root.reserve("toolCalls", "echo");
        result = decision;
        await assert.rejects(async () => {
          if (final) await pending.dispatch();
          else await root.reserve("toolCalls", "echo");
        });
        assert.equal(effects, 0);
        assert.equal(root.usage().toolCalls, 0);
        result = { allowed: true };
        await (await root.reserve("toolCalls", "echo")).dispatch();
        assert.equal(effects, 1);
      } finally {
        root.cancel();
        await root.drain();
      }
    }
  }
});
