const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");
const delegated = require("../dist/delegation");
const governed = require("../dist/contract04");

function root(generate = async () => ({ message: { role: "assistant", content: "done" } })) {
  return governed.newRoot(
    { generate },
    [],
    [],
    [],
    { authorize: () => ({ allowed: true }) },
    { childRuns: 4, modelCalls: 4, toolCalls: 0, maxDepth: 2 }
  );
}

test("legacy ungoverned manager export is removed", () => {
  assert.equal(Object.hasOwn(praxo, "SubagentManager"), false);
  assert.equal(Object.hasOwn(delegated, "SubagentManager"), false);
  assert.equal(delegated.SubagentManager, undefined);
});

test("shared update-unsupported error contract is retained", () => {
  const error = new praxo.SubagentUpdateUnsupported();
  assert.ok(error instanceof praxo.PraxoError);
  assert.equal(error.code, "AGENT_SUBAGENT_UPDATE_UNSUPPORTED");
  assert.equal(error.message, "agent: subagent update unsupported");
  assert.equal(error.name, "SubagentUpdateUnsupported");
});

test("governed delegation manager completes a child run", async () => {
  const manager = new governed.DelegationManager(root(), 1, 4);
  try {
    const handle = manager.launch(manager.root, "do work", []);
    assert.equal(handle.id, "child-1");
    const final = await manager.wait(handle, 2000);
    assert.equal(final.parentId, "root");
    assert.equal(final.status, "completed");
    assert.equal(final.output, "done");
  } finally {
    assert.equal(await manager.close(), true);
  }
});

test("governed delegation manager reports model failure", async () => {
  const manager = new governed.DelegationManager(root(async () => {
    throw new Error("boom");
  }), 1, 4);
  try {
    const handle = manager.launch(manager.root, "do work", []);
    const final = await manager.wait(handle, 2000);
    assert.equal(final.status, "failed");
    assert.equal(final.output, "");
    assert.equal(final.error, "delegation execution failed");
  } finally {
    assert.equal(await manager.close(), true);
  }
});

test("governed delegation manager rejects unknown handles", async () => {
  const manager = new governed.DelegationManager(root(), 1, 4);
  try {
    await assert.rejects(
      () => manager.wait({ id: "missing" }, 100),
      error => error instanceof governed.DelegationError && error.reason === "parent-denied"
    );
    assert.throws(
      () => manager.cancel({ id: "missing" }),
      error => error instanceof governed.DelegationError && error.reason === "parent-denied"
    );
  } finally {
    assert.equal(await manager.close(), true);
  }
});
