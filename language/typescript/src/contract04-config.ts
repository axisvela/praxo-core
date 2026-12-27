import { createHash } from "node:crypto";
import { Agent, ToolScope } from "./agent";
import { Hook } from "./policy";
import { Model } from "./model";
import { Registry, Tool } from "./tool";
import {
  Bindings as LegacyBindings, ExtensionPlan, MCPServerBinding, ModelHints, PortableConfigError,
} from "./portableconfig";
import { Diagnostic, MAX_INPUT_BYTES, MAX_PORTABLE_INT, PathPart, isRecord, parseDocument, validate } from "./portableconfig-validation";
import { PartialResourceError, Resources, bounded, diagnostic } from "./contract04-resources";

export { ExtensionPlan, MCPServerBinding, ModelHints, PortableConfigError };
export { Diagnostic } from "./portableconfig-validation";
export { PartialResourceError } from "./contract04-resources";

export const SPEC_VERSION = "0.4.0";

export interface MCPTransport {
  close(): void | Promise<void>;
}

export interface MCPPlan {
  binding: MCPServerBinding;
  open?: (signal?: AbortSignal) => MCPTransport | Promise<MCPTransport>;
}

export class MCPBindingAbsent extends Error {}

export interface ExtensionInstaller {
  plan(id: string, config: Record<string, unknown>): ExtensionPlan;
  verify(plan: ExtensionPlan): void | boolean;
  install(plan: ExtensionPlan): unknown | Promise<unknown>;
  activate(installed: unknown): void | Promise<void>;
  cleanup(installed: unknown): void | Promise<void>;
}

export interface Bindings extends Omit<LegacyBindings, "extensionInstaller"> {
  extensionInstaller?: ExtensionInstaller;
  mcpPlanner?: (id: string, binding: string) => MCPPlan;
}

export interface LoadOptions {
  bindings: Bindings;
  allowNoPolicy?: boolean;
  maxStepsCeiling?: number;
  openTimeoutMs?: number;
  cleanupTimeoutMs?: number;
  signal?: AbortSignal;
}

export interface AssemblyReport {
  revision: string;
  extensions: string[];
  skippedExtensions: string[];
  mcpServers: string[];
  skippedMcpServers: string[];
  release(): Promise<Diagnostic[]>;
}

export interface LoadResult {
  agent: Agent;
  report: AssemblyReport;
}

export class ConfigurationError extends PortableConfigError {
  constructor(diagnostics: Diagnostic[], readonly report: AssemblyReport) {
    super(diagnostics);
  }
}

function refuse(code: string, path: PathPart[] = [], stage: Diagnostic["stage"] = "binding"): never {
  throw new PortableConfigError([diagnostic(code, path, stage)]);
}

function pure<T>(fn: () => T): T {
  const value = fn();
  if (value !== null && typeof (value as { then?: unknown })?.then === "function") {
    Promise.resolve(value).catch(() => undefined);
    throw new Error("preflight must be synchronous");
  }
  return value;
}

function mcpPlans(doc: Record<string, unknown>, bindings: Bindings, report: AssemblyReport): MCPPlan[] {
  const plans: MCPPlan[] = [];
  for (const [index, entry] of ((doc.mcpServers ?? []) as Record<string, unknown>[]).entries()) {
    const path: PathPart[] = ["mcpServers", index];
    let plan: MCPPlan | undefined;
    let absent = false;
    try {
      if (bindings.mcpPlanner !== undefined) {
        plan = pure(() => bindings.mcpPlanner!(entry.id as string, entry.binding as string));
      } else {
        absent = !Object.hasOwn(bindings.mcpServers ?? {}, entry.binding as string);
        plan = { binding: bindings.mcpServers?.[entry.binding as string]! };
      }
    } catch (error) {
      if (error instanceof MCPBindingAbsent) absent = true;
      else refuse("CONFIG_BINDING_UNRESOLVED", path);
    }
    if (absent) {
      if (entry.required !== false) refuse("CONFIG_BINDING_UNRESOLVED", path);
      report.skippedMcpServers.push(entry.id as string);
      continue;
    }
    const instance = plan?.binding;
    if (!instance || instance.id !== entry.id || instance.binding !== entry.binding ||
        (plan?.open !== undefined && typeof plan.open !== "function")) {
      refuse("CONFIG_BINDING_UNRESOLVED", path);
    }
    if (((entry.capabilities ?? []) as string[]).some(id => !instance.capabilities?.includes(id))) {
      refuse("CONFIG_BINDING_UNRESOLVED", [...path, "capabilities"]);
    }
    plans.push({ binding: {
      id: instance.id, binding: instance.binding, capabilities: [...(instance.capabilities ?? [])],
      value: instance.value,
    }, open: plan?.open?.bind(plan) });
    report.mcpServers.push(entry.id as string);
  }
  return plans;
}

