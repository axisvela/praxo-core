import { randomUUID } from "node:crypto";

export const PROTOCOL_VERSION = "0.1.0";

export const CAPABILITIES = Object.freeze([
  "session.create",
  "session.attach",
  "session.close",
  "operations.get",
  "operations.cancel",
  "files.read",
  "files.write",
  "commands.execute",
]);

const TERMINAL = new Set(["succeeded", "failed", "canceled", "outcome_unknown"]);

const HTTP_CODES = new Map([
  [400, "INVALID_ARGUMENT"],
  [401, "UNAUTHENTICATED"],
  [403, "PERMISSION_DENIED"],
  [404, "NOT_FOUND"],
  [409, "CONFLICT"],
  [422, "CAPABILITY_UNSUPPORTED"],
  [429, "RESOURCE_EXHAUSTED"],
  [503, "UNAVAILABLE"],
  [504, "DEADLINE_EXCEEDED"],
]);

export class RemoteError extends Error {
  constructor(code, message, options = {}) {
    super(`remote workspace: ${code}: ${message}`);
    this.code = code;
    this.operationId = options.operationId ?? "";
  }
}

export class Config {
  constructor(options = {}) {
    this.endpoint = options.endpoint ?? "";
    this.sessionMode = options.sessionMode ?? "create";
    this.sessionId = options.sessionId ?? "";
    this.template = options.template ?? "";
    this.ttl = options.ttl ?? 60;
    this.cleanup = options.cleanup ?? "destroy";
    this.files = options.files ?? "read-write";
    this.execute = options.execute ?? true;
    this.network = options.network ?? "deny";
    this.commandTimeout = options.commandTimeout ?? 30;
    this.maxOutputBytes = options.maxOutputBytes ?? 1 << 20;
  }

  validate() {
    let parsed;
    try {
      parsed = new URL(this.endpoint);
    } catch {
      throw new RemoteError("INVALID_ARGUMENT", "endpoint is not a valid URL");
    }
    if (!["https:", "http:"].includes(parsed.protocol)) {
      throw new RemoteError("INVALID_ARGUMENT", `unsupported endpoint scheme ${parsed.protocol}`);
    }
    if (!parsed.hostname) throw new RemoteError("INVALID_ARGUMENT", "endpoint host is required");
    if (parsed.username || parsed.password) {
      throw new RemoteError("INVALID_ARGUMENT", "endpoint must not embed credentials");
    }
    if (parsed.search || parsed.hash) {
      throw new RemoteError("INVALID_ARGUMENT", "endpoint must not include query or fragment");
    }
    if (parsed.protocol === "http:" && !isLoopback(parsed.hostname)) {
      throw new RemoteError("INVALID_ARGUMENT", "plain http is limited to loopback");
    }
    if (!["create", "attach"].includes(this.sessionMode)) {
      throw new RemoteError("INVALID_ARGUMENT", `unsupported session mode ${this.sessionMode}`);
    }
    if (this.sessionMode === "create" && this.sessionId) {
      throw new RemoteError("INVALID_ARGUMENT", "create mode must not set a session id");
    }
    if (this.sessionMode === "attach" && !this.sessionId) {
      throw new RemoteError("INVALID_ARGUMENT", "attach mode requires a session id");
    }
    if (!(this.ttl > 0 && this.ttl <= 86400)) {
      throw new RemoteError("INVALID_ARGUMENT", "ttl must be within (0, 86400]");
    }
    if (!["destroy", "detach"].includes(this.cleanup)) {
      throw new RemoteError("INVALID_ARGUMENT", `unsupported cleanup ${this.cleanup}`);
    }
    if (this.sessionMode === "create" && this.cleanup !== "destroy") {
      throw new RemoteError("INVALID_ARGUMENT", "created sessions must be destroyed");
    }
    if (!["read", "read-write"].includes(this.files)) {
      throw new RemoteError("INVALID_ARGUMENT", `unsupported files mode ${this.files}`);
    }
    if (this.network !== "deny") {
      throw new RemoteError("INVALID_ARGUMENT", "only network deny is supported");
    }
    if (!(this.commandTimeout > 0 && this.commandTimeout <= 3600)) {
      throw new RemoteError("INVALID_ARGUMENT", "command timeout must be within (0, 3600]");
    }
    if (!(this.maxOutputBytes > 0 && this.maxOutputBytes <= 16 << 20)) {
      throw new RemoteError("INVALID_ARGUMENT", "max output bytes is out of range");
    }
  }
}

