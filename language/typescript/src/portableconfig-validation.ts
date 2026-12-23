import * as fs from "node:fs";

export const PORTABLE_CONFIG_API_VERSION = "praxo.config/v1";

export const MAX_PORTABLE_INT = 2147483647;
export const MAX_INPUT_BYTES = 1 << 20;
export const MAX_DEPTH = 64;
const SEMVER = /^[0-9]+\.[0-9]+\.[0-9]+$/;
const ENV_NAME = /^[A-Za-z_][A-Za-z0-9_]*$/;
const REQUIREMENT = /^[a-z0-9][a-z0-9.-]*$/;
const EXTENSION_ID = /^[a-z][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)+\.v[0-9]+$/;

const STAGE_ORDER: Record<string, number> = {
  parse: 0,
  schema: 1,
  semantics: 2,
  binding: 3,
  run: 4,
};

export type Stage = "parse" | "schema" | "semantics" | "binding" | "run";
export type PathPart = string | number;

export interface Diagnostic {
  stage: Stage;
  code: string;
  path: PathPart[];
  message: string;
}

class ConfigParseError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

export function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isInt(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value);
}

function hasNull(value: unknown): boolean {
  if (value === null) return true;
  if (Array.isArray(value)) return value.some(hasNull);
  if (isRecord(value)) return Object.values(value).some(hasNull);
  return false;
}

function bindingSafe(value: unknown): boolean {
  if (typeof value !== "string" || value === "" || value.startsWith(".")) {
    return false;
  }
  return !["://", "/", "\\", " ", "\t", "\n"].some((token) => value.includes(token));
}

function hasDuplicateKeys(text: string): boolean {
  interface Context {
    object: boolean;
    keys: Set<string>;
    expectKey: boolean;
  }
  const stack: Context[] = [];
  let index = 0;
  while (index < text.length) {
    const char = text[index];
    if (char === '"') {
      let end = index + 1;
      while (end < text.length) {
        if (text[end] === "\\") {
          end += 2;
          continue;
        }
        if (text[end] === '"') break;
        end += 1;
      }
      if (end >= text.length) return false;
      let decoded: unknown;
      try {
        decoded = JSON.parse(text.slice(index, end + 1));
      } catch {
        return false;
      }
      index = end + 1;
      const top = stack[stack.length - 1];
      if (top?.object && top.expectKey) {
        let next = index;
        while (next < text.length && /\s/.test(text[next])) next += 1;
        if (text[next] === ":") {
          if (typeof decoded === "string") {
            if (top.keys.has(decoded)) return true;
            top.keys.add(decoded);
          }
          top.expectKey = false;
        }
      }
      continue;
    }
    if (char === "{") {
      stack.push({ object: true, keys: new Set(), expectKey: true });
    } else if (char === "[") {
      stack.push({ object: false, keys: new Set(), expectKey: false });
    } else if (char === "}" || char === "]") {
      stack.pop();
    } else if (char === ",") {
      const top = stack[stack.length - 1];
      if (top?.object) top.expectKey = true;
    }
    if (stack.length > MAX_DEPTH) {
      throw new ConfigParseError("CONFIG_JSON_TOO_DEEP", "configuration exceeds the nesting limit");
    }
    index += 1;
  }
  return false;
}

function decodeUtf8(data: string | Uint8Array): string {
  if (typeof data === "string") return data;
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(data);
  } catch {
    throw new ConfigParseError("CONFIG_JSON_INVALID_UTF8", "configuration is not valid UTF-8");
  }
}

