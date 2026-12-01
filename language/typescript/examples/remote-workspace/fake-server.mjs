import http from "node:http";
import path from "node:path";

import { CAPABILITIES, PROTOCOL_VERSION } from "./client.mjs";

export const TOKEN = "test-token";

class HttpError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export async function startFakeServer() {
  const state = {
    sessions: new Map(),
    files: new Map(),
    operations: new Map(),
    sessionKeys: new Map(),
    operationKeys: new Map(),
    sessionSeq: 0,
    operationSeq: 0,
  };
  const server = http.createServer((request, response) => {
    handle(request, response, state).catch((error) => {
      if (error instanceof HttpError) {
        sendError(response, error.status, error.code, error.message);
        return;
      }
      sendError(response, 500, "UNAVAILABLE", "internal error");
    });
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const address = server.address();
  return {
    url: `http://127.0.0.1:${address.port}`,
    close: () => new Promise((resolve) => server.close(resolve)),
  };
}

async function handle(request, response, state) {
  const parsed = new URL(request.url, "http://localhost");
  const parts = parsed.pathname.split("/").filter(Boolean);
  const method = request.method ?? "GET";
  if (parts[0] !== "workspace" || parts[1] !== "v1") {
    throw new HttpError(404, "NOT_FOUND", "unknown route");
  }
  if (method === "GET" && parts.length === 3 && parts[2] === "info") {
    send(response, 200, { protocolVersion: PROTOCOL_VERSION, capabilities: [...CAPABILITIES] });
    return;
  }
  if (request.headers.authorization !== `Bearer ${TOKEN}`) {
    throw new HttpError(401, "UNAUTHENTICATED", "authentication failed");
  }
  const body = await readJson(request);
  if (method === "POST" && parts.length === 3 && parts[2] === "sessions") {
    return createSession(response, state, request, body);
  }
  if (parts[2] === "sessions" && parts.length >= 4) {
    const sessionId = decodeURIComponent(parts[3]);
    if (method === "GET" && parts.length === 4) {
      return getSession(response, state, sessionId);
    }
    if (parts.length === 5) {
      const action = parts[4];
      if (method === "POST" && action === "attach") {
        return attachSession(response, state, sessionId);
      }
      if (method === "POST" && action === "close") {
        return closeSession(response, state, sessionId, request, body);
      }
      if (method === "POST" && action === "operations") {
        return submitCommand(response, state, sessionId, request, body);
      }
      if (action === "files") {
        return files(response, state, method, sessionId, parsed, body);
      }
      if (method === "GET" && action === "entries") {
        return entries(response, state, sessionId, parsed);
      }
    }
  }
  if (parts[2] === "operations" && parts.length >= 4) {
    const operationId = decodeURIComponent(parts[3]);
    if (method === "GET" && parts.length === 4) {
      return getOperation(response, state, operationId);
    }
    if (method === "POST" && parts.length === 5 && parts[4] === "cancel") {
      return cancelOperation(response, state, operationId, request, body);
    }
  }
  throw new HttpError(404, "NOT_FOUND", "unknown route");
}

function createSession(response, state, request, body) {
  const key = idempotencyKey(request, body);
  if (!key) throw new HttpError(400, "INVALID_ARGUMENT", "idempotency key is required");
  const existing = state.sessionKeys.get(key);
  if (existing) {
    send(response, 201, state.sessions.get(existing));
    return;
  }
  state.sessionSeq += 1;
  const id = `ws-${state.sessionSeq}`;
  const value = {
    id,
    state: "ready",
    createdAt: now(),
    expiresAt: now(),
    capabilities: body.capabilities ?? ["files.read", "files.write", "commands.execute"],
    limits: { maxFileBytes: 4 << 20, maxOutputBytes: 1 << 20, commandTimeoutMs: 30000 },
  };
  state.sessions.set(id, value);
  state.files.set(id, new Map());
  state.sessionKeys.set(key, id);
  send(response, 201, value);
}

function getSession(response, state, sessionId) {
  const session = state.sessions.get(sessionId);
  if (!session) throw new HttpError(404, "NOT_FOUND", "session not found");
  send(response, 200, session);
}

function attachSession(response, state, sessionId) {
  const session = state.sessions.get(sessionId);
  if (!session) throw new HttpError(404, "NOT_FOUND", "session not found");
  if (session.state !== "ready") {
    throw new HttpError(409, "CONFLICT", `session is ${session.state}`);
  }
  send(response, 200, session);
}

function closeSession(response, state, sessionId, request, body) {
  if (!idempotencyKey(request, body)) {
    throw new HttpError(400, "INVALID_ARGUMENT", "idempotency key is required");
  }
  const session = state.sessions.get(sessionId);
  if (!session) throw new HttpError(404, "NOT_FOUND", "session not found");
  session.state = "closed";
  state.files.delete(sessionId);
  send(response, 200, session);
}

function submitCommand(response, state, sessionId, request, body) {
  const session = state.sessions.get(sessionId);
  if (!session) throw new HttpError(404, "NOT_FOUND", "session not found");
  if (session.state !== "ready") {
    throw new HttpError(409, "CONFLICT", `session is ${session.state}`);
  }
  if (!session.capabilities.includes("commands.execute")) {
    throw new HttpError(403, "PERMISSION_DENIED", "session lacks commands.execute");
  }
  if (!Array.isArray(body.argv) || body.argv.length === 0 || !body.argv.every((item) => typeof item === "string")) {
    throw new HttpError(400, "INVALID_ARGUMENT", "argv is required");
  }
  const key = idempotencyKey(request, body);
  if (!key) throw new HttpError(400, "INVALID_ARGUMENT", "idempotency key is required");
  const existing = state.operationKeys.get(key);
  if (existing) {
    send(response, 202, state.operations.get(existing));
    return;
  }
  state.operationSeq += 1;
  const id = `op-${state.operationSeq}`;
  const value = {
    id,
    sessionId,
    kind: "command",
    state: "succeeded",
    revision: 2,
    exitCode: 0,
    stdout: body.argv.join(" "),
    stderr: "",
    createdAt: now(),
    updatedAt: now(),
  };
  state.operations.set(id, value);
  state.operationKeys.set(key, id);
  send(response, 202, value);
}

function getOperation(response, state, operationId) {
  const operation = state.operations.get(operationId);
  if (!operation) throw new HttpError(404, "NOT_FOUND", "operation not found");
  send(response, 200, operation);
}

function cancelOperation(response, state, operationId, request, body) {
  if (!idempotencyKey(request, body)) {
    throw new HttpError(400, "INVALID_ARGUMENT", "idempotency key is required");
  }
  const operation = state.operations.get(operationId);
  if (!operation) throw new HttpError(404, "NOT_FOUND", "operation not found");
  if (!["succeeded", "failed", "canceled", "outcome_unknown"].includes(operation.state)) {
    operation.state = "canceled";
    operation.revision += 1;
  }
  send(response, 200, operation);
}

function files(response, state, method, sessionId, parsed, body) {
  const session = state.sessions.get(sessionId);
  if (!session) throw new HttpError(404, "NOT_FOUND", "session not found");
  const store = state.files.get(sessionId);
  if (!store) throw new HttpError(409, "CONFLICT", `session is ${session.state}`);
  const rawPath = parsed.searchParams.get("path") ?? "";
  if (method === "GET") {
    const target = cleanPath(rawPath, false);
    const item = store.get(target);
    if (!item) throw new HttpError(404, "NOT_FOUND", "file not found");
    send(response, 200, filePayload(target, item));
    return;
  }
  if (method === "PUT") {
    const target = cleanPath(rawPath, false);
    const data = Buffer.from(body.contentBase64 ?? "", "base64");
    const current = store.get(target);
    const expected = body.expectedVersion ?? "";
    if (expected && (!current || String(current.version) !== expected)) {
      throw new HttpError(409, "CONFLICT", "file version conflict");
    }
    const item = { data, version: (current?.version ?? 0) + 1 };
    store.set(target, item);
    send(response, 200, filePayload(target, item));
    return;
  }
  if (method === "DELETE") {
    const target = cleanPath(rawPath, false);
    if (store.delete(target)) {
      send(response, 204);
      return;
    }
    const prefix = `${target}/`;
    const children = [...store.keys()].filter((name) => name.startsWith(prefix));
    if (children.length === 0) throw new HttpError(404, "NOT_FOUND", "path not found");
    if (parsed.searchParams.get("recursive") !== "true") {
      throw new HttpError(409, "CONFLICT", "directory is not empty");
    }
    for (const name of children) store.delete(name);
    send(response, 204);
    return;
  }
  throw new HttpError(405, "INVALID_ARGUMENT", "method not allowed");
}

function entries(response, state, sessionId, parsed) {
  const session = state.sessions.get(sessionId);
  if (!session) throw new HttpError(404, "NOT_FOUND", "session not found");
  const store = state.files.get(sessionId);
  if (!store) throw new HttpError(409, "CONFLICT", `session is ${session.state}`);
  const root = cleanPath(parsed.searchParams.get("path") ?? "", true);
  const prefix = root ? `${root}/` : "";
  const seen = new Map();
  for (const [name, item] of store) {
    if (root && !name.startsWith(prefix)) continue;
    const rest = root ? name.slice(prefix.length) : name;
    if (!rest) continue;
    const split = rest.split("/", 2);
    const child = root ? `${root}/${split[0]}` : split[0];
    if (split.length === 1) {
      seen.set(child, {
        path: child,
        name: split[0],
        isDir: false,
        size: item.data.length,
        version: String(item.version),
      });
    } else {
      seen.set(child, { path: child, name: split[0], isDir: true, size: 0 });
    }
  }
  if (root && seen.size === 0) throw new HttpError(404, "NOT_FOUND", "directory not found");
  send(response, 200, {
    entries: [...seen.values()].sort((left, right) => left.path.localeCompare(right.path)),
  });
}

function cleanPath(value, allowRoot) {
  if (!value) {
    if (allowRoot) return "";
    throw new HttpError(400, "INVALID_ARGUMENT", "path is required");
  }
  if (value.startsWith("/") || value.includes("\\") || value.includes("\0")) {
    throw new HttpError(400, "INVALID_ARGUMENT", "path must be relative POSIX");
  }
  const normalized = path.posix.normalize(value);
  if (normalized === ".") {
    if (allowRoot) return "";
    throw new HttpError(400, "INVALID_ARGUMENT", "path is required");
  }
  if (normalized === ".." || normalized.startsWith("../")) {
    throw new HttpError(400, "INVALID_ARGUMENT", "path escapes the session root");
  }
  return normalized;
}

function idempotencyKey(request, body) {
  return request.headers["idempotency-key"] ?? body.idempotencyKey ?? "";
}

async function readJson(request) {
  const chunks = [];
  for await (const chunk of request) chunks.push(chunk);
  if (chunks.length === 0) return {};
  try {
    const value = JSON.parse(Buffer.concat(chunks).toString("utf8"));
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      throw new Error("not an object");
    }
    return value;
  } catch {
    throw new HttpError(400, "INVALID_ARGUMENT", "invalid request body");
  }
}

function filePayload(target, item) {
  return {
    path: target,
    name: path.posix.basename(target),
    size: item.data.length,
    version: String(item.version),
    contentBase64: item.data.toString("base64"),
  };
}

function now() {
  return new Date().toISOString();
}

function send(response, status, payload) {
  const body = payload === undefined ? "" : JSON.stringify(payload);
  response.writeHead(status, {
    "content-type": "application/json",
    "content-length": Buffer.byteLength(body),
  });
  response.end(body);
}

function sendError(response, status, code, message, operationId = "") {
  const error = { code, message };
  if (operationId) error.operationId = operationId;
  send(response, status, { error });
}
