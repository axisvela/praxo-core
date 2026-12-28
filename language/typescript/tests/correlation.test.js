const assert = require("node:assert/strict");
const test = require("node:test");
const praxo = require("../dist");

function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
}

function response(content) {
  return { message: { role: "assistant", content } };
}

class RecordingModel {
  constructor({ child, toolCall } = {}) {
    this.child = child;
    this.toolCall = toolCall;
    this.seen = [];
    this.afterChild = [];
  }

  async generate(request) {
    this.seen.push(praxo.currentCorrelation());
    if (this.child) {
      await this.child.run({ id: "child-session" }, "child");
      this.afterChild.push(praxo.currentCorrelation());
    }
    if (this.toolCall && !request.messages.some(message => message.role === "tool")) {
      return {
        message: {
          role: "assistant",
          content: "",
          toolCalls: [{ id: "c1", name: "echo", arguments: { text: "hi" } }],
        },
      };
    }
    return response("done");
  }
}

test("correlation is visible to policy, middleware, model and tool and nested runs are linked", async () => {
  assert.equal(praxo.currentCorrelation(), undefined);
  const childModel = new RecordingModel();
  const child = new praxo.Agent({
    model: childModel,
    policy: { authorize: () => ({ allowed: true }) },
    scope: { mode: "none" },
  });
  const parentModel = new RecordingModel({ child });
  const policySeen = [];
  const middlewareSeen = [];
  const parent = new praxo.Agent({
    model: parentModel,
    policy: {
      authorize: action => {
        policySeen.push(praxo.currentCorrelation());
        return { allowed: true };
      },
    },
    middleware: [{ beforeRun: () => { middlewareSeen.push(praxo.currentCorrelation()); } }],
    scope: { mode: "none" },
  });
  const result = await parent.run({ id: "parent-session" }, "go");
  assert.equal(praxo.currentCorrelation(), undefined);
  const parentCorrelation = parentModel.seen[0];
  assert.equal(parentCorrelation.runId, result.runId);
  assert.equal(parentCorrelation.rootRunId, result.runId);
  assert.equal(parentCorrelation.parentRunId, "");
  assert.equal(parentCorrelation.sessionId, "parent-session");
  assert.ok(policySeen.length > 0 && policySeen.every(item => item === parentCorrelation));
  assert.deepEqual(middlewareSeen, [parentCorrelation]);
  assert.deepEqual(parentModel.afterChild, [parentCorrelation]);
  const childCorrelation = childModel.seen[0];
  assert.notEqual(childCorrelation.runId, parentCorrelation.runId);
  assert.equal(childCorrelation.rootRunId, parentCorrelation.runId);
  assert.equal(childCorrelation.parentRunId, parentCorrelation.runId);
  assert.equal(childCorrelation.sessionId, "child-session");
});

test("correlation is visible during tool invocation and final authorization", async () => {
  const seenTools = [];
  const seenPolicy = [];
  const tools = new praxo.Registry();
  tools.register(new praxo.FuncTool("echo", "echo", args => {
    seenTools.push(praxo.currentCorrelation());
    return args;
  }));
  const model = new RecordingModel({ toolCall: true });
  const agent = new praxo.Agent({
    model,
    tools,
    policy: {
      authorize: action => {
        seenPolicy.push([action.kind, praxo.currentCorrelation()]);
        return { allowed: true };
      },
    },
    scope: { mode: "named", names: ["echo"] },
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.ok(seenTools.length === 1 && seenTools[0] === model.seen[0]);
  assert.ok(seenPolicy.length > 0 && seenPolicy.every(item => item[1] === model.seen[0]));
  assert.equal(result.runId, model.seen[0].runId);
});

test("concurrent runs do not share correlation", async () => {
  const started = [deferred(), deferred()];
  const release = deferred();
  const models = [0, 1].map(index => ({
    seen: [],
    async generate() {
      this.seen.push(praxo.currentCorrelation());
      started[index].resolve();
      if (index === 0) await release.promise;
      return response("done");
    },
  }));
  const agents = models.map(model => new praxo.Agent({
    model,
    policy: { authorize: () => ({ allowed: true }) },
    scope: { mode: "none" },
  }));
  const first = agents[0].run({ id: "a" }, "go");
  await started[0].promise;
  const second = agents[1].run({ id: "b" }, "go");
  await started[1].promise;
  release.resolve();
  const [a, b] = await Promise.all([first, second]);
  assert.notEqual(a.runId, b.runId);
  assert.notEqual(models[0].seen[0].runId, models[1].seen[0].runId);
  assert.equal(models[0].seen[0].sessionId, "a");
  assert.equal(models[1].seen[0].sessionId, "b");
});
