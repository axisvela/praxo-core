const assert = require("node:assert/strict");
const test = require("node:test");

let adapter;
try {
  adapter = require("../dist/adapters/kelivela");
} catch (error) {
  if (error.code !== "MODULE_NOT_FOUND") throw error;
}

class FakeClient {
  constructor() {
    this.files = new Map();
    this.closed = [];
    this.operationState = "succeeded";
  }
  async createSandbox() {
    return { id: "sbx-1", state: "creating" };
  }
  async waitSandbox(id) {
    return { id, state: "ready" };
  }
  async attachSandbox(id) {
    return { id, state: "ready" };
  }
  async readFile(id, path) {
    return {
      data: Buffer.from(this.files.get(path)),
      entry: { path, name: path, isDir: false, size: this.files.get(path).length },
    };
  }
  async writeFile(id, path, data) {
    this.files.set(path, Buffer.from(data));
    return { path, name: path, isDir: false, size: data.length, version: "1" };
  }
  async listEntries(id, root = "") {
    return [...this.files.entries()]
      .filter(([path]) => path.startsWith(root))
      .map(([path, data]) => ({ path, name: path, isDir: false, size: data.length }));
  }
  async deleteFile(id, path, recursive = false) {
    if (recursive) {
      for (const name of this.files.keys()) if (name.startsWith(path)) this.files.delete(name);
    } else {
      this.files.delete(path);
    }
  }
  async submitOperation() {
    return { id: "op-1", state: "queued" };
  }
  async waitOperation() {
    return {
      id: "op-1",
      state: this.operationState,
      exitCode: this.operationState === "succeeded" ? 0 : undefined,
      stdout: this.operationState === "succeeded" ? "ok" : "",
      stderr: "",
    };
  }
  async closeSandbox(id) {
    this.closed.push(id);
    return { id, state: "closed" };
  }
  async waitSandboxClosed(id) {
    return { id, state: "closed" };
  }
}

function config(overrides = {}) {
  return {
    endpoint: "http://127.0.0.1:18080",
    token: "token",
    templateId: "reference",
    templateVersion: "1",
    ...overrides,
  };
}

test("KELIVELA adapter tools", { skip: !adapter && "SDK not installed" }, async () => {
  const client = new FakeClient();
  const session = await adapter.openSession(config(), "create", client);
  assert.equal(session.id, "sbx-1");
  const tools = Object.fromEntries(session.tools().map((tool) => [tool.name, tool]));
  assert.deepEqual(
    Object.keys(tools).sort(),
    ["fs.delete", "fs.execute", "fs.list", "fs.read", "fs.write"]
  );
  const write = await tools["fs.write"].invoke({ path: "a.txt", content: "hello" });
  assert.equal(write.size, 5);
  const read = await tools["fs.read"].invoke({ path: "a.txt" });
  assert.equal(read.content, "hello");
  const listed = await tools["fs.list"].invoke({});
  assert.equal(listed.entries[0].path, "a.txt");
  await tools["fs.delete"].invoke({ path: "a.txt" });
  assert.equal(client.files.size, 0);
  const executed = await tools["fs.execute"].invoke({ command: ["echo", "ok"] });
  assert.equal(executed.stdout, "ok");
});

test("KELIVELA adapter close modes", { skip: !adapter && "SDK not installed" }, async () => {
  const client = new FakeClient();
  const session = await adapter.openSession(config(), "create", client);
  await session.close("close");
  assert.deepEqual(client.closed, ["sbx-1"]);
  const detached = new FakeClient();
  const detachedSession = await adapter.openSession(config({ cleanup: "detach" }), "detach", detached);
  await detachedSession.close();
  assert.deepEqual(detached.closed, []);
});
