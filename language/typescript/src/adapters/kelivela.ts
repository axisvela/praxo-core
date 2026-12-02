import { randomUUID } from "node:crypto";
import {
  APIError,
  Client,
  CreateSandboxRequest,
  FileEntry,
  Operation,
  Sandbox,
  SubmitOperationRequest,
} from "@axisvela/kelivela-open";
import { Tool } from "../tool";
import { ToolSpec } from "../model";

export interface Config {
  endpoint: string;
  token: string;
  templateId: string;
  templateVersion: string;
  ttlSeconds?: number;
  capabilities?: string[];
  network?: string;
  isolation?: string;
  cleanup?: "destroy" | "detach";
  timeoutMs?: number;
  pollMs?: number;
}

export class Session {
  constructor(
    readonly client: Client,
    readonly sandbox: Sandbox,
    private readonly cleanup: "destroy" | "detach",
    private readonly pollMs: number
  ) {}

  get id(): string {
    return this.sandbox.id;
  }

  async read(path: string): Promise<Buffer> {
    return (await this.client.readFile(this.id, path)).data;
  }

  async write(path: string, data: Uint8Array, expectedVersion = ""): Promise<FileEntry> {
    return this.client.writeFile(this.id, path, data, expectedVersion);
  }

  async list(path = ""): Promise<FileEntry[]> {
    return this.client.listEntries(this.id, path);
  }

  async delete(path: string, recursive = false): Promise<void> {
    return this.client.deleteFile(this.id, path, recursive);
  }

  async execute(
    argv: string[],
    cwd = "",
    timeoutMs = 30_000,
    maxOutputBytes = 1 << 20
  ): Promise<Operation> {
    if (argv.length === 0) throw new Error("argv is required");
    const request: SubmitOperationRequest = {
      kind: "command",
      argv,
      timeoutMs,
      maxOutputBytes,
    };
    if (cwd) request.dir = cwd;
    let operation = await this.client.submitOperation(this.id, randomUUID(), request);
    operation = await this.client.waitOperation(operation.id, timeoutMs + 5000, this.pollMs);
    if (operation.state !== "succeeded") {
      throw new APIError(
        0,
        operation.error?.code ?? "UNAVAILABLE",
        `operation ended ${operation.state}`,
        { operationId: operation.id }
      );
    }
    return operation;
  }

  async close(idempotencyKey = ""): Promise<Sandbox> {
    if (this.cleanup === "detach") return this.sandbox;
    await this.client.closeSandbox(this.id, idempotencyKey || randomUUID());
    return this.client.waitSandboxClosed(this.id, 30_000, this.pollMs);
  }

  tools(): Tool[] {
    return [
      new ReadTool(this),
      new WriteTool(this),
      new ListTool(this),
      new DeleteTool(this),
      new ExecuteTool(this),
    ];
  }
}

export async function openSession(
  config: Config,
  idempotencyKey: string,
  client?: Client
): Promise<Session> {
  validate(config);
  if (!idempotencyKey) throw new Error("idempotencyKey is required");
  const value = client ?? new Client(config.endpoint, config.token, config.timeoutMs);
  const request: CreateSandboxRequest = {
    templateId: config.templateId,
    templateVersion: config.templateVersion,
    ttlSeconds: config.ttlSeconds ?? 60,
    capabilities: config.capabilities ?? [
      "files.read",
      "files.write",
      "commands.execute",
    ],
    requirements: {
      network: config.network ?? "deny",
      isolation: config.isolation ?? "none",
    },
  };
  let sandbox = await value.createSandbox(idempotencyKey, request);
  sandbox = await value.waitSandbox(sandbox.id, 30_000, config.pollMs ?? 50);
  if (sandbox.state !== "ready") {
    throw new APIError(0, "UNAVAILABLE", `sandbox is ${sandbox.state}`);
  }
  return new Session(value, sandbox, config.cleanup ?? "destroy", config.pollMs ?? 50);
}

export async function attachSession(
  config: Config,
  sandboxId: string,
  client?: Client
): Promise<Session> {
  validate(config);
  const value = client ?? new Client(config.endpoint, config.token, config.timeoutMs);
  return new Session(
    value,
    await value.attachSandbox(sandboxId),
    config.cleanup ?? "destroy",
    config.pollMs ?? 50
  );
}

abstract class RemoteTool implements Tool {
  abstract readonly name: string;
  abstract readonly description: string;
  readonly parameters?: Record<string, unknown>;
  readonly risk?: string;

  constructor(protected readonly session: Session) {}