function extensionPlans(doc: Record<string, unknown>, bindings: Bindings, report: AssemblyReport): ExtensionPlan[] {
  const plans: ExtensionPlan[] = [];
  const installer = bindings.extensionInstaller;
  for (const entry of ((doc.extensions ?? []) as Record<string, unknown>[])) {
    const id = entry.id as string;
    if (!installer) {
      if (Object.hasOwn(bindings.extensions ?? {}, id)) refuse("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ["extensions"]);
      if (entry.required !== false) refuse("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"], "semantics");
      report.skippedExtensions.push(id);
      continue;
    }
    for (const name of ["plan", "verify", "install", "activate", "cleanup"] as const) {
      if (typeof installer[name] !== "function") refuse("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ["extensions"]);
    }
    let plan: ExtensionPlan;
    try {
      plan = pure(() => installer.plan(id, (entry.config ?? {}) as Record<string, unknown>));
    } catch {
      if (entry.required !== false) refuse("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"], "semantics");
      report.skippedExtensions.push(id);
      continue;
    }
    try {
      plan = structuredClone(plan);
      if (plan.id !== id || pure(() => installer.verify(structuredClone(plan))) === false) throw new Error();
    } catch {
      refuse("CONFIG_EXTENSION_UNRESOLVED", ["extensions"]);
    }
    plans.push(plan);
  }
  return plans;
}

function resolveAgent(doc: Record<string, unknown>, bindings: Bindings, maxSteps: number): Agent {
  const cfg = doc.agent as Record<string, unknown>;
  const spec = cfg.model as Record<string, unknown>;
  const credentials = (spec.credentials ?? {}) as Record<string, unknown>;
  const hints: ModelHints = {
    baseUrl: spec.baseUrl as string | undefined,
    credentialEnv: credentials.apiKeyEnv as string | undefined,
    timeoutMs: spec.timeoutMs as number | undefined,
  };
  let model: Model;
  try {
    model = pure(() => bindings.modelWithHints
      ? bindings.modelWithHints(spec.adapter as string, spec.model as string, hints)
      : bindings.model(spec.adapter as string, spec.model as string));
    if (typeof model?.generate !== "function") throw new Error();
  } catch { refuse("CONFIG_BINDING_UNRESOLVED", ["agent", "model"]); }
  const tools = new Registry();
  for (const spec of ((cfg.tools ?? []) as Record<string, unknown>[])) {
    try {
      const value: Tool = pure(() => bindings.tool(spec.name as string, spec.binding as string));
      if (value?.name !== spec.name || typeof value.invoke !== "function") throw new Error();
      tools.register(value);
    } catch { refuse("CONFIG_BINDING_UNRESOLVED", ["agent", "tools"]); }
  }
  const gov = cfg.governance as Record<string, unknown>;
  const policySpec = gov.policy as Record<string, unknown>;
  let policy: Hook | undefined;
  if (policySpec.mode === "required") {
    try {
      policy = pure(() => bindings.policy?.(policySpec.binding as string));
      if (typeof policy?.authorize !== "function") throw new Error();
    } catch { refuse("CONFIG_BINDING_UNRESOLVED", ["agent", "governance", "policy"]); }
  }
  const scope = structuredClone(gov.toolScope) as ToolScope;
  try {
    return new Agent({ model, tools, policy, scope, governed: true,
      allowNoPolicy: policySpec.mode === "none", maxSteps });
  } catch { refuse("CONFIG_ASSEMBLY_FAILED", ["agent"]); }
}

