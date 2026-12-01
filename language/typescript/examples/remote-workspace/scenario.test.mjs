import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import { Client, Config, RemoteError } from "./client.mjs";
import { TOKEN, startFakeServer } from "./fake-server.mjs";

const SCENARIOS = new URL(
  "../../../../adapters/workspace/remote/testdata/client-scenarios.json",
  import.meta.url,
);

async function expectCode(promise, code) {
  await assert.rejects(
    promise,
    (error) => error instanceof RemoteError && error.code === code,
  );
}

async function runStep(scenario, step, client, session) {
  switch (step.op) {
    case "write": {
      const data = Buffer.from(step.contentBase64, "base64");
      if (step.errorCode) {
        await expectCode(session.write(step.path, data), step.errorCode);
      } else {
        await session.write(step.path, data);
      }
      return;
    }
    case "read": {
      if (step.errorCode) {
        await expectCode(session.read(step.path), step.errorCode);
        return;
      }
      const { data } = await session.read(step.path);
      assert.deepEqual(data, Buffer.from(step.contentBase64, "base64"));
      return;
    }
    case "list": {
      const entries = await session.entries(step.path ?? "");
      assert.deepEqual(entries.map((entry) => entry.path), step.paths ?? []);
      return;
    }
    case "delete":
      await session.delete(step.path);
      return;
    case "run": {
      const operation = await session.run(step.argv);
      assert.equal(operation.state, step.state ?? "succeeded");
      assert.equal(operation.exitCode, step.exitCode ?? 0);
      assert.equal(operation.stdout, step.stdout ?? "");
      return;
    }
    case "idempotent": {
      const request = {
        idempotencyKey: `${scenario.id}-key`,
        argv: step.argv,
      };
      const first = await client.submitCommand(session.id, request);
      const second = await client.submitCommand(session.id, request);
      assert.equal(first.id, second.id);
      return;
    }
    default:
      throw new Error(`unknown scenario operation ${step.op}`);
  }
}

test("shared client scenarios", async (t) => {
  let fixture;
  try {
    fixture = JSON.parse(await readFile(SCENARIOS, "utf8"));
  } catch {
    t.skip("client scenario fixture is not available");
    return;
  }
  const server = await startFakeServer();
  t.after(() => server.close());
  const client = new Client(server.url, TOKEN);
  const session = await client.open(new Config({
    endpoint: server.url,
    sessionMode: "create",
    ttl: 60,
    cleanup: "destroy",
    files: "read-write",
    execute: true,
    network: "deny",
    commandTimeout: 30,
    maxOutputBytes: 1 << 20,
  }), "scenario-session");

  for (const scenario of fixture.scenarios) {
    await t.test(scenario.id, async () => {
      for (const step of scenario.steps) {
        await runStep(scenario, step, client, session);
      }
    });
  }
});
