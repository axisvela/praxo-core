const assert = require("node:assert/strict");
const path = require("node:path");
const test = require("node:test");

const { PluginCallError, ProcessHost } = require("../dist");

const fixture = path.join(__dirname, "fixtures", "process-plugin.cjs");

function config(overrides = {}) {
  return {
    pluginId: "com.example.echo",
    path: process.execPath,
    args: [fixture],
    startTimeoutMs: 5000,
    invokeTimeoutMs: 2000,
    gracePeriodMs: 2000,
    ...overrides,
  };
}

test("process host health and invoke", async () => {
  const host = new ProcessHost(config());
  await host.start();
  try {
    assert.equal(host.isActive, true);
    const payload = Buffer.from('{"text":"hi"}');
    assert.deepEqual(await host.invoke("tool.provider", "echo", payload), payload);
  } finally {
    await host.stop();
  }
  assert.equal(host.isActive, false);
});

test("process host isolates environment by default and uses explicit env", async () => {
  const marker = "PRAXO_TEST_PARENT_ONLY";
  const previous = process.env[marker];
  process.env[marker] = "parent";
  try {
    const isolated = new ProcessHost(config());
    await isolated.start();
    try {
      assert.deepEqual(
        await isolated.invoke("tool.provider", "env", Buffer.from(marker)),
        Buffer.alloc(0),
      );
      assert.ok(
        (await isolated.invoke(
          "tool.provider",
          "env",
          Buffer.from("PRAXOVELA_PLUGIN_TOKEN"),
        )).length > 0,
      );
    } finally {
      await isolated.stop();
    }
    const explicit = new ProcessHost(config({ env: { PRAXO_TEST_ENV: "replaced" } }));
    await explicit.start();
    try {
      assert.deepEqual(
        await explicit.invoke("tool.provider", "env", Buffer.from("PRAXO_TEST_ENV")),
        Buffer.from("replaced"),
      );
      assert.deepEqual(
        await explicit.invoke("tool.provider", "env", Buffer.from(marker)),
        Buffer.alloc(0),
      );
    } finally {
      await explicit.stop();
    }
  } finally {
    if (previous === undefined) delete process.env[marker];
    else process.env[marker] = previous;
  }
});

test("process host maps plugin errors", async () => {
  const host = new ProcessHost(config());
  await host.start();
  try {
    await assert.rejects(
      host.invoke("tool.provider", "denied"),
      (error) => error instanceof PluginCallError && error.callCode === "CAPABILITY_DENIED",
    );
    await assert.rejects(
      host.invoke("tool.provider", "missing"),
      (error) => error instanceof PluginCallError && error.callCode === "NOT_FOUND",
    );
  } finally {
    await host.stop();
  }
});

test("process host rejects invoke before start", async () => {
  const host = new ProcessHost(config());
  await assert.rejects(
    host.invoke("tool.provider", "echo"),
    (error) => error instanceof PluginCallError && error.callCode === "NOT_ACTIVE",
  );
});

test("process host times out and terminates", { timeout: 10_000 }, async () => {
  const host = new ProcessHost(config({ invokeTimeoutMs: 200 }));
  await host.start();
  const child = host.process;
  const exited = new Promise((resolve) => child.once("exit", resolve));
  try {
    const pending = assert.rejects(
      host.invoke("tool.provider", "block", Buffer.alloc(0), 5000),
      (error) => error instanceof PluginCallError && error.callCode === "INTERNAL",
    );
    await assert.rejects(
      host.invoke("tool.provider", "block"),
      (error) => error instanceof PluginCallError && error.callCode === "TIMEOUT",
    );
    assert.equal(host.isActive, false);
    await pending;
    await assert.rejects(
      host.invoke("tool.provider", "echo"),
      (error) => error instanceof PluginCallError && error.callCode === "NOT_ACTIVE",
    );
    await exited;
    assert.ok(child.exitCode !== null || child.signalCode !== null);
  } finally {
    await host.stop();
  }
});

test("process host stop waits for forced process exit", { timeout: 10_000 }, async () => {
  const host = new ProcessHost(config({
    args: [fixture, "--ignore-shutdown"],
    gracePeriodMs: 50,
  }));
  await host.start();
  const child = host.process;
  const kill = child.kill.bind(child);
  const originalProcessKill = process.kill;
  const signals = [];
  let exited = false;
  child.once("exit", () => { exited = true; });
  if (process.platform === "win32") {
    child.kill = (signal) => {
      signals.push(signal);
      return signal === "SIGTERM" ? true : kill(signal);
    };
  } else {
    process.kill = (pid, signal) => {
      if (pid === -child.pid) {
        signals.push(signal);
        if (signal === "SIGTERM") return true;
      }
      return originalProcessKill(pid, signal);
    };
  }
  try {
    await host.stop();
    assert.equal(exited, true);
    assert.ok(child.exitCode !== null || child.signalCode !== null);
    assert.deepEqual(signals, ["SIGTERM", "SIGKILL"]);
    assert.equal(host.isActive, false);
  } finally {
    if (process.platform !== "win32") process.kill = originalProcessKill;
    if (!exited) kill("SIGKILL");
    await host.stop();
  }
});

test("process host accepts successful responses without a payload", async () => {
  const host = new ProcessHost(config());
  await host.start();
  try {
    assert.deepEqual(await host.invoke("tool.provider", "empty"), Buffer.alloc(0));
    assert.equal(host.isActive, true);
  } finally {
    await host.stop();
  }
});

test("process host ignores non-object response frames", async () => {
  const host = new ProcessHost(config());
  await host.start();
  try {
    const payload = Buffer.from('{"text":"ok"}');
    assert.deepEqual(await host.invoke("tool.provider", "null_frame", payload), payload);
    assert.equal(host.isActive, true);
  } finally {
    await host.stop();
  }
});

test("process host rejects oversized frames", async () => {
  const host = new ProcessHost(config({ maxFrameBytes: 200, invokeTimeoutMs: 2000 }));
  await host.start();
  try {
    await assert.rejects(
      host.invoke("tool.provider", "huge"),
      (error) => error instanceof PluginCallError && error.callCode === "INTERNAL",
    );
  } finally {
    await host.stop();
  }
});
