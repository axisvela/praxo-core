const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawn } = require("node:child_process");
const test = require("node:test");
const api = require("../dist/contract04");
const { McpClient } = require("../dist/adapters/mcp");
const { McpStreamableHTTPTransport } = require("../dist/adapters/mcp-http");
const { PolicyDeniedError } = require("../dist/errors");
const fixtures = path.resolve(__dirname, "../../../spec/portable-config/fixtures");
const python = process.env.PYTHON ?? (process.platform === "win32" ? "python" : "python3");

async function httpFixture(log) {
  const child = spawn(python, [path.join(fixtures, "fake_mcp_http_server.py"), "--exit-on-delete"], {
    env: { ...process.env, PRAXO_FAKE_MCP_LOG: log }, stdio: ["ignore", "pipe", "pipe"],
  });
  child.stderr.resume();
  const endpoint = await new Promise((resolve, reject) => {
    let text = "";
    const timer = setTimeout(() => { child.kill(); reject(new Error("fixture startup timeout")); }, 40000);
    child.once("error", error => { clearTimeout(timer); reject(error); });
    child.once("exit", () => { clearTimeout(timer); reject(new Error("fixture exited before startup")); });
    child.stdout.on("data", data => {
      text += data;
      if (!text.includes("\n")) return;
      clearTimeout(timer);
      try { resolve(JSON.parse(text.split("\n")[0]).url); } catch (error) { reject(error); }
    });
  });
  return { endpoint, child };
}

for (const transport of ["stdio", "http"]) {
  test(`contract04 ${transport} MCP handshake, Agent allow/deny and owned cleanup`, { timeout: 120000 }, async () => {
    for (const allowed of [true, false]) {
      const temp = fs.mkdtempSync(path.join(process.env.PRAXO_TEST_TEMP ?? os.tmpdir(), "praxo-contract04-mcp-"));
      const log = path.join(temp, "requests.jsonl");
      let server, result, client;
      try {
        if (transport === "http") server = await httpFixture(log);
        let effects = 0;
        const doc = {
          apiVersion: "praxo.config/v1", contractVersion: "0.4.0",
          agent: {
            model: { adapter: "fixture", model: "fixture" },
            governance: { policy: { mode: "required", binding: "policy.echo.v1" },
              toolScope: { mode: "named", names: ["echo"] } },
            tools: [{ name: "echo", binding: "tool.echo.v1" }],
          },
          mcpServers: [{ id: "echo.v1", binding: "mcp.echo.v1", transport: "host-bound",
            capabilities: ["tools.list", "tools.call"] }],
        };
        result = await api.load(JSON.stringify(doc), {
          openTimeoutMs: 30000,
          cleanupTimeoutMs: 5000,
          bindings: {
            model: () => ({ generate: async request => {
              const output = request.messages.find(message => message.role === "tool");
              return output ? { message: { role: "assistant", content: "done" } }
                : { message: { role: "assistant", toolCalls: [{ id: "echo-1", name: "echo", arguments: { text: "é😀" } }] } };
            } }),
            tool: name => ({ name, description: name, invoke: async args => {
              effects++;
              assert.equal(await client.callTool("echo", args), "é😀");
              return "echoed";
            } }),
            policy: () => ({ authorize: action => ({ allowed: action.kind !== "tool.invoke" || allowed }) }),
            mcpPlanner: (id, binding) => ({
              binding: { id, binding, capabilities: ["tools.list", "tools.call"] },
              open: async () => {
                const options = transport === "stdio" ? {
                  command: python, args: [path.join(fixtures, "fake_mcp_server.py"), "--mode", "contract"],
                  env: { ...process.env, PRAXO_FAKE_MCP_LOG: log }, timeoutMs: 15000,
                } : { transport: new McpStreamableHTTPTransport({ endpoint: server.endpoint }), timeoutMs: 15000 };
                client = await McpClient.connect(options);
                try {
                  assert.deepEqual((await client.listTools()).map(tool => tool.name), ["echo", "add", "fail", "multi"]);
                } catch { throw new api.PartialResourceError(client); }
                return client;
              },
            }),
          },
        });
        if (allowed) assert.equal((await result.agent.run({ id: "mcp" }, "run")).output, "done");
        else await assert.rejects(result.agent.run({ id: "mcp" }, "run"), PolicyDeniedError);
        assert.equal(effects, allowed ? 1 : 0);
        assert.deepEqual(await result.report.release(), []);
        assert.deepEqual(await result.report.release(), []);
        assert.equal(client.closed, true);
        const messages = fs.readFileSync(log, "utf8").trim().split("\n").map(line => JSON.parse(line));
        assert.ok(messages.some(item => item.method === "initialize"));
        assert.ok(messages.some(item => item.method === "tools/list"));
        assert.equal(messages.filter(item => item.method === "tools/call").length, allowed ? 1 : 0);
        if (transport === "http") assert.equal(messages.filter(item => item.method === "DELETE").length, 1);
      } finally {
        await result?.report.release();
        if (server && server.child.exitCode === null) {
          await new Promise(resolve => {
            const timer = setTimeout(() => { server.child.kill(); resolve(); }, 2000);
            server.child.once("close", () => { clearTimeout(timer); resolve(); });
          });
        }
        fs.rmSync(temp, { recursive: true, force: true });
      }
    }
  });
}
