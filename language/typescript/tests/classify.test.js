const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

test("known sentinels keep their code", () => {
  const cases = [
    [new praxo.MaxStepsError("steps"), "AGENT_MAX_STEPS"],
    [new praxo.ApprovalDeniedError("denied"), "AGENT_APPROVAL_DENIED"],
    [new praxo.PolicyDeniedError("denied"), "AGENT_POLICY_DENIED"],
    [new praxo.PolicyError("policy"), "POLICY_ERROR"],
    [new praxo.ToolNotFoundError("missing"), "TOOL_NOT_FOUND"],
    [new praxo.AbortError("aborted"), "AGENT_ABORTED"],
    [new praxo.McpTimeoutError("timeout"), "MCP_TIMEOUT"],
  ];
  for (const [error, code] of cases) {
    assert.equal(praxo.classifyError(error, "run.execute").code, code);
  }
});

test("cancellation is conditional", () => {
  const abort = new Error("aborted");
  abort.name = "AbortError";
  const accepted = praxo.classifyError(abort, "tool.invoke");
  assert.equal(accepted.code, "AGENT_CANCELLED");
  assert.equal(accepted.operation, "tool.invoke");
  const unowned = praxo.classifyError(abort, "policy.authorize");
  assert.equal(unowned.code, "AGENT_POLICY_FAILED");
});

test("classification projects no message or cause", () => {
  const classified = praxo.classifyError(
    new praxo.PolicyDeniedError("token=secret"),
    "policy.authorize"
  );
  assert.deepEqual(Object.keys(classified).sort(), [
    "category",
    "code",
    "operation",
  ]);
  assert.equal(JSON.stringify(classified).includes("secret"), false);
  const fallback = praxo.classifyError(
    new Error("secret", { cause: new Error("nested-secret") }),
    "tool.invoke"
  );
  assert.equal(JSON.stringify(fallback).includes("secret"), false);
});

test("boundary fallback", () => {
  const cases = {
    "policy.authorize": "AGENT_POLICY_FAILED",
    "tool.resolve": "TOOL_NOT_FOUND",
    "tool.validate": "TOOL_ARGUMENTS_INVALID",
    "tool.invoke": "TOOL_INVOCATION_FAILED",
    "model.generate": "AGENT_MODEL_FAILED",
    "model.stream": "AGENT_MODEL_FAILED",
    "middleware.invoke": "MIDDLEWARE_FAILED",
    "hook.invoke": "HOOK_FAILED",
    "sink.emit": "SINK_DELIVERY_FAILED",
    "stream.deliver": "STREAM_DELIVERY_FAILED",
    "run.cleanup": "EXECUTION_CLEANUP_FAILED",
    unknown: "EXECUTION_INTERNAL",
  };
  for (const [operation, code] of Object.entries(cases)) {
    assert.equal(praxo.classifyError(new Error("boom"), operation).code, code);
  }
});
