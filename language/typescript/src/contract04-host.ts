import { Agent } from "./agent";
import { Model } from "./model";
import { Hook } from "./policy";
import { Registry, SpecProvider, Tool } from "./tool";
import { MAX_INPUT_BYTES, parseDocument } from "./portableconfig-validation";
import { AssemblyReport, LoadOptions, PortableConfigError, load } from "./contract04-config";
import { diagnostic } from "./contract04-resources";
import { Limits, newRoot, parseLimits } from "./contract04-delegation";
import { DelegationManager, Handle } from "./contract04-manager";

export interface HostOptions extends LoadOptions {
  limits: Limits;
  delegable: readonly string[];
  ceiling?: readonly string[];
  workers?: number;
  capacity?: number;
}

export class Host {
  constructor(readonly agent: Agent, readonly report: AssemblyReport, readonly delegation: DelegationManager) {}
  get revision(): string { return this.report.revision; }
  get rootHandle(): Handle { return this.delegation.root; }
  launchChild(parent: Handle, data: string | Uint8Array): Handle {
    return this.delegation.launchJSON(parent, data);
  }
  async waitChild(handle: Handle, timeoutMs = 10000): Promise<string> {
    const task = await this.delegation.wait(handle, timeoutMs);
    if (task.status !== "completed") throw new Error("delegated child did not complete");
    return task.output;
  }
  async close(timeoutMs = 5000): Promise<boolean> {
    if (!await this.delegation.close(timeoutMs)) return false;
    return (await this.report.release()).length === 0;
  }
}

export async function buildHost(data: string | Uint8Array, options: HostOptions): Promise<Host> {
  if (typeof data !== "string" && !(data instanceof Uint8Array)) {
    throw new PortableConfigError([diagnostic("CONFIG_JSON_INVALID", [], "parse")]);
  }
  if (data.length > MAX_INPUT_BYTES) {
    throw new PortableConfigError([diagnostic("CONFIG_JSON_TOO_LARGE", [], "parse")]);
  }
  const limits = parseLimits(JSON.stringify(options.limits));
  const delegable = Array.from(options.delegable);
  const ceiling = options.ceiling === undefined ? undefined : Array.from(options.ceiling);
  const { workers, capacity } = options;
  let model: Model | undefined;
  let policy: Hook = { authorize: () => ({ allowed: false, reason: "policy is not configured" }) };
  const tools = new Map<string, Tool>();
  const base = options.bindings;
  const captureModel = (value: Model): Model => {
    model = { generate: value.generate.bind(value) };
    return model;
  };
  const bindings = {
    ...base,
    model: (adapter: string, name: string) => {
      return captureModel(base.model(adapter, name));
    },
    modelWithHints: base.modelWithHints ? (adapter: string, name: string, hints: Parameters<NonNullable<typeof base.modelWithHints>>[2]) => {
      return captureModel(base.modelWithHints!(adapter, name, hints));
    } : undefined,
    tool: (name: string, binding: string) => {
      const value = base.tool(name, binding);
      if (value.name !== name) return value;
      const registry = new Registry();
      registry.register(value);
      const spec = structuredClone(registry.specs()[0]);
      const captured: Tool & SpecProvider = {
        name: value.name, description: value.description,
        invoke: value.invoke.bind(value), spec: () => structuredClone(spec),
      };
      tools.set(name, captured);
      return captured;
    },
    policy: (binding: string) => {
      const selected = base.policy?.(binding);
      if (!selected) return selected;
      policy = { authorize: selected.authorize.bind(selected) };
      return policy;
    },
  };
  const snapshot = typeof data === "string" ? data : new Uint8Array(data);
  const created = await load(snapshot, { ...options, bindings });
  try {
    const doc = parseDocument(snapshot);
    const cfg = doc.agent as { governance: { toolScope: { mode: string; names?: string[] } } };
    const scope = cfg.governance.toolScope;
    const names = scope.mode === "named" ? scope.names! : scope.mode === "all-registered" ? [...tools.keys()] : [];
    const selected = names.map(name => tools.get(name)!);
    const root = newRoot(model!, selected, delegable, ceiling ?? names, policy, limits);
    return new Host(created.agent, created.report,
      new DelegationManager(root, workers, capacity));
  } catch (error) {
    await created.report.release();
    throw error;
  }
}
