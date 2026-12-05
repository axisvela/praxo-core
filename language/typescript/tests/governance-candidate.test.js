const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const praxo = require("../dist");

const FIXTURE = path.join(
  __dirname,
  "../../../internal/spec/testdata/governance-candidate.json"
);
const SUPPORTED_SEAMS = new Set();
const SEAM_REASON = {
  "on-tool-call":
    "typescript has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization",
};

const fixture = JSON.parse(fs.readFileSync(FIXTURE, "utf8"));

class ScriptModel {
  constructor(steps) {
    this.steps = [...steps];
  }

  async generate() {
    if (!this.steps.length) throw new Error("script exhausted");
    const step = this.steps.shift();
    return {
      message: {
        role: "assistant",
        content: step.content || "",
        toolCalls: (step.toolCalls || []).map((call) => ({
          id: call.id,
          name: call.name,
          arguments: call.arguments || {},
        })),
      },
    };
  }
}

class CandidatePolicy {
  constructor(spec) {
    this.allowArgument = spec.allowArgument;
    this.allowValues = [...(spec.allowValues || [])];
    this.denyTools = new Set(spec.denyTools || []);
    this.actions = [];
  }

  async authorize(action) {
    this.actions.push(action);
    if (action.kind === "model.generate") return { allowed: true };
    if (action.kind !== "tool.invoke") {
      return { allowed: false, reason: "unsupported action" };
    }
    if (this.denyTools.has(action.toolName)) {
      return { allowed: false, reason: "candidate deny" };
    }
    if (this.allowArgument) {
      const value = action.arguments ? action.arguments[this.allowArgument] : undefined;
      if (this.allowValues.includes(value)) return { allowed: true };
      return { allowed: false, reason: "candidate value denied" };
    }
    return { allowed: true };
  }
}

class CountingTool {
  constructor(name, invocations) {
    this.name = name;
    this.description = name;
    this.invocations = invocations;
  }

  async invoke(args) {
    this.invocations.push([this.name, { ...args }]);
    return args;
  }
}

class RecordingSink {
  constructor() {
    this.events = [];
  }

  async emit(event) {
    this.events.push(event);
  }
}

function decisionFor(vector) {
  const action = vector.interrupt;
  if (action === "approve") return { action: praxo.INTERRUPT_APPROVE };
  if (action === "edit") {
    return { action: praxo.INTERRUPT_EDIT, arguments: vector.interruptArguments || {} };
  }
  if (action === "reject") {
    return { action: praxo.INTERRUPT_REJECT, reason: "candidate reject" };
  }
  if (action === "respond") {
    return { action: praxo.INTERRUPT_RESPOND, response: "human answer" };
  }
  throw new Error(`unknown interrupt ${action}`);
}

async function runVector(vector) {
  const invocations = [];
  const tools = new praxo.Registry();
  for (const name of vector.tools) {
    tools.register(new CountingTool(name, invocations));
  }
  const sink = new RecordingSink();
  const options = {
    model: new ScriptModel(vector.script),
    tools,
    events: sink,
    policy: new CandidatePolicy(vector.policy || {}),
    maxSteps: vector.maxSteps || 8,
  };
  if (vector.beforeToolPatch) {
    const patch = vector.beforeToolPatch;
    options.middleware = [
      {
        beforeTool(call) {
          Object.assign(call.call.arguments, patch);
        },
      },
    ];
  }
  if (vector.interrupt) {
    options.interruptOn = [vector.interruptTool || vector.tools[0]];
    options.onInterruptDecision = () => decisionFor(vector);
  }
  options.legacy = true;
  let result;
  let error;
  try {
    result = await new praxo.Agent(options).run({ id: "s1" }, "go");
  } catch (exc) {
    error = exc;
  }
  const expect = vector.expect || {};
  if (expect.error) {
    assert.ok(error, "expected an error");
    if (expect.errorContains) {
      assert.ok(String(error.message || error).includes(expect.errorContains));
    }
  } else {
    assert.ifError(error);
  }
  if (expect.output !== undefined) {
    assert.ok(result);
    assert.equal(result.output, expect.output);
  }
  assert.equal(invocations.length, expect.toolInvocations || 0);
  if (expect.events) {
    assert.deepEqual(
      sink.events.map((event) => event.type),
      expect.events
    );
  }
}

test("governance candidate unsupported seams are explicit", () => {
  const declared = new Set(Object.keys(fixture.seams || {}));
  const required = fixture.vectors
    .filter((vector) => vector.requiresSeam)
    .map((vector) => vector.requiresSeam);
  for (const seam of required) {
    assert.ok(declared.has(seam), seam);
    if (!SUPPORTED_SEAMS.has(seam)) assert.ok(SEAM_REASON[seam], seam);
  }
});

for (const vector of fixture.vectors) {
  const seam = vector.requiresSeam;
  if (seam && !SUPPORTED_SEAMS.has(seam)) {
    test(`governance candidate ${vector.id} (unsupported seam)`, (t) => {
      t.skip(SEAM_REASON[seam]);
    });
    continue;
  }
  test(`governance candidate ${vector.id}`, async () => {
    await runVector(vector);
  });
}