  abstract invoke(args: Record<string, unknown>): Promise<unknown>;

  spec(): ToolSpec {
    const spec: ToolSpec = { name: this.name, description: this.description };
    if (this.parameters) spec.parameters = this.parameters;
    if (this.risk) spec.risk = this.risk;
    return spec;
  }
}

class ReadTool extends RemoteTool {
  readonly name = "fs.read";
  readonly description = "Read a UTF-8 file from the remote sandbox.";
  readonly parameters = {
    type: "object",
    required: ["path"],
    properties: { path: { type: "string" } },
  };

  async invoke(args: Record<string, unknown>): Promise<unknown> {
    const path = String(args.path ?? "");
    const data = await this.session.read(path);
    return {
      path,
      content: data.toString("utf8"),
      bytes: data.length,
    };
  }
}

class WriteTool extends RemoteTool {
  readonly name = "fs.write";
  readonly description = "Write a UTF-8 file in the remote sandbox.";
  readonly risk = "write";
  readonly parameters = {
    type: "object",
    required: ["path", "content"],
    properties: {
      path: { type: "string" },
      content: { type: "string" },
    },
  };

  async invoke(args: Record<string, unknown>): Promise<unknown> {
    const entry = await this.session.write(
      String(args.path ?? ""),
      Buffer.from(String(args.content ?? ""), "utf8")
    );
    return { path: entry.path, size: entry.size, version: entry.version };
  }
}

class ListTool extends RemoteTool {
  readonly name = "fs.list";
  readonly description = "List files in a remote sandbox directory.";
  readonly parameters = {
    type: "object",
    properties: { path: { type: "string" } },
  };

  async invoke(args: Record<string, unknown>): Promise<unknown> {
    const entries = await this.session.list(String(args.path ?? ""));
    return {
      entries: entries.map((entry) => ({
        path: entry.path,
        name: entry.name,
        size: entry.size,
        isDir: entry.isDir,
      })),
    };
  }
}

class DeleteTool extends RemoteTool {
  readonly name = "fs.delete";
  readonly description = "Delete a file or directory in the remote sandbox.";
  readonly risk = "write";
  readonly parameters = {
    type: "object",
    required: ["path"],
    properties: {
      path: { type: "string" },
      recursive: { type: "boolean" },
    },
  };

  async invoke(args: Record<string, unknown>): Promise<unknown> {
    const path = String(args.path ?? "");
    await this.session.delete(path, Boolean(args.recursive));
    return { path, status: "deleted" };
  }
}

class ExecuteTool extends RemoteTool {
  readonly name = "fs.execute";
  readonly description = "Execute a command in the remote sandbox.";
  readonly risk = "execute";
  readonly parameters = {
    type: "object",
    required: ["command"],
    properties: {
      command: { type: "array", items: { type: "string" } },
      cwd: { type: "string" },
      timeoutMs: { type: "integer" },
    },
  };

  async invoke(args: Record<string, unknown>): Promise<unknown> {
    const command = Array.isArray(args.command)
      ? args.command.map((item) => String(item))
      : [];
    const operation = await this.session.execute(
      command,
      String(args.cwd ?? ""),
      Number(args.timeoutMs ?? 30_000)
    );
    return {
      exitCode: operation.exitCode,
      stdout: operation.stdout,
      stderr: operation.stderr,
    };
  }
}

function validate(config: Config): void {
  let parsed: URL;
  try {
    parsed = new URL(config.endpoint);
  } catch {
    throw new Error("endpoint must be a valid URL");
  }
  if (!["https:", "http:"].includes(parsed.protocol)) {
    throw new Error("endpoint must use https or loopback http");
  }
  if (parsed.protocol === "http:" && !isLoopback(parsed.hostname)) {
    throw new Error("plain http is limited to loopback");
  }
  if (!config.token) throw new Error("token is required");
  if (!config.templateId || !config.templateVersion) {
    throw new Error("template id and version are required");
  }
  const ttl = config.ttlSeconds ?? 60;
  if (!(ttl > 0 && ttl <= 86400)) throw new Error("ttlSeconds is out of range");
  if (!["destroy", "detach"].includes(config.cleanup ?? "destroy")) {
    throw new Error("cleanup must be destroy or detach");
  }
}

function isLoopback(host: string): boolean {
  return host === "localhost" || host === "127.0.0.1" || host === "::1";
}

export { APIError, Client, CreateSandboxRequest, SubmitOperationRequest };
export type { FileEntry, Operation, Sandbox };
