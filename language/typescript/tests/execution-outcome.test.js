const assert = require("node:assert/strict");
const test = require("node:test");
const {
  EFFECT_COMMITTED,
  EFFECT_NO_EFFECT,
  EFFECT_UNKNOWN,
  effects,
  metricLabels,
  metricLabelsFromError,
  outcome,
} = require("../dist");

test("effect certainty requires explicit evidence", () => {
  assert.equal(effects().effectCertainty, EFFECT_UNKNOWN);
  assert.equal(effects({ retrySafe: true }).retryAuthorized, false);
  assert.equal(effects({ effectVerified: true }).effectCertainty, EFFECT_COMMITTED);
  assert.equal(
    effects({ preEffectVerified: true }).effectCertainty,
    EFFECT_NO_EFFECT
  );
  assert.equal(
    effects({ effectVerified: true, retrySafe: true }).retryAuthorized,
    true
  );
  assert.throws(() => effects({ effectVerified: true, preEffectVerified: true }));
});

test("outcome keeps state reason and effect independent", () => {
  const value = outcome("failed", "AGENT_DEADLINE_EXCEEDED", {
    effectVerified: true,
    retrySafe: true,
  });
  assert.equal(value.state, "failed");
  assert.equal(value.reason, "AGENT_DEADLINE_EXCEEDED");
  assert.equal(value.effectCertainty, EFFECT_COMMITTED);
  assert.equal(value.retryAuthorized, true);
  assert.throws(() => outcome("invalid", "CODE"));
  assert.throws(() => outcome("failed", null));
});

test("metric labels are bounded", () => {
  const labels = {
    code: "AGENT_MAX_STEPS",
    category: "resource",
    operation: "run.execute",
  };
  assert.deepEqual(metricLabels(labels), labels);
  assert.deepEqual(metricLabelsFromError(labels), labels);
  for (const extra of ["run_id", "session_id", "message", "tool_name", "url"]) {
    assert.throws(() => metricLabels({ ...labels, [extra]: "x" }));
  }
  assert.throws(() => metricLabels({ code: "C", category: "tool" }));
  assert.throws(() =>
    metricLabels({ code: "", category: "tool", operation: "tool.invoke" })
  );
});