export class Client {
  constructor(endpoint, token, options = {}) {
    if (!token) throw new Error("token is required");
    this.base = endpoint.replace(/\/+$/, "");
    this.token = token;
    this.timeoutMs = options.timeoutMs ?? 10000;
  }

  async info() {
    return this.request("GET", "/info");
  }

  async createSession(request) {
    const key = request.idempotencyKey ?? "";
    if (!key) throw new RemoteError("INVALID_ARGUMENT", "idempotency key is required");
    return session(await this.request("POST", "/sessions", { body: request, key }));
  }

  async attachSession(sessionId) {
    return session(await this.request("POST", `/sessions/${encodeURIComponent(sessionId)}/attach`));
  }

  async getSession(sessionId) {
    return session(await this.request("GET", `/sessions/${encodeURIComponent(sessionId)}`));
  }

  async closeSession(sessionId, idempotencyKey) {
    if (!idempotencyKey) throw new RemoteError("INVALID_ARGUMENT", "idempotency key is required");
    return session(await this.request(
      "POST",
      `/sessions/${encodeURIComponent(sessionId)}/close`,
      { key: idempotencyKey },
    ));
  }

  async submitCommand(sessionId, request) {
    const key = request.idempotencyKey ?? "";
    if (!key) throw new RemoteError("INVALID_ARGUMENT", "idempotency key is required");
    return operation(await this.request(
      "POST",
      `/sessions/${encodeURIComponent(sessionId)}/operations`,
      { body: request, key },
    ));
  }

  async getOperation(operationId) {
    return operation(await this.request("GET", `/operations/${encodeURIComponent(operationId)}`));
  }

  async cancel(operationId, idempotencyKey) {
    if (!idempotencyKey) throw new RemoteError("INVALID_ARGUMENT", "idempotency key is required");
    return operation(await this.request(
      "POST",
      `/operations/${encodeURIComponent(operationId)}/cancel`,
      { key: idempotencyKey },
    ));
  }

  async readFile(sessionId, path) {
    const payload = await this.request(
      "GET",
      `/sessions/${encodeURIComponent(sessionId)}/files`,
      { query: { path } },
    );
    return {
      data: Buffer.from(payload.contentBase64 ?? "", "base64"),
      entry: fileEntry(payload),
    };
  }

  async writeFile(sessionId, path, data, expectedVersion = "") {
    const body = { contentBase64: Buffer.from(data).toString("base64") };
    if (expectedVersion) body.expectedVersion = expectedVersion;
    return fileEntry(await this.request(
      "PUT",
      `/sessions/${encodeURIComponent(sessionId)}/files`,
      { query: { path }, body },
    ));
  }

  async deleteFile(sessionId, path, recursive = false) {
    const query = { path };
    if (recursive) query.recursive = "true";
    await this.request("DELETE", `/sessions/${encodeURIComponent(sessionId)}/files`, { query });
  }

  async listEntries(sessionId, path = "") {
    const payload = await this.request(
      "GET",
      `/sessions/${encodeURIComponent(sessionId)}/entries`,
      { query: { path } },
    );
    return (payload.entries ?? []).map(fileEntry);
  }

  async open(config, idempotencyKey = "") {
    config.validate();
    if (config.sessionMode === "attach") {
      const attached = await this.attachSession(config.sessionId);
      return new RemoteSession(this, attached.id);
    }
    if (!idempotencyKey) {
      throw new RemoteError("INVALID_ARGUMENT", "idempotency key is required for create mode");
    }
    const capabilities = ["files.read"];
    if (config.files === "read-write") capabilities.push("files.write");
    if (config.execute) capabilities.push("commands.execute");
    const request = {
      idempotencyKey,
      ttlMs: Math.round(config.ttl * 1000),
      capabilities,
    };
    if (config.template) request.template = config.template;
    const created = await this.createSession(request);
    return new RemoteSession(this, created.id);
  }

