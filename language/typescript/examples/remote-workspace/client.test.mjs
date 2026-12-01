import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import {
  CAPABILITIES,
  Client,
  Config,
  PROTOCOL_VERSION,
  RemoteError,
} from "./client.mjs";
import { TOKEN, startFakeServer } from "./fake-server.mjs";

const FIXTURE = new URL(
  "../../../../adapters/workspace/remote/testdata/protocol.json",
  import.meta.url,
);

async function setup(t) {
  const server = await startFakeServer();
  t.after(() => server.close());
  return { server, client: new Client(server.url, TOKEN) };
}

function config(endpoint, overrides = {}) {
  return new Config({ endpoint, ...overrides });
}

test("config validation", async (t) => {
  const { server } = await setup(t);
  config(server.url, { files: "read", execute: false }).validate();
  assert.throws(
    () => config("http://192.0.2.1:8080").validate(),
    (error) => error instanceof RemoteError && error.code === "INVALID_ARGUMENT",
  );
  assert.throws(
    () => config(server.url, { sessionMode: "attach" }).validate(),
    (error) => error instanceof RemoteError && error.code === "INVALID_ARGUMENT",
  );
  assert.throws(
    () => config(server.url, { cleanup: "detach" }).validate(),
    (error) => error instanceof RemoteError && error.code === "INVALID_ARGUMENT",
  );
});

test("file round trip and listing", async (t) => {
  const { server, client } = await setup(t);
  const session = await client.open(config(server.url), "session-1");
  const entry = await session.write("notes/a.txt", Buffer.from("hello"));
  assert.equal(entry.path, "notes/a.txt");
  assert.equal(entry.size, 5);
  assert.ok(entry.version);
  const { data, entry: readEntry } = await session.read("notes/a.txt");
  assert.equal(data.toString(), "hello");
  assert.equal(readEntry.version, entry.version);
  const entries = await session.entries("notes");
  assert.deepEqual(entries.map((item) => item.path), ["notes/a.txt"]);
  await session.delete("notes/a.txt");
  await assert.rejects(
    () => session.read("notes/a.txt"),
    (error) => error instanceof RemoteError && error.code === "NOT_FOUND",
  );
});

test("command run", async (t) => {
  const { server, client } = await setup(t);
  const session = await client.open(config(server.url), "session-1");
  const operation = await session.run(["echo", "ok"]);
  assert.equal(operation.state, "succeeded");
  assert.equal(operation.stdout, "echo ok");
  assert.equal(operation.exitCode, 0);
});

test("idempotent command", async (t) => {
  const { server, client } = await setup(t);
  const session = await client.open(config(server.url), "session-1");
  const request = { idempotencyKey: "command-1", argv: ["echo", "one"] };
  const first = await client.submitCommand(session.id, request);
  const second = await client.submitCommand(session.id, request);
  assert.equal(first.id, second.id);
});

test("attach and close", async (t) => {
  const { server, client } = await setup(t);
  const created = await client.createSession({ idempotencyKey: "session-1", ttlMs: 60000 });
  const attached = await client.open(
    config(server.url, { sessionMode: "attach", sessionId: created.id, cleanup: "detach" }),
  );
  await attached.write("attached.txt", Buffer.from("ok"));
  await attached.close("close-1");
  await assert.rejects(
    () => client.attachSession(created.id),
    (error) => error instanceof RemoteError && error.code === "CONFLICT",
  );
});

test("authentication failure", async (t) => {
  const { server } = await setup(t);
  const client = new Client(server.url, "wrong-token");
  await assert.rejects(
    () => client.createSession({ idempotencyKey: "session-1", ttlMs: 60000 }),
    (error) => error instanceof RemoteError && error.code === "UNAUTHENTICATED",
  );
});

test("protocol fixture constants", async (t) => {
  const { server, client } = await setup(t);
  let candidate;
  try {
    candidate = JSON.parse(await readFile(FIXTURE, "utf8")).candidate;
  } catch {
    t.skip("protocol fixture is not available");
    return;
  }
  assert.equal(candidate.protocolVersion, PROTOCOL_VERSION);
  assert.deepEqual([...candidate.capabilities].sort(), [...CAPABILITIES].sort());
  const info = await client.info();
  assert.equal(info.protocolVersion, PROTOCOL_VERSION);
  assert.deepEqual([...info.capabilities].sort(), [...CAPABILITIES].sort());
});
