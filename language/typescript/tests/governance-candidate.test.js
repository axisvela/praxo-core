const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const praxo = require("../dist");

const FIXTURE = path.join(
  __dirname,
  "../../../spec/testdata/governance-candidate.json"
);
const PROPOSAL = path.join(
  __dirname,
  "../../../spec/contract-0.4.0/governance.json"
);
const SUPPORTED_SEAMS = new Set();
const SEAM_REASON = {
  "on-tool-call":
    "typescript has no post-approval tool-call hook seam; HITL edit covers argument-change reauthorization",
};

const fixture = JSON.parse(fs.readFileSync(FIXTURE, "utf8"));
const proposal = JSON.parse(fs.readFileSync(PROPOSAL, "utf8"));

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

function deepMergeArgs(target, patch) {
  for (const [key, value] of Object.entries(patch)) {
    if (value && typeof value === "object" && !Array.isArray(value) &&
        target[key] && typeof target[key] === "object" && !Array.isArray(target[key])) {
      deepMergeArgs(target[key], value);
    } else {
      target[key] = value;
    }
  }
}

function nestedArgValue(args, path) {
  let current = args || {};
  for (const part of path.split(".")) {
    if (!current || typeof current !== "object" || !(part in current)) {
      return Symbol("missing");
    }
    current = current[part];
  }
  return current;
}

class CandidatePolicy {
  constructor(spec, errorTool = null) {
    this.allowArgument = spec.allowArgument;
    this.allowNestedPath = spec.allowNestedPath;
    this.allowValues = [...(spec.allowValues || [])];
    this.denyTools = new Set(spec.denyTools || []);
    this.errorTool = errorTool;
    this.actions = [];
  }

  async authorize(action) {
    this.actions.push(JSON.parse(JSON.stringify(action)));
    if (action.kind === "model.generate") return { allowed: true };
    if (action.kind !== "tool.invoke") {
      return { allowed: false, reason: "unsupported action" };
    }
    if (this.errorTool && action.toolName === this.errorTool) {
      throw new praxo.PolicyError("policy backend unavailable");
    }
    if (this.denyTools.has(action.toolName)) {
      return { allowed: false, reason: "candidate deny" };
    }
    if (this.allowNestedPath) {
      const value = nestedArgValue(action.arguments, this.allowNestedPath);
      if (this.allowValues.includes(value)) return { allowed: true };
      return { allowed: false, reason: "candidate nested value denied" };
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
  const policyRef = new CandidatePolicy(vector.policy || {}, vector.policyErrorOnTool || null);
  const options = {
    model: new ScriptModel(vector.script),
    tools,
    events: sink,
    policy: policyRef,
    maxSteps: vector.maxSteps || 8,
  };
  if (vector.beforeToolPatch || vector.beforeToolDeepPatch || vector.beforeToolRename) {
    const patch = vector.beforeToolPatch;
    const deepPatch = vector.beforeToolDeepPatch;
    const rename = vector.beforeToolRename;
    options.middleware = [
      {
        beforeTool(call) {
          if (patch) Object.assign(call.call.arguments, patch);
          if (deepPatch) deepMergeArgs(call.call.arguments, deepPatch);
          if (rename) call.call.name = rename;
        },
      },
    ];
  }
  if (vector.interrupt) {
    options.interruptOn = [vector.interruptTool || vector.tools[0]];
    const approvalPatch = vector.approvalCallbackPatch;
    options.onInterruptDecision = (interrupt) => {
      if (approvalPatch) {
        Object.assign(interrupt.call.arguments, approvalPatch);
      }
      return decisionFor(vector);
    };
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
  const events = sink.events.map((event) => event.type);
  if (expect.acceptedOutcomes) {
    const problems = [];
    for (const outcome of expect.acceptedOutcomes) {
      const problem = outcomeProblem(outcome, error, result, invocations, events);
      if (!problem) return;
      problems.push(`${outcome.name}: ${problem}`);
    }
    assert.fail(`no accepted outcome matched: ${problems.join("; ")}`);
  }
  if (expect.error) {
    assert.ok(error, "expected an error");
    if (expect.errorContains) {
      assert.ok(String(error.message || error).includes(expect.errorContains));
    }
    if (expect.errorCode) {
      assert.equal(error.code, expect.errorCode);
    }
  } else {
    assert.ifError(error);
  }
  if (expect.output !== undefined) {
    assert.ok(result);
    assert.equal(result.output, expect.output);
  }
  assert.equal(invocations.length, expect.toolInvocations || 0);
  if (expect.invokedArguments) {
    assert.deepEqual(
      invocations.map(([, args]) => args),
      expect.invokedArguments
    );
  }
  if (expect.events) {
    assert.deepEqual(events, expect.events);
  }
  if (expect.invokedToolNames) {
    assert.deepEqual(invocations.map(([name]) => name), expect.invokedToolNames);
  }
  if (Object.prototype.hasOwnProperty.call(expect, "lastAuthorizedToolName")) {
    const toolCalls = policyToolCalls(policyRef);
    assert.equal(toolCalls[toolCalls.length - 1] ?? null, expect.lastAuthorizedToolName);
  }
}

function policyToolCalls(policy) {
  return policy.actions.filter((action) => action.kind === "tool.invoke").map((action) => action.toolName);
}

function outcomeProblem(outcome, error, result, invocations, events) {
  if (outcome.error) {
    if (!error) return "expected an error";
    if (
      outcome.errorContains &&
      !String(error.message || error).includes(outcome.errorContains)
    ) {
      return `error ${error} lacks ${outcome.errorContains}`;
    }
    if (outcome.errorCode && error.code !== outcome.errorCode) {
      return `error code ${error.code} != ${outcome.errorCode}`;
    }
  } else if (error) {
    return `unexpected error ${error}`;
  }
  if (outcome.output !== undefined) {
    if (!result || result.output !== outcome.output) return `output mismatch: ${result}`;
  }
  if (invocations.length !== (outcome.toolInvocations || 0)) {
    return `invocations ${invocations.length} != ${outcome.toolInvocations || 0}`;
  }
  if (outcome.invokedArguments) {
    assertDeepEqualJson(
      invocations.map(([, args]) => args),
      outcome.invokedArguments
    );
  }
  if (outcome.events) {
    assertDeepEqualJson(events, outcome.events);
  }
  return "";
}

function assertDeepEqualJson(actual, expected) {
  assert.deepEqual(JSON.parse(JSON.stringify(actual)), expected);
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

test("active governance fixture metadata is active for 0.4.0", () => {
  assert.equal(proposal.status, "active");
  assert.equal(proposal.baseSpecVersion, "0.3.0");
  assert.equal(proposal.targetSpecVersion, "0.4.0");
});

for (const vector of proposal.vectors) {
  if (vector.scope !== "common") continue;
  assert.equal(vector.requiresSeam, undefined);
  test(`governance proposal ${vector.id}`, async () => {
    await runVector(vector);
  });
}