export function parseDocument(data: string | Uint8Array): Record<string, unknown> {
  if (typeof data === "string" ? data.length > MAX_INPUT_BYTES : data.byteLength > MAX_INPUT_BYTES) {
    throw new ConfigParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit");
  }
  const text = decodeUtf8(data);
  if (Buffer.byteLength(text, "utf8") > MAX_INPUT_BYTES) {
    throw new ConfigParseError("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit");
  }
  if (hasDuplicateKeys(text)) {
    throw new ConfigParseError("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON key");
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text, (_key, value: unknown) => {
      if (typeof value === "number" && !Number.isFinite(value)) {
        throw new ConfigParseError("CONFIG_JSON_INVALID", "non-finite numbers are not allowed");
      }
      return value;
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : "";
    const code = message.includes("after JSON") ? "CONFIG_JSON_TRAILING" : "CONFIG_JSON_INVALID";
    throw new ConfigParseError(code, "configuration is not valid JSON");
  }
  if (!isRecord(parsed)) {
    throw new ConfigParseError("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object");
  }
  return parsed;
}

function schemaDiagnostics(document: Record<string, unknown>): Diagnostic[] {
  const out: Diagnostic[] = [];
  const add = (path: PathPart[], message: string) =>
    out.push({ stage: "schema", code: "CONFIG_SCHEMA_INVALID", path, message });
  const unknown = (value: unknown, allowed: string[], path: PathPart[]) => {
    if (isRecord(value)) {
      for (const key of Object.keys(value)) {
        if (!allowed.includes(key)) add([...path, key], "unknown field");
      }
    }
  };

  unknown(document, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"], []);
  if (hasNull(document)) add([], "null is not a supported value");
  if (document.apiVersion !== PORTABLE_CONFIG_API_VERSION) {
    add(["apiVersion"], "unsupported apiVersion");
  }
  if (typeof document.contractVersion !== "string" || !SEMVER.test(document.contractVersion)) {
    add(["contractVersion"], "contractVersion must be a semantic version");
  }

  if (!isRecord(document.agent)) {
    add(["agent"], "agent is required");
    return out;
  }
  const agent = document.agent;
  unknown(agent, ["model", "governance", "tools", "limits", "requirements"], ["agent"]);

  const model = isRecord(agent.model) ? agent.model : {};
  if (!isRecord(agent.model)) add(["agent", "model"], "model is required");
  unknown(model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"], ["agent", "model"]);
  if (typeof model.adapter !== "string" || model.adapter === "") {
    add(["agent", "model", "adapter"], "adapter is required");
  }
  if (typeof model.model !== "string" || model.model === "") {
    add(["agent", "model", "model"], "model is required");
  }
  if (
    model.baseUrl !== undefined &&
    !(typeof model.baseUrl === "string" && /^https?:\/\//.test(model.baseUrl))
  ) {
    add(["agent", "model", "baseUrl"], "baseUrl must be an HTTP(S) URL");
  }
  if (model.credentials !== undefined) {
    if (!isRecord(model.credentials)) {
      add(["agent", "model", "credentials"], "credentials must be an object");
    } else {
      unknown(model.credentials, ["apiKeyEnv"], ["agent", "model", "credentials"]);
      const apiKeyEnv = model.credentials.apiKeyEnv;
      if (typeof apiKeyEnv !== "string" || !ENV_NAME.test(apiKeyEnv)) {
        add(["agent", "model", "credentials", "apiKeyEnv"], "apiKeyEnv must be an environment variable name");
      }
    }
  }
  if (
    model.timeoutMs !== undefined &&
    (!isInt(model.timeoutMs) || model.timeoutMs < 1 || model.timeoutMs > MAX_PORTABLE_INT)
  ) {
    add(["agent", "model", "timeoutMs"], "timeoutMs is outside the portable range");
  }

  const governance = isRecord(agent.governance) ? agent.governance : {};
  if (!isRecord(agent.governance)) add(["agent", "governance"], "governance is required");
  unknown(governance, ["policy", "toolScope"], ["agent", "governance"]);
  if (governance.policy !== undefined) {
    if (!isRecord(governance.policy)) {
      add(["agent", "governance", "policy"], "policy must be an object");
    } else {
      const policy = governance.policy;
      unknown(policy, ["mode", "binding"], ["agent", "governance", "policy"]);
      if (policy.mode === "required") {
        if (typeof policy.binding !== "string" || policy.binding === "") {
          add(["agent", "governance", "policy", "binding"], "required policy needs a binding");
        }
      } else if (policy.mode === "none") {
        if (policy.binding !== undefined && policy.binding !== "") {
          add(["agent", "governance", "policy", "binding"], "no-policy mode must not set a binding");
        }
      } else {
        add(["agent", "governance", "policy", "mode"], "unsupported policy mode");
      }
    }
  }

  const scope = isRecord(governance.toolScope) ? governance.toolScope : {};
  if (!isRecord(governance.toolScope)) add(["agent", "governance", "toolScope"], "toolScope is required");
  unknown(scope, ["mode", "names"], ["agent", "governance", "toolScope"]);
  const names = scope.names;
  if (scope.mode === "none" || scope.mode === "all-registered") {
    if (Array.isArray(names) && names.length > 0) {
      add(["agent", "governance", "toolScope", "names"], "names are not valid for this scope mode");
    }
  } else if (scope.mode === "named") {
    if (
      !Array.isArray(names) ||
      names.length === 0 ||
      !names.every((name) => typeof name === "string" && name !== "")
    ) {
      add(["agent", "governance", "toolScope", "names"], "named scope needs non-empty names");
    } else if (new Set(names).size !== names.length) {
      add(["agent", "governance", "toolScope", "names"], "named scope names must be unique");
    }
  } else {
    add(["agent", "governance", "toolScope", "mode"], "unsupported tool scope mode");
  }

  if (agent.tools !== undefined) {
    if (!Array.isArray(agent.tools)) {
      add(["agent", "tools"], "tools must be an array");
    } else {
      agent.tools.forEach((item, index) => {
        if (!isRecord(item)) {
          add(["agent", "tools", index], "tool entry must be an object");
          return;
        }
        unknown(item, ["name", "binding"], ["agent", "tools", index]);
        if (typeof item.name !== "string" || item.name === "") {
          add(["agent", "tools", index, "name"], "tool name is required");
        }
        if (typeof item.binding !== "string" || item.binding === "") {
          add(["agent", "tools", index, "binding"], "tool binding is required");
        }
      });
    }
  }

  if (agent.limits !== undefined) {
    if (!isRecord(agent.limits)) {
      add(["agent", "limits"], "limits must be an object");
    } else {
      unknown(agent.limits, ["maxSteps"], ["agent", "limits"]);
      const maxSteps = agent.limits.maxSteps;
      if (
        maxSteps !== undefined &&
        (!isInt(maxSteps) || maxSteps < 1 || maxSteps > MAX_PORTABLE_INT)
      ) {
        add(["agent", "limits", "maxSteps"], "maxSteps is outside the portable range");
      }
    }
  }

  if (agent.requirements !== undefined) {
    if (!Array.isArray(agent.requirements)) {
      add(["agent", "requirements"], "requirements must be an array");
    } else {
      const seen = new Set<string>();
      agent.requirements.forEach((requirement, index) => {
        if (typeof requirement !== "string" || !REQUIREMENT.test(requirement)) {
          add(["agent", "requirements", index], "invalid capability identifier");
          return;
        }
        if (seen.has(requirement)) {
          add(["agent", "requirements", index], "duplicate capability identifier");
        }
        seen.add(requirement);
      });
    }
  }

  if (document.extensions !== undefined) {
    if (!Array.isArray(document.extensions)) {
      add(["extensions"], "extensions must be an array");
    } else {
      document.extensions.forEach((extension, index) => {
        if (!isRecord(extension)) {
          add(["extensions", index], "extension entry must be an object");
          return;
        }
        unknown(extension, ["id", "required", "config"], ["extensions", index]);
        if (typeof extension.id !== "string" || !EXTENSION_ID.test(extension.id)) {
          add(["extensions", index, "id"], "extension id must be a versioned stable identifier");
        }
        if (extension.required !== undefined && typeof extension.required !== "boolean") {
          add(["extensions", index, "required"], "required must be a boolean");
        }
        if (extension.config !== undefined && !isRecord(extension.config)) {
          add(["extensions", index, "config"], "extension config must be a JSON object");
        }
      });
    }
  }

  if (document.mcpServers !== undefined) {
    if (!Array.isArray(document.mcpServers)) {
      add(["mcpServers"], "mcpServers must be an array");
    } else {
      document.mcpServers.forEach((server, index) => {
        if (!isRecord(server)) {
          add(["mcpServers", index], "MCP server entry must be an object");
          return;
        }
        unknown(server, ["id", "transport", "required", "capabilities", "binding"], ["mcpServers", index]);
        if (typeof server.id !== "string" || !EXTENSION_ID.test(server.id)) {
          add(["mcpServers", index, "id"], "MCP server id must be a versioned stable identifier");
        }
        if (server.transport !== "host-bound") {
          add(["mcpServers", index, "transport"], "only host-bound MCP transport is supported");
        }
        if (server.required !== undefined && typeof server.required !== "boolean") {
          add(["mcpServers", index, "required"], "required must be a boolean");
        }
        if (typeof server.binding !== "string" || server.binding === "") {
          add(["mcpServers", index, "binding"], "MCP server binding is required");
        }
        if (server.capabilities !== undefined) {
          if (!Array.isArray(server.capabilities)) {
            add(["mcpServers", index, "capabilities"], "capabilities must be an array");
          } else {
            const seenCaps = new Set<string>();
            server.capabilities.forEach((capability, capIndex) => {
              if (!["tools.list", "tools.call", "tools.read"].includes(capability as string)) {
                add(["mcpServers", index, "capabilities", capIndex], "unsupported MCP capability");
              } else if (seenCaps.has(capability as string)) {
                add(["mcpServers", index, "capabilities", capIndex], "duplicate MCP capability");
              }
              if (typeof capability === "string") seenCaps.add(capability);
            });
          }
        }
      });
    }
  }
  return out;
}

function semanticDiagnostics(document: Record<string, unknown>, allowNoPolicy: boolean): Diagnostic[] {
  const out: Diagnostic[] = [];
  const add = (code: string, path: PathPart[], message: string) =>
    out.push({ stage: "semantics", code, path, message });

  const agent = isRecord(document.agent) ? document.agent : {};
  const governance = isRecord(agent.governance) ? agent.governance : {};
  const policy = isRecord(governance.policy) ? governance.policy : undefined;

  if (policy === undefined) {
    add("CONFIG_POLICY_REQUIRED", ["agent", "governance", "policy"], "policy must be explicitly configured or explicitly opted out");
  } else {
    if (policy.mode === "none" && !allowNoPolicy) {
      add("CONFIG_POLICY_NOT_PERMITTED", ["agent", "governance", "policy", "mode"], "no-policy mode requires a trusted host opt-in");
    }
    if (typeof policy.binding === "string" && policy.binding !== "" && !bindingSafe(policy.binding)) {
      add("CONFIG_BINDING_INVALID", ["agent", "governance", "policy", "binding"], "binding must be a stable identifier, not a URL or path");
    }
  }

  const declared = new Set<string>();
  const duplicateNames = new Set<string>();
  const tools = Array.isArray(agent.tools) ? agent.tools : [];
  tools.forEach((item, index) => {
    if (!isRecord(item)) return;
    if (typeof item.name === "string") {
      if (declared.has(item.name)) duplicateNames.add(item.name);
      else declared.add(item.name);
    }
    if (typeof item.binding === "string" && item.binding !== "" && !bindingSafe(item.binding)) {
      add("CONFIG_BINDING_INVALID", ["agent", "tools", index, "binding"], "binding must be a stable identifier, not a URL or path");
    }
  });
  for (const _name of [...duplicateNames].sort()) {
    add("CONFIG_DUPLICATE_TOOL", ["agent", "tools"], "duplicate tool name");
  }

  const scope = isRecord(governance.toolScope) ? governance.toolScope : {};
  if (scope.mode === "named" && Array.isArray(scope.names)) {
    scope.names.forEach((name, index) => {
      if (typeof name === "string" && !declared.has(name)) {
        add("CONFIG_SCOPE_UNKNOWN_TOOL", ["agent", "governance", "toolScope", "names", index], "named scope references an undeclared tool");
      }
    });
  }

  const extensions = Array.isArray(document.extensions) ? document.extensions : [];
  const declaredExtensions = new Set<string>();
  let duplicateExtension = false;
  for (const extension of extensions) {
    if (!isRecord(extension) || typeof extension.id !== "string") continue;
    if (declaredExtensions.has(extension.id)) duplicateExtension = true;
    else declaredExtensions.add(extension.id);
  }
  if (duplicateExtension) {
    add("CONFIG_DUPLICATE_EXTENSION", ["extensions"], "duplicate extension id");
  }
  const servers = Array.isArray(document.mcpServers) ? document.mcpServers : [];
  const declaredServers = new Set<string>();
  let duplicateServer = false;
  servers.forEach((server, index) => {
    if (!isRecord(server)) return;
    if (typeof server.id === "string") {
      if (declaredServers.has(server.id)) duplicateServer = true;
      else declaredServers.add(server.id);
    }
    if (typeof server.binding === "string" && server.binding !== "" && !bindingSafe(server.binding)) {
      add("CONFIG_BINDING_INVALID", ["mcpServers", index, "binding"], "binding must be a stable identifier, not a URL or path");
    }
  });
  if (duplicateServer) {
    add("CONFIG_DUPLICATE_MCP_SERVER", ["mcpServers"], "duplicate MCP server id");
  }
  return out;
}

export function validate(
  data: string | Uint8Array,
  options: { allowNoPolicy?: boolean } = {}
): Diagnostic[] {
  let document: Record<string, unknown>;
  try {
    document = parseDocument(data);
  } catch (error) {
    if (error instanceof ConfigParseError) {
      return [{ stage: "parse", code: error.code, path: [], message: error.message }];
    }
    throw error;
  }
  return [...schemaDiagnostics(document), ...semanticDiagnostics(document, Boolean(options.allowNoPolicy))]
    .sort((left, right) => {
      const stage = (STAGE_ORDER[left.stage] ?? 9) - (STAGE_ORDER[right.stage] ?? 9);
      if (stage !== 0) return stage;
      const leftPath = left.path.map(String).join(".");
      const rightPath = right.path.map(String).join(".");
      return leftPath.localeCompare(rightPath) || left.code.localeCompare(right.code);
    });
}

export function validateFile(
  path: string,
  options: { allowNoPolicy?: boolean } = {}
): Diagnostic[] {
  const descriptor = fs.openSync(path, "r");
  try {
    const input = Buffer.alloc(MAX_INPUT_BYTES + 1);
    let length = 0;
    while (length < input.length) {
      const count = fs.readSync(descriptor, input, length, input.length - length, null);
      if (count === 0) break;
      length += count;
    }
    return validate(input.subarray(0, length), options);
  } finally {
    fs.closeSync(descriptor);
  }
}
