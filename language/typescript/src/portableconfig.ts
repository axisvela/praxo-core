import { Agent, AgentOptions, ToolScope } from "./agent";
import { Model } from "./model";
import { Hook } from "./policy";
import { Registry, Tool } from "./tool";
import {
  Diagnostic, MAX_PORTABLE_INT, isRecord, parseDocument, validate,
} from "./portableconfig-validation";

export {
  Diagnostic, Stage, PathPart, PORTABLE_CONFIG_API_VERSION, MAX_DEPTH, MAX_INPUT_BYTES,
  validate, validateFile,
} from "./portableconfig-validation";

export const SUPPORTED_CONTRACT = "0.3.0";

export class PortableConfigError extends Error {
  constructor(readonly diagnostics: Diagnostic[]) {
    super(diagnostics.map((item) => item.code).join("; ") || "invalid configuration");
    this.name = "PortableConfigError";
  }
}

export interface AssemblyReport {
  extensions: string[];
  skippedExtensions: string[];
  mcpServers: string[];
  skippedMcpServers: string[];
}

export interface LoadResult {
  agent: Agent;
  report: AssemblyReport;
}

export interface ModelHints {
  baseUrl?: string;
  credentialEnv?: string;
  timeoutMs?: number;
}

export interface ExtensionPlan {
  id: string;
  version?: string;
  digest?: string;
  permissions?: readonly string[];
}

export interface ExtensionInstaller {
  plan(id: string, config: Record<string, unknown>): ExtensionPlan;
  install(plan: ExtensionPlan): unknown;
  activate(installed: unknown): void;
  cleanup?(installed: unknown): void;
}

export interface MCPServerBinding {
  id: string;
  binding: string;
  capabilities?: readonly string[];
  value?: unknown;
}

export interface Bindings {
  model(adapter: string, name: string): Model;
  modelWithHints?(adapter: string, name: string, hints: ModelHints): Model;
  tool(name: string, binding: string): Tool;
  policy?(binding: string): Hook | undefined;
  capabilities?: readonly string[];
  extensions?: Record<string, (config: Record<string, unknown>) => unknown>;
  extensionInstaller?: ExtensionInstaller;
  mcpServers?: Record<string, MCPServerBinding>;
}

