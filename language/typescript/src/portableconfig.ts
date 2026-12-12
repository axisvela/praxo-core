import * as fs from "node:fs";

import { Agent, AgentOptions, ToolScope } from "./agent";
import { Model } from "./model";
import { Hook } from "./policy";
import { Registry, Tool } from "./tool";

export const PORTABLE_CONFIG_API_VERSION = "praxo.config/v1";

const MAX_PORTABLE_INT = 2147483647;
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

export class PortableConfigError extends Error {
  constructor(readonly diagnostics: Diagnostic[]) {
    super(diagnostics.map((item) => item.code).join("; ") || "invalid configuration");
    this.name = "PortableConfigError";
  }
}

class ConfigParseError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

export interface AssemblyReport {
  extensions: string[];
  skippedExtensions: string[];
}

export interface LoadResult {
  agent: Agent;
  report: AssemblyReport;
}

export interface Bindings {
  model(adapter: string, name: string): Model;
  tool(name: string, binding: string): Tool;
  policy?(binding: string): Hook | undefined;
  capabilities?: readonly string[];
  extensions?: Record<string, (config: Record<string, unknown>) => unknown>;
}

function isRecord(value: unknown): value is Record<string, unknown> {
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

function parseDocument(data: string | Uint8Array): Record<string, unknown> {
  const text = decodeUtf8(data);
  if (hasDuplicateKeys(text)) {
    throw new ConfigParseError("CONFIG_JSON_DUPLICATE_KEY", "duplicate JSON key");
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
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

  unknown(document, ["apiVersion", "contractVersion", "agent", "extensions"], []);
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
  return validate(fs.readFileSync(path), options);
}

function toolScope(spec: Record<string, unknown> | undefined): ToolScope {
  if (spec?.mode === "none") return { mode: "none" };
  if (spec?.mode === "named") {
    return { mode: "named", names: [...((spec.names as string[] | undefined) ?? [])] };
  }
  return { mode: "all-registered" };
}

export function loadWithReport(
  data: string | Uint8Array,
  options: { bindings: Bindings; allowNoPolicy?: boolean; maxStepsCeiling?: number }
): LoadResult {
  const diagnostics = validate(data, { allowNoPolicy: options.allowNoPolicy });
  if (diagnostics.length > 0) throw new PortableConfigError(diagnostics);
  const document = parseDocument(data);
  const agent = document.agent as Record<string, unknown>;
  const report: AssemblyReport = { extensions: [], skippedExtensions: [] };

  const capabilities = new Set(options.bindings.capabilities ?? []);
  for (const requirement of (agent.requirements as string[] | undefined) ?? []) {
    if (!capabilities.has(requirement)) {
      throw new PortableConfigError([{
        stage: "semantics",
        code: "CONFIG_CAPABILITY_UNSUPPORTED",
        path: ["agent", "requirements"],
        message: "mandatory capability is not supported by the selected implementation",
      }]);
    }
  }

  const resolvers = options.bindings.extensions ?? {};
  const extensions = (document.extensions as unknown[] | undefined) ?? [];
  for (const extension of extensions) {
    const spec = extension as Record<string, unknown>;
    const id = String(spec.id ?? "");
    const resolver = resolvers[id];
    if (resolver === undefined) {
      if (spec.required !== false) {
        throw new PortableConfigError([{
          stage: "semantics",
          code: "CONFIG_EXTENSION_UNSUPPORTED",
          path: ["extensions"],
          message: "required extension is not supported by the selected implementation",
        }]);
      }
      report.skippedExtensions.push(id);
      continue;
    }
    try {
      resolver(isRecord(spec.config) ? spec.config : {});
    } catch (error) {
      throw new PortableConfigError([{
        stage: "semantics",
        code: "CONFIG_EXTENSION_UNRESOLVED",
        path: ["extensions"],
        message: "extension binding is not supplied by the host",
      }]);
    }
    report.extensions.push(id);
  }

  const modelSpec = agent.model as Record<string, unknown>;
  const model = options.bindings.model(String(modelSpec.adapter ?? ""), String(modelSpec.model ?? ""));
  const registry = new Registry();
  for (const entry of (agent.tools as unknown[] | undefined) ?? []) {
    const toolSpec = entry as Record<string, unknown>;
    const name = String(toolSpec.name ?? "");
    const tool = options.bindings.tool(name, String(toolSpec.binding ?? ""));
    if (tool.name !== name) {
      throw new PortableConfigError([{
        stage: "semantics",
        code: "CONFIG_BINDING_UNRESOLVED",
        path: ["agent", "tools"],
        message: "declared tool binding is not supplied by the host",
      }]);
    }
    registry.register(tool);
  }

  const governance = agent.governance as Record<string, unknown>;
  const policySpec = isRecord(governance.policy) ? governance.policy : undefined;
  const policy = policySpec?.mode === "required"
    ? options.bindings.policy?.(String(policySpec.binding ?? ""))
    : undefined;
  if (policySpec?.mode === "required" && policy === undefined) {
    throw new PortableConfigError([{
      stage: "semantics",
      code: "CONFIG_BINDING_UNRESOLVED",
      path: ["agent", "governance", "policy"],
      message: "policy binding is not supplied by the host",
    }]);
  }

  const agentOptions: AgentOptions = {
    model,
    tools: registry,
    policy,
    scope: toolScope(isRecord(governance.toolScope) ? governance.toolScope : undefined),
    governed: true,
    allowNoPolicy: policySpec?.mode === "none",
  };
  const limits = isRecord(agent.limits) ? agent.limits : {};
  if (limits.maxSteps !== undefined) {
    const maxSteps = limits.maxSteps as number;
    if (options.maxStepsCeiling !== undefined && maxSteps > options.maxStepsCeiling) {
      throw new PortableConfigError([{
        stage: "semantics",
        code: "CONFIG_LIMIT_EXCEEDS_CEILING",
        path: ["agent", "limits", "maxSteps"],
        message: "maxSteps exceeds the host ceiling",
      }]);
    }
    agentOptions.maxSteps = maxSteps;
  }

  try {
    return { agent: new Agent(agentOptions), report };
  } catch (error) {
    throw new PortableConfigError([{
      stage: "semantics",
      code: "CONFIG_ASSEMBLY_FAILED",
      path: ["agent"],
      message: "governed assembly rejected the resolved configuration",
    }]);
  }
}

export function load(
  data: string | Uint8Array,
  options: { bindings: Bindings; allowNoPolicy?: boolean; maxStepsCeiling?: number }
): Agent {
  return loadWithReport(data, options).agent;
}