  async request(method, path, options = {}) {
    const url = new URL(`${this.base}/workspace/v1${path}`);
    for (const [name, value] of Object.entries(options.query ?? {})) {
      if (value !== undefined) url.searchParams.set(name, value);
    }
    const headers = { Authorization: `Bearer ${this.token}` };
    if (options.key) headers["Idempotency-Key"] = options.key;
    let body;
    if (options.body !== undefined) {
      headers["Content-Type"] = "application/json";
      body = JSON.stringify(options.body);
    }
    let response;
    try {
      response = await fetch(url, {
        method,
        headers,
        body,
        redirect: "manual",
        signal: AbortSignal.timeout(this.timeoutMs),
      });
    } catch (error) {
      throw new RemoteError("UNAVAILABLE", error.message);
    }
    const text = await response.text();
    if (response.status >= 300) throw httpError(response.status, text);
    return text ? JSON.parse(text) : {};
  }
}

export class RemoteSession {
  constructor(client, id) {
    this.client = client;
    this.id = id;
  }

  async read(path) {
    return this.client.readFile(this.id, path);
  }

  async write(path, data, expectedVersion = "") {
    return this.client.writeFile(this.id, path, data, expectedVersion);
  }

  async entries(path = "") {
    return this.client.listEntries(this.id, path);
  }

  async delete(path, recursive = false) {
    await this.client.deleteFile(this.id, path, recursive);
  }

  async run(argv, options = {}) {
    const {
      cwd = "",
      timeout = 30,
      maxOutputBytes = 1 << 20,
      pollMs = 10,
    } = options;
    if (!Array.isArray(argv) || argv.length === 0) {
      throw new RemoteError("INVALID_ARGUMENT", "argv is required");
    }
    const request = {
      idempotencyKey: randomUUID(),
      argv: [...argv],
      timeoutMs: Math.round(timeout * 1000),
      maxOutputBytes,
    };
    if (cwd) request.dir = cwd;
    let current = await this.client.submitCommand(this.id, request);
    const deadline = Date.now() + timeout * 1000 + 5000;
    while (!TERMINAL.has(current.state)) {
      if (Date.now() > deadline) {
        try {
          await this.client.cancel(current.id, randomUUID());
        } catch {
          // Cancellation is best effort; the operation id remains the evidence.
        }
        throw new RemoteError("OUTCOME_UNKNOWN", "command did not reach a terminal state", {
          operationId: current.id,
        });
      }
      await sleep(pollMs);
      current = await this.client.getOperation(current.id);
    }
    if (current.state !== "succeeded") {
      throw new RemoteError(current.errorCode ?? "UNAVAILABLE", `operation ended ${current.state}`, {
        operationId: current.id,
      });
    }
    return current;
  }

  async close(idempotencyKey) {
    return this.client.closeSession(this.id, idempotencyKey);
  }
}

function isLoopback(hostname) {
  return hostname === "localhost" || hostname === "::1" || hostname.startsWith("127.");
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function session(payload) {
  return {
    id: String(payload.id ?? ""),
    state: payload.state ?? "",
    capabilities: [...(payload.capabilities ?? [])],
  };
}

function operation(payload) {
  return {
    id: String(payload.id ?? ""),
    sessionId: payload.sessionId ?? "",
    state: payload.state ?? "",
    revision: Number(payload.revision ?? 0),
    exitCode: payload.exitCode ?? null,
    stdout: payload.stdout ?? "",
    stderr: payload.stderr ?? "",
    errorCode: payload.error?.code ?? null,
  };
}

function fileEntry(payload) {
  return {
    path: payload.path ?? "",
    name: payload.name ?? "",
    size: Number(payload.size ?? 0),
    isDir: Boolean(payload.isDir ?? false),
    version: payload.version ?? "",
  };
}

function httpError(status, text) {
  try {
    const payload = JSON.parse(text);
    if (payload?.error?.code) {
      return new RemoteError(payload.error.code, payload.error.message ?? "", {
        operationId: payload.error.operationId ?? "",
      });
    }
  } catch {
    // Fall through to the status mapping.
  }
  return new RemoteError(HTTP_CODES.get(status) ?? "UNAVAILABLE", `unexpected status ${status}`);
}