export async function load(data: string | Uint8Array, options: LoadOptions): Promise<LoadResult> {
  if (typeof data !== "string" && !(data instanceof Uint8Array)) refuse("CONFIG_JSON_INVALID", [], "parse");
  if (data.length > MAX_INPUT_BYTES) refuse("CONFIG_JSON_TOO_LARGE", [], "parse");
  const snapshot = typeof data === "string" ? data : new Uint8Array(data);
  const diagnostics = validate(snapshot, { allowNoPolicy: options.allowNoPolicy });
  if (diagnostics.length) throw new PortableConfigError(diagnostics);
  const doc = parseDocument(snapshot);
  if (doc.contractVersion !== SPEC_VERSION) refuse("CONFIG_CONTRACT_UNSUPPORTED", ["contractVersion"], "semantics");
  const openTimeout = options.openTimeoutMs ?? 5000;
  const cleanupTimeout = options.cleanupTimeoutMs ?? 1000;
  if (![openTimeout, cleanupTimeout].every(n => typeof n === "number" && Number.isFinite(n) && n > 0 && n <= MAX_PORTABLE_INT) ||
      options.signal?.aborted) refuse("CONFIG_BINDING_UNRESOLVED");
  const cfg = doc.agent as Record<string, unknown>;
  const maxSteps = (isRecord(cfg.limits) ? cfg.limits.maxSteps ?? 8 : 8) as number;
  const ceiling = options.maxStepsCeiling;
  if (ceiling !== undefined && (!Number.isInteger(ceiling) || ceiling < 1 || ceiling > MAX_PORTABLE_INT)) {
    refuse("CONFIG_HOST_LIMIT_INVALID", ["agent", "limits", "maxSteps"], "semantics");
  }
  if (ceiling !== undefined && maxSteps > ceiling) {
    refuse("CONFIG_LIMIT_EXCEEDS_CEILING", ["agent", "limits", "maxSteps"], "semantics");
  }
  const resources = new Resources(cleanupTimeout);
  const report: AssemblyReport = {
    revision: createHash("sha256").update(snapshot).digest("hex"),
    extensions: [], skippedExtensions: [], mcpServers: [], skippedMcpServers: [],
    release: () => resources.release(),
  };
  try {
    const plans = mcpPlans(doc, options.bindings, report);
    for (const requirement of ((cfg.requirements ?? []) as string[])) {
      if (!options.bindings.capabilities?.includes(requirement)) {
        refuse("CONFIG_CAPABILITY_UNSUPPORTED", ["agent", "requirements"], "semantics");
      }
    }
    const extensions = extensionPlans(doc, options.bindings, report);
    const agent = resolveAgent(doc, options.bindings, maxSteps);
    for (const [index, plan] of plans.entries()) {
      if (options.signal?.aborted) refuse("CONFIG_BINDING_UNRESOLVED");
      if (plan.open === undefined) continue;
      try {
        const pending = resources.acquire(() => plan.open!(options.signal), async value => {
          if (typeof value?.close === "function") await value.close();
        }, ["mcpServers", index]);
        const value = await bounded(pending, openTimeout, options.signal);
        if (typeof value?.close !== "function") throw new Error();
      } catch { refuse("CONFIG_BINDING_UNRESOLVED", ["mcpServers", index]); }
    }
    const installer = options.bindings.extensionInstaller;
    for (const plan of extensions) {
      if (options.signal?.aborted) refuse("CONFIG_EXTENSION_UNRESOLVED", ["extensions"]);
      try {
        const pending = resources.acquire(async () => {
          const value = await installer!.install(structuredClone(plan));
          if (value === undefined || value === null) throw new Error();
          try { await installer!.activate(value); }
          catch { throw new PartialResourceError(value); }
          return value;
        }, value => installer!.cleanup(value), ["extensions"]);
        await bounded(pending, openTimeout, options.signal);
      } catch { refuse("CONFIG_EXTENSION_UNRESOLVED", ["extensions"]); }
      report.extensions.push(plan.id);
    }
    if (options.signal?.aborted) refuse("CONFIG_BINDING_UNRESOLVED");
    return { agent, report };
  } catch (error) {
    const primary = error instanceof PortableConfigError ? error.diagnostics : [diagnostic("CONFIG_BINDING_UNRESOLVED")];
    throw new ConfigurationError([...primary, ...await report.release()], report);
  }
}
