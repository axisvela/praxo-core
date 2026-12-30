const assert = require("node:assert/strict");
const test = require("node:test");
const governed = require("../dist/contract04");

function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
}

function fixture(run) {
  const root = governed.newRoot({ async generate() {
    const result = await run();
    return { message: { role: "assistant", content: result.output } };
  } }, [], [], [], { authorize: () => ({ allowed: true }) },
  { childRuns: 4, modelCalls: 4, toolCalls: 0, maxDepth: 2 });
  const manager = new governed.DelegationManager(root, 1, 1);
  return {
    launch: async () => manager.launch(manager.root, "go", []),
    cancel: id => manager.cancel(id),
    wait: (id, timeout) => manager.wait(id, timeout),
    close: () => manager.close(),
    root,
  };
}

for (const rejects of [false, true]) {
  test(`cancel waits for actual exit and suppresses late ${rejects ? "failure" : "success"}`, async t => {
    t.mock.timers.enable({ apis: ["setTimeout"] });
    const started = deferred(), release = deferred();
    let effects = 0;
    const manager = fixture(async () => {
      started.resolve();
      await release.promise;
      effects++;
      if (rejects) throw new Error("late failure");
      return { output: "late success" };
    });
    const task = await manager.launch();
    await started.promise;
    try {
      await manager.cancel(task);
      const first = manager.wait(task, 5).then(value => ({ value }), error => ({ error }));
      let secondSettled = false;
      const second = manager.wait(task, 100).then(value => {
        secondSettled = true;
        return value;
      });
      t.mock.timers.tick(5);
      const timeout = await first;
      const settledEarly = secondSettled;
      const effectsBeforeExit = effects;
      release.resolve();
      const final = await second;
      assert.ok(timeout.error);
      assert.equal(settledEarly, false);
      assert.equal(effectsBeforeExit, 0);
      assert.equal(final.status, "canceled");
      assert.equal(final.output, "");
      assert.equal(effects, 1);
      assert.equal((await manager.wait(task, 100)).status, "canceled");
    } finally {
      release.resolve();
      await manager.close();
    }
  });
}

test("cancelling an already completed or failed task preserves its terminal snapshot", async () => {
  for (const fail of [false, true]) {
    const manager = fixture(async () => {
      if (fail) throw new Error("fixture failure");
      return { output: "done" };
    });
    try {
      const task = await manager.launch();
      const before = await manager.wait(task, 1000);
      await manager.cancel(task);
      assert.deepEqual(await manager.wait(task, 1000), before);
    } finally {
      await manager.close();
    }
  }
});

test("queued cancellation releases queue capacity without refunding admission", async () => {
  const started = deferred(), release = deferred();
  let entries = 0;
  const manager = fixture(async () => {
    entries++;
    started.resolve();
    await release.promise;
    return { output: "done" };
  });
  const first = await manager.launch();
  await started.promise;
  try {
    const second = await manager.launch();
    await manager.cancel(second);
    assert.equal((await manager.wait(second, 1000)).status, "canceled");
    const third = await manager.launch();
    assert.equal(manager.root.usage().childRuns, 3);
    release.resolve();
    await manager.wait(first, 1000);
    await manager.wait(third, 1000);
    assert.equal(entries, 2);
  } finally {
    release.resolve();
    await manager.close();
  }
});

test("close reports incomplete while a cancellation-ignoring model is still running", async t => {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const started = deferred(), release = deferred();
  const manager = fixture(async () => {
    started.resolve();
    await release.promise;
    return { output: "late" };
  });
  const task = await manager.launch();
  await started.promise;
  const closing = manager.close();
  t.mock.timers.tick(5000);
  const closed = await closing;
  release.resolve();
  assert.equal(closed, false);
  assert.equal((await manager.wait(task, 1000)).status, "canceled");
  assert.equal(await manager.close(), true);
});
