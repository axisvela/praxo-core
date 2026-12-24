const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const { createRequire } = require("node:module");

const consumerRoot = path.resolve(process.env.PRAXO_CONSUMER_ROOT);
const req = createRequire(path.join(consumerRoot, "__consumer.cjs"));
const resolved = req.resolve("@axisvela/praxo-core");
assert.ok(resolved.startsWith(consumerRoot + path.sep), `package not loaded from consumer node_modules: ${resolved}`);
const pkgJson = req.resolve("@axisvela/praxo-core/package.json");
assert.ok(pkgJson.startsWith(consumerRoot + path.sep), `package.json not in consumer: ${pkgJson}`);

const praxo = req("@axisvela/praxo-core");
assert.equal(praxo.SPEC_VERSION, "0.3.0");

const fixture = JSON.parse(fs.readFileSync(process.env.PRAXO_GOVERNANCE_VECTORS, "utf8"));

function deepMerge(target, patch) {
  for (const [key, value] of Object.entries(patch)) {
    if (value && typeof value === "object" && !Array.isArray(value) &&
        target[key] && typeof target[key] === "object" && !Array.isArray(target[key])) {
      deepMerge(target[key], value);
    } else {
      target[key] = value;
    }
  }
}

function nestedValue(args, pathString) {
  let cur = args || {};
  for (const part of pathString.split(".")) {
    if (!cur || typeof cur !== "object" || !(part in cur)) return Symbol("missing");
    cur = cur[part];
  }
  return cur;
}

class ScriptModel {
  constructor(steps) { this.steps = [...steps]; }
  async generate() {
    const step = this.steps.shift();
    if (!step) throw new Error("script exhausted");
    return {
      message: {
        role: "assistant", content: step.content || "",
        toolCalls: (step.toolCalls || []).map((c) => ({ id: c.id, name: c.name, arguments: c.arguments || {} })),
      },
    };
  }
}

class GovPolicy {
  constructor(spec, errorTool) {
    this.spec = spec || {};
    this.errorTool = errorTool || null;
    this.actions = [];
  }
  async authorize(action) {
    this.actions.push(action);
    if (action.kind === "model.generate") return { allowed: true };
    if (this.errorTool && action.toolName === this.errorTool) throw new praxo.PolicyError("policy backend unavailable");
    if ((this.spec.denyTools || []).includes(action.toolName)) return { allowed: false, reason: "candidate deny" };
    const values = this.spec.allowValues || [];
    if (this.spec.allowNestedPath) return { allowed: values.includes(nestedValue(action.arguments, this.spec.allowNestedPath)) };
    if (this.spec.allowArgument) return { allowed: values.includes(action.arguments ? action.arguments[this.spec.allowArgument] : undefined) };
    return { allowed: true };
  }
}

function decisionFor(vector) {
  switch (vector.interrupt) {
    case "approve": return { action: praxo.INTERRUPT_APPROVE };
    case "edit": return { action: praxo.INTERRUPT_EDIT, arguments: vector.interruptArguments || {} };
    case "reject": return { action: praxo.INTERRUPT_REJECT, reason: "candidate reject" };
    default: throw new Error("unexpected interrupt");
  }
}

async function runVector(vector) {
  const called = [];
  const names = [];
  const tools = new praxo.Registry();
  for (const name of vector.tools) {
    tools.register({
      name, description: name,
      async invoke(args) { called.push(JSON.parse(JSON.stringify(args))); names.push(name); return args; },
    });
  }
  const policy = new GovPolicy(vector.policy || {}, vector.policyErrorOnTool);
  const options = {
    legacy: true, model: new ScriptModel(vector.script), tools, policy, maxSteps: vector.maxSteps || 8,
  };
  const patch = vector.beforeToolPatch;
  const deepPatch = vector.beforeToolDeepPatch;
  const rename = vector.beforeToolRename;
  if (patch || deepPatch || rename) {
    options.middleware = [{
      beforeTool(call) {
        if (patch) Object.assign(call.call.arguments, patch);
        if (deepPatch) deepMerge(call.call.arguments, deepPatch);
        if (rename) call.call.name = rename;
      },
    }];
  }
  if (vector.interrupt) {
    options.interruptOn = [vector.interruptTool || vector.tools[0]];
    options.onInterruptDecision = (interrupt) => {
      if (vector.approvalCallbackPatch) Object.assign(interrupt.call.arguments, vector.approvalCallbackPatch);
      return decisionFor(vector);
    };
  }
  let result, error;
  try {
    result = await new praxo.Agent(options).run({ id: "s1" }, "go");
  } catch (exc) {
    error = exc;
  }
  const expect = vector.expect || {};
  const outcomes = expect.acceptedOutcomes || [expect];
  const matches = (o) => {
    if (o.error) {
      if (!error || (o.errorCode && error.code !== o.errorCode)) return false;
    } else if (error) return false;
    if (o.output !== undefined && (!result || result.output !== o.output)) return false;
    if (called.length !== (o.toolInvocations || 0)) return false;
    if (o.invokedArguments && JSON.stringify(called) !== JSON.stringify(o.invokedArguments)) return false;
    return true;
  };
  assert.ok(outcomes.some(matches), `vector ${vector.id} failed: error=${error} called=${JSON.stringify(called)}`);
  if (!expect.acceptedOutcomes) {
    if (expect.invokedToolNames) assert.deepEqual(names, expect.invokedToolNames, vector.id);
    if (Object.prototype.hasOwnProperty.call(expect, "lastAuthorizedToolName")) {
      const toolsCalled = policy.actions.filter((a) => a.kind === "tool.invoke").map((a) => a.toolName);
      assert.equal(toolsCalled[toolsCalled.length - 1] ?? null, expect.lastAuthorizedToolName, vector.id);
    }
  }
}

(async () => {
  const common = fixture.vectors.filter((v) => v.scope === "common");
  assert.equal(common.length, 11);
  for (const vector of common) await runVector(vector);
  console.log("typescript-governance-artifact-ok");
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
