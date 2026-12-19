const assert = require("node:assert/strict");
const test = require("node:test");

const praxo = require("../dist");

const allowPolicy = { async authorize() { return { allowed: true }; } };

function abortError() {
  const error = new Error("aborted");
  error.name = "AbortError";
  return error;
}

function content(text) {
  return {
    message: { role: "assistant", content: text, toolCalls: [] },
  };
}

test("deadline propagates into the loop and records success outcome", async () => {
  let remaining = null;
  let owned = false;
  const ledger = new praxo.MemoryOutcomeLedger();
  const model = {
    async generate() {
      remaining = praxo.remainingTimeMs();
      owned = praxo.deadlineOwned();
      return content("done");
    },
  };
  const agent = new praxo.Agent({
    model,
    policy: allowPolicy,
    scope: { mode: "none" },
    deadlineMs: 1000,
    outcomeLedger: ledger,
  });
  const result = await agent.run({ id: "s1" }, "go");
  assert.equal(result.output, "done");
  assert.ok(remaining !== null && remaining > 0);
  assert.equal(owned, true);
  const records = ledger.allRecords();
  assert.equal(records.length, 1);
  assert.equal(records[0].state, "succeeded");
  assert.equal(records[0].reason, "OK");
  assert.equal(records[0].effectCertainty, praxo.EFFECT_UNKNOWN);
});

test("expired deadline maps to owned deadline and ledger failure", async () => {
  const started = { promise: null, resolve: null };
  started.promise = new Promise((resolve) => { started.resolve = resolve; });
  const ledger = new praxo.MemoryOutcomeLedger();
  const model = {
    async generate(request) {
      started.resolve();
      await new Promise((_, reject) => {
        request.signal.addEventListener("abort", () => reject(abortError()), {
          once: true,
        });
      });
      return content("late");
    },
  };
  const agent = new praxo.Agent({
    model,
    policy: allowPolicy,
    scope: { mode: "none" },
    deadlineMs: 20,
    outcomeLedger: ledger,
  });
  await assert.rejects(
    () => agent.run({ id: "s1" }, "go"),
    (error) => {
      assert.ok(error instanceof praxo.DeadlineExceededError);
      assert.equal(error.code, "AGENT_DEADLINE_EXCEEDED");
      const classified = praxo.classifyError(error, "run.execute");
      assert.deepEqual(classified, {
        code: "AGENT_DEADLINE_EXCEEDED",
        category: "lifecycle",
        operation: "run.execute",
      });
      return true;
    }
  );
  assert.equal(praxo.deadlineExpired(), false);
  const record = ledger.allRecords()[0];
  assert.equal(record.state, "failed");
  assert.equal(record.reason, "AGENT_DEADLINE_EXCEEDED");
});

test("caller cancellation emits a typed status projection and cancelled ledger", async () => {
  let startedResolve;
  const started = new Promise((resolve) => { startedResolve = resolve; });
  const controller = new AbortController();
  const parts = [];
  const ledger = new praxo.MemoryOutcomeLedger();
  const model = {
    async generate(request) {
      startedResolve();
      await new Promise((_, reject) => {
        request.signal.addEventListener("abort", () => reject(abortError()), {
          once: true,
        });
      });
      return content("late");
    },
  };
  const agent = new praxo.Agent({
    model,
    policy: allowPolicy,
    scope: { mode: "none" },
    signal: controller.signal,
    onStream(part) {
      parts.push(part);
    },
    outcomeLedger: ledger,
  });
  const running = agent.run({ id: "s1" }, "go");
  await started;
  controller.abort();
  await assert.rejects(() => running, (error) => error instanceof praxo.AbortError);
  const statuses = parts
    .filter(
      (part) =>
        part.kind === praxo.STREAM_VALUES &&
        part.data &&
        part.data.status === "cancelled"
    )
    .map((part) => part.data);
  assert.deepEqual(statuses, [
    { status: "cancelled", reason: "AGENT_ABORTED" },
  ]);
  const record = ledger.allRecords()[0];
  assert.equal(record.state, "cancelled");
  assert.equal(record.reason, "AGENT_ABORTED");
});

test("secondary cleanup failures are retained without replacing the primary error", async () => {
  const primary = new Error("model failed");
  const secondary = new Error("cleanup failed");
  const model = {
    async generate() {
      throw primary;
    },
  };
  const agent = new praxo.Agent({
    model,
    policy: allowPolicy,
    scope: { mode: "none" },
    middleware: [
      {
        async afterRun() {
          throw secondary;
        },
      },
    ],
  });
  await assert.rejects(
    () => agent.run({ id: "s1" }, "go"),
    (error) => {
      assert.equal(error, primary);
      assert.deepEqual(praxo.secondaryErrors(error), [secondary]);
      return true;
    }
  );
});
