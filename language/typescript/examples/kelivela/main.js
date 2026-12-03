const adapter = require("../../dist/adapters/kelivela");

class FakeClient {
  constructor() {
    this.files = new Map();
    this.closed = false;
  }
  async createSandbox() {
    return { id: "sbx-demo", state: "creating" };
  }
  async waitSandbox(id) {
    return { id, state: "ready" };
  }
  async attachSandbox(id) {
    return { id, state: "ready" };
  }
  async readFile(id, path) {
    const data = this.files.get(path);
    return { data, entry: { path, name: path, size: data.length } };
  }
  async writeFile(id, path, data) {
    this.files.set(path, Buffer.from(data));
    return { path, name: path, size: data.length, version: "1" };
  }
  async listEntries(id, root = "") {
    return [...this.files.entries()]
      .filter(([path]) => path.startsWith(root))
      .map(([path, data]) => ({
        path,
        name: path,
        size: data.length,
      }));
  }
  async deleteFile(id, path, recursive = false) {
    if (recursive) {
      for (const name of this.files.keys()) {
        if (name.startsWith(path)) this.files.delete(name);
      }
    } else {
      this.files.delete(path);
    }
  }
  async submitOperation() {
    return { id: "op-demo", state: "queued" };
  }
  async waitOperation() {
    return {
      id: "op-demo",
      state: "succeeded",
      exitCode: 0,
      stdout: "ok\n",
      stderr: "",
    };
  }
  async closeSandbox() {
    this.closed = true;
    return { id: "sbx-demo", state: "closed" };
  }
  async waitSandboxClosed() {
    return { id: "sbx-demo", state: "closed" };
  }
}

async function main() {
  const client = new FakeClient();
  const session = await adapter.openSession(
    {
      endpoint: "https://kelivela.test",
      token: "demo-token",
      templateId: "node",
      templateVersion: "22",
      ttlSeconds: 60,
      cleanup: "destroy",
    },
    "open-demo",
    client
  );
  await session.write("notes.txt", Buffer.from("hello from KELIVELA"));
  const data = await session.read("notes.txt");
  if (data.toString() !== "hello from KELIVELA") throw new Error("read");
  const operation = await session.execute(["sh", "-c", "printf ok"], "", 3000);
  if (operation.stdout !== "ok\n") throw new Error("execute");
  const tools = session.tools();
  if (tools.length !== 5) throw new Error("tools");
  const read = await tools[0].invoke({ path: "notes.txt" });
  if (read.content !== "hello from KELIVELA") throw new Error("tool read");
  const listing = await tools[2].invoke({ path: "" });
  if (listing.entries.length !== 1) throw new Error("tool list");
  await session.close("close-demo");
  if (!client.closed) throw new Error("close");
  console.log("kelivela example: ok");
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