export function loadWithReport(
  data: string | Uint8Array,
  options: { bindings: Bindings; allowNoPolicy?: boolean; maxStepsCeiling?: number }
): LoadResult {
  const diagnostics = validate(data, { allowNoPolicy: options.allowNoPolicy });
  if (diagnostics.length > 0) throw new PortableConfigError(diagnostics);
  const document = parseDocument(data);
  if (document.contractVersion !== SUPPORTED_CONTRACT) {
    throw new PortableConfigError([{
      stage: "semantics", code: "CONFIG_CONTRACT_UNSUPPORTED", path: ["contractVersion"],
      message: "execution contract is not supported by this implementation",
    }]);
  }
  const agent = document.agent as Record<string, unknown>;
  const limits = isRecord(agent.limits) ? agent.limits : {};
  const maxSteps = (limits.maxSteps ?? 8) as number;
  const ceiling = options.maxStepsCeiling;
  if (ceiling !== undefined && (!Number.isInteger(ceiling) || ceiling < 1 || ceiling > MAX_PORTABLE_INT)) {
    throw new PortableConfigError([{
      stage: "semantics", code: "CONFIG_HOST_LIMIT_INVALID", path: ["agent", "limits", "maxSteps"],
      message: "host ceiling is outside the supported range",
    }]);
  }
  if (ceiling !== undefined && maxSteps > ceiling) {
    throw new PortableConfigError([{
      stage: "semantics", code: "CONFIG_LIMIT_EXCEEDS_CEILING", path: ["agent", "limits", "maxSteps"],
      message: "maxSteps exceeds the host ceiling",
    }]);
  }
  const report: AssemblyReport = {
    extensions: [], skippedExtensions: [], mcpServers: [], skippedMcpServers: [],
  };
  const mcpServers = options.bindings.mcpServers ?? {};
  for (const [index, entry] of ((document.mcpServers as Record<string, unknown>[] | undefined) ?? []).entries()) {
    const required = entry.required !== false;
    const instance = mcpServers[entry.binding as string];
    if (
      instance === undefined ||
      instance.id !== entry.id ||
      instance.binding !== entry.binding
    ) {
      if (required) {
        throw new PortableConfigError([{
          stage: "binding", code: "CONFIG_BINDING_UNRESOLVED", path: ["mcpServers", index],
          message: "MCP server binding is not supplied by the host",
        }]);
      }
      report.skippedMcpServers.push(entry.id as string);
      continue;
    }
    const suppliedCapabilities = new Set(instance.capabilities ?? []);
    const missingCapability = ((entry.capabilities as string[] | undefined) ?? [])
      .find((capability) => !suppliedCapabilities.has(capability));
    if (missingCapability !== undefined) {
      if (required) {
        throw new PortableConfigError([{
          stage: "binding", code: "CONFIG_BINDING_UNRESOLVED",
          path: ["mcpServers", index, "capabilities"],
          message: "MCP server capability is not supplied by the host",
        }]);
      }
      report.skippedMcpServers.push(entry.id as string);
      continue;
    }
    report.mcpServers.push(entry.id as string);
  }
  const capabilities = new Set(options.bindings.capabilities ?? []);
  for (const requirement of (agent.requirements as string[] | undefined) ?? []) {
    if (!capabilities.has(requirement)) {
      throw new PortableConfigError([{
        stage: "semantics", code: "CONFIG_CAPABILITY_UNSUPPORTED", path: ["agent", "requirements"],
        message: "mandatory capability is not supported by the selected implementation",
      }]);
    }
  }
  const resolvers = options.bindings.extensions ?? {};
  const installer = options.bindings.extensionInstaller;
  const extensionPlans: ExtensionPlan[] = [];
  const extensionResolvers: {
    id: string;
    resolve: (config: Record<string, unknown>) => unknown;
    config: Record<string, unknown>;
  }[] = [];
  for (const extension of (document.extensions as Record<string, unknown>[] | undefined) ?? []) {
    const id = extension.id as string;
    const extensionConfig = isRecord(extension.config) ? extension.config : {};
    if (installer !== undefined) {
      let plan: ExtensionPlan;
      try {
        plan = installer.plan(id, extensionConfig);
      } catch {
        if (extension.required !== false) {
          throw new PortableConfigError([{
            stage: "semantics", code: "CONFIG_EXTENSION_UNSUPPORTED", path: ["extensions"],
            message: "required extension is not supported by the selected implementation",
          }]);
        }
        report.skippedExtensions.push(id);
        continue;
      }
      if (plan.id !== id) {
        throw new PortableConfigError([{
          stage: "binding", code: "CONFIG_EXTENSION_UNRESOLVED", path: ["extensions"],
          message: "extension plan does not match the declared identifier",
        }]);
      }
      extensionPlans.push(plan);
      continue;
    }
    const resolver = resolvers[id];
    if (resolver === undefined) {
      if (extension.required !== false) {
        throw new PortableConfigError([{
          stage: "semantics", code: "CONFIG_EXTENSION_UNSUPPORTED", path: ["extensions"],
          message: "required extension is not supported by the selected implementation",
        }]);
      }
      report.skippedExtensions.push(id);
      continue;
    }
    extensionResolvers.push({ id, resolve: resolver, config: extensionConfig });
  }
  const modelSpec = agent.model as Record<string, unknown>;
  const credentials = isRecord(modelSpec.credentials) ? modelSpec.credentials : {};
  const hints: ModelHints = {
    baseUrl: typeof modelSpec.baseUrl === "string" ? modelSpec.baseUrl : undefined,
    credentialEnv: typeof credentials.apiKeyEnv === "string" ? credentials.apiKeyEnv : undefined,
    timeoutMs: typeof modelSpec.timeoutMs === "number" ? modelSpec.timeoutMs : undefined,
  };
  let model: Model;
  try {
    model = options.bindings.modelWithHints
      ? options.bindings.modelWithHints(modelSpec.adapter as string, modelSpec.model as string, hints)
      : options.bindings.model(modelSpec.adapter as string, modelSpec.model as string);
    if (typeof model?.generate !== "function") throw new Error();
  } catch {
    throw new PortableConfigError([{
      stage: "binding", code: "CONFIG_BINDING_UNRESOLVED", path: ["agent", "model"],
      message: "model binding is not supplied by the host",
    }]);
  }
  const registry = new Registry();
  for (const entry of (agent.tools as Record<string, unknown>[] | undefined) ?? []) {
    try {
      const tool = options.bindings.tool(entry.name as string, entry.binding as string);
      if (tool?.name !== entry.name || typeof tool.invoke !== "function") throw new Error();
      registry.register(tool);
    } catch {
      throw new PortableConfigError([{
        stage: "binding", code: "CONFIG_BINDING_UNRESOLVED", path: ["agent", "tools"],
        message: "declared tool binding is not supplied by the host",
      }]);
    }
  }
  const governance = agent.governance as Record<string, unknown>;
  const policySpec = governance.policy as Record<string, unknown>;
  let policy: Hook | undefined;
  if (policySpec.mode === "required") {
    try {
      policy = options.bindings.policy?.(policySpec.binding as string);
      if (typeof policy?.authorize !== "function") throw new Error();
    } catch {
      throw new PortableConfigError([{
        stage: "binding", code: "CONFIG_BINDING_UNRESOLVED", path: ["agent", "governance", "policy"],
        message: "policy binding is not supplied by the host",
      }]);
    }
  }
  const scopeSpec = governance.toolScope as Record<string, unknown>;
  const scope: ToolScope = scopeSpec.mode === "named"
    ? { mode: "named", names: [...(scopeSpec.names as string[])] }
    : { mode: scopeSpec.mode as "none" | "all-registered" };
  const agentOptions: AgentOptions = {
    model, tools: registry, policy, scope, maxSteps,
    governed: true, allowNoPolicy: policySpec.mode === "none",
  };
  let created: Agent;
  try {
    created = new Agent(agentOptions);
  } catch {
    throw new PortableConfigError([{
      stage: "binding", code: "CONFIG_ASSEMBLY_FAILED", path: ["agent"],
      message: "governed assembly rejected the resolved configuration",
    }]);
  }
  const installedValues: unknown[] = [];
  for (const plan of extensionPlans) {
    let installed: unknown;
    try {
      installed = installer!.install(plan);
    } catch {
      cleanupExtensions(installer, installedValues);
      throw new PortableConfigError([{
        stage: "binding", code: "CONFIG_EXTENSION_UNRESOLVED", path: ["extensions"],
        message: "extension installation or activation failed",
      }]);
    }
    try {
      installer!.activate(installed);
    } catch {
      cleanupExtensions(installer, [...installedValues, installed]);
      throw new PortableConfigError([{
        stage: "binding", code: "CONFIG_EXTENSION_UNRESOLVED", path: ["extensions"],
        message: "extension installation or activation failed",
      }]);
    }
    installedValues.push(installed);
    report.extensions.push(plan.id);
  }
  for (const extension of extensionResolvers) {
    try {
      extension.resolve(extension.config);
    } catch {
      cleanupExtensions(installer, installedValues);
      throw new PortableConfigError([{
        stage: "binding", code: "CONFIG_EXTENSION_UNRESOLVED", path: ["extensions"],
        message: "extension binding is not supplied by the host",
      }]);
    }
    report.extensions.push(extension.id);
  }
  return { agent: created, report };
}

function cleanupExtensions(
  installer: ExtensionInstaller | undefined,
  installed: unknown[]
): void {
  if (installer?.cleanup === undefined) return;
  for (let index = installed.length - 1; index >= 0; index -= 1) {
    try {
      installer.cleanup(installed[index]);
    } catch {
      continue;
    }
  }
}

export function load(
  data: string | Uint8Array,
  options: { bindings: Bindings; allowNoPolicy?: boolean; maxStepsCeiling?: number }
): Agent {
  return loadWithReport(data, options).agent;
}
