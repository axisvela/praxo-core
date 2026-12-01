import assert from "node:assert/strict";
import { createRequire } from "node:module";
import test from "node:test";

import { Client, Config } from "./client.mjs";
import { TOKEN, startFakeServer } from "./fake-server.mjs";

const require = createRequire(import.meta.url);
const {
  Agent,
  FuncHook,
  PolicyDeniedError,
  Registry,
  ROLE_ASSISTANT,
} = require("../../dist/index.js");

class RemoteWriteTool {
  constructor(session) {
    this.session = session;
    this.name = "fs.write";
    this.description = "Write a file in the remote workspace.";
    this.risk = "write";
    this.parameters = {
      type: "object",
      required: ["path", "content"],
      properties: { path: { type: "string" }, content: { type: "string" } },
    };
  }

  async invoke(args) {
    const entry = await this.session.write(args.path, Buffer.from(args.content));
    return { path: entry.path, status: "written" };
  }
}

class RemoteRunTool {
  constructor(session) {
    this.session = session;
    this.name = "fs.execute";
    this.description = "Execute a command in the remote workspace.";
    this.parameters = {
      type: "object",
      required: ["command"],
      properties: {
        command: { type: "array", items: { type: "string" } },
      },
    };
  }

  async invoke(args) {
    const operation = await this.session.run(args.command);
    return {
      exitCode: operation.exitCode,
      stdout: operation.stdout,
      stderr: operation.stderr,
    };
  }
}

class ScriptedModel {
  constructor() {
    this.step = 0;
  }

  async generate() {
    this.step += 1;
    if (this.step === 1) {
      return {
        message: {
          role: ROLE_ASSISTANT,
          toolCalls: [{
            id: "write-1",
            name: "fs.write",
            arguments: { path: "note.txt", content: "hello" },
          }],
        },
      };
    }
    if (this.step === 2) {
      return {
        message: {
          role: ROLE_ASSISTANT,
          toolCalls: [{
            id: "exec-1",
            name: "fs.execute",
            arguments: { command: ["echo", "ok"] },
          }],
        },
      };
    }
    return { message: { role: ROLE_ASSISTANT, content: "done" } };
  }
}

async function setup(t) {
  const server = await startFakeServer();
  t.after(() => server.close());
  const client = new Client(server.url, TOKEN);
  const session = await client.open(new Config({
    endpoint: server.url,
    files: "read-write",
    execute: true,
  }), "agent-session");
  return { client, session };
}

function buildAgent(session, policy) {
  const registry = new Registry();
  registry.register(new RemoteWriteTool(session));
  registry.register(new RemoteRunTool(session));
  return new Agent({
    model: new ScriptedModel(),
    tools: registry,
    policy: new FuncHook(policy),
    requirePolicy: true,
    requireToolScope: true,
    allowedTools: ["fs.write", "fs.execute"],
    maxSteps: 5,
  });
}

const allowRemote = (action) => {
  if (action.kind === "model.generate") return { allowed: true };
  if (action.kind === "tool.invoke") {
    return { allowed: action.toolName === "fs.write" || action.toolName === "fs.execute" };
  }
  return { allowed: false, reason: "unsupported action" };
};

test("agent writes and executes remotely", async (t) => {
  const { session } = await setup(t);
  const agent = buildAgent(session, allowRemote);
  const result = await agent.run({ id: "remote-run" }, "write and run");
  assert.equal(result.output, "done");
  const { data } = await session.read("note.txt");
  assert.equal(data.toString(), "hello");
});

test("agent denied write has no remote effect", async (t) => {
  const { session } = await setup(t);
  const agent = buildAgent(session, (action) => {
    if (action.kind === "model.generate") return { allowed: true };
    return { allowed: false, reason: "write denied" };
  });
  await assert.rejects(
    () => agent.run({ id: "remote-denied" }, "write"),
    (error) => error instanceof PolicyDeniedError,
  );
  await assert.rejects(
    () => session.read("note.txt"),
    (error) => error.code === "NOT_FOUND",
  );
});
