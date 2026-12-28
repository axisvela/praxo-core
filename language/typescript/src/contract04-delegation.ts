import { isDeepStrictEqual } from "node:util";
import { Agent, Result, Session } from "./agent";
import { Model, Request, Response } from "./model";
import { Action, Decision, Hook } from "./policy";
import { Registry, SpecProvider, Tool } from "./tool";
import { MAX_PORTABLE_INT, parseDocument } from "./portableconfig-validation";
import { validateDecision } from "./internal/policydecision";

export interface Limits {
  childRuns: number;
  modelCalls: number;
  toolCalls: number;
  maxDepth: number;
}

export type BudgetUnit = "childRuns" | "modelCalls" | "toolCalls";
export type DelegationReason = "input-denied" | "scope-denied" | "budget-denied" | "depth-denied" |
  "policy-denied" | "reset-denied" | "parent-denied" | "reservation-denied" | "cancelled" | "queue-full";

export class DelegationError extends Error {
  constructor(readonly reason: DelegationReason) {
    super(`delegation ${reason}`);
  }
}

function deny(reason: DelegationReason): never { throw new DelegationError(reason); }

function checkedLimits(value: Limits): Readonly<Limits> {
  if (value === null || typeof value !== "object") deny("input-denied");
  const snapshot = { ...value };
  if (Object.keys(snapshot).sort().join(",") !== "childRuns,maxDepth,modelCalls,toolCalls") deny("input-denied");
  for (const item of Object.values(snapshot)) {
    if (!Number.isInteger(item) || item < 0 || item > MAX_PORTABLE_INT) deny("input-denied");
  }
  return Object.freeze(snapshot);
}

export function parseLimits(data: string | Uint8Array): Readonly<Limits> {
  try { return checkedLimits(parseDocument(data) as unknown as Limits); }
  catch { return deny("input-denied"); }
}

export function parseLaunch(data: string | Uint8Array): { prompt: string; tools: string[] } {
  let value: Record<string, unknown>;
  try { value = parseDocument(data); } catch { return deny("input-denied"); }
  if (["depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "parent", "policy", "registry"]
    .some(key => Object.hasOwn(value, key))) deny("reset-denied");
  if (Object.keys(value).sort().join(",") !== "prompt,tools" || typeof value.prompt !== "string") deny("input-denied");
  const tools = names(value.tools);
  return { prompt: value.prompt, tools };
}

function names(value: unknown): string[] {
  if (!Array.isArray(value)) deny("input-denied");
  const snapshot = Array.from(value);
  if (snapshot.some(item => typeof item !== "string" || item.length === 0) ||
      new Set(snapshot).size !== snapshot.length) deny("input-denied");
  return snapshot;
}

const token = Symbol("governed-node");
interface Ledger {
  limits: Readonly<Limits>;
  used: Record<BudgetUnit, number>;
  reserved: Record<BudgetUnit, number>;
  pending: Set<Reservation>;
  active: Set<Promise<unknown>>;
}

interface State {
  ledger: Ledger;
  model: Model;
  tools: Map<string, Tool>;
  delegable: Set<string>;
  ceiling: Set<string>;
  policies: Hook[];
  depth: number;
  controller: AbortController;
  children: Set<Node>;
}

export interface Reservation {
  dispatch(): Promise<unknown>;
  release(): void;
}

export class Node implements Hook {
  readonly #state: State;
  private constructor(key: symbol, state: State) {
    if (key !== token) deny("input-denied");
    this.#state = state;
  }

  static createRoot(model: Model, tools: readonly Tool[], delegable: readonly string[],
    ceiling: readonly string[], policy: Hook, limits: Limits): Node {
    if (typeof model?.generate !== "function" || typeof policy?.authorize !== "function" ||
        !Array.isArray(tools)) deny("input-denied");
    const frozen = new Map<string, Tool>();
    for (const tool of tools) {
      if (typeof tool?.name !== "string" || !tool.name || typeof tool.invoke !== "function" ||
          frozen.has(tool.name)) deny("input-denied");
      const provider = tool as Partial<SpecProvider>;
      const spec = structuredClone(typeof provider.spec === "function"
        ? provider.spec() : { name: tool.name, description: tool.description });
      if (spec.name !== tool.name) deny("input-denied");
      const captured: Tool & SpecProvider = {
        name: tool.name, description: tool.description,
        invoke: tool.invoke.bind(tool), spec: () => structuredClone(spec),
      };
      frozen.set(tool.name, Object.freeze(captured));
    }
    const selected = names(delegable), allowed = names(ceiling);
    if ([...selected, ...allowed].some(name => !frozen.has(name))) deny("scope-denied");
    const ledger: Ledger = {
      limits: checkedLimits(limits), used: { childRuns: 0, modelCalls: 0, toolCalls: 0 },
      reserved: { childRuns: 0, modelCalls: 0, toolCalls: 0 }, pending: new Set(), active: new Set(),
    };
    return new Node(token, {
      ledger, model: { generate: model.generate.bind(model) }, tools: frozen,
      delegable: new Set(selected), ceiling: new Set(allowed),
      policies: [{ authorize: policy.authorize.bind(policy) }], depth: 0,
      controller: new AbortController(), children: new Set(),
    });
  }

  get cancelled(): boolean { return this.#state.controller.signal.aborted; }

  usage(): Record<BudgetUnit, number> { return { ...this.#state.ledger.used }; }

  child(scope: readonly string[], additional?: Hook): Node {
    this.live();
    const state = this.#state;
    const selected = names(scope);
    if (selected.some(name => !state.tools.has(name) || !state.delegable.has(name) || !state.ceiling.has(name))) {
      deny("scope-denied");
    }
    if (state.depth >= state.ledger.limits.maxDepth) deny("depth-denied");
    if (additional !== undefined && typeof additional?.authorize !== "function") deny("input-denied");
    const policies = [...state.policies];
    if (additional !== undefined) policies.push({ authorize: additional.authorize.bind(additional) });
    if (state.ledger.used.childRuns >= state.ledger.limits.childRuns) deny("budget-denied");
    state.ledger.used.childRuns++;
    const child = new Node(token, {
      ...state, tools: new Map(selected.map(name => [name, state.tools.get(name)!])),
      delegable: new Set(selected), ceiling: new Set(selected), policies,
      depth: state.depth + 1, controller: new AbortController(), children: new Set(),
    });
    state.children.add(child);
    return child;
  }

  private live(): void { if (this.cancelled) deny("cancelled"); }

  async authorize(action: Action): Promise<Decision> {
    this.live();
    const snapshot = structuredClone(action);
    if (snapshot.kind === "tool.invoke" && !this.#state.tools.has(snapshot.toolName ?? "")) {
      return { allowed: false, reason: "delegation scope denied" };
    }
    for (const policy of this.#state.policies) {
      const copy = structuredClone(snapshot);
      const decision = validateDecision(await policy.authorize(copy));
      this.live();
      if (decision?.allowed !== true || !isDeepStrictEqual(copy, snapshot)) {
        return { allowed: false, reason: "delegation policy denied" };
      }
    }
    return { allowed: true };
  }

  async reserve(unit: "modelCalls" | "toolCalls", toolName?: string,
    args: Record<string, unknown> = {}, request: Request = { messages: [] }, sessionId = "delegation"): Promise<Reservation> {
    this.live();
    if (unit !== "modelCalls" && unit !== "toolCalls") deny("input-denied");
    const state = this.#state, ledger = state.ledger;
    const selected = unit === "toolCalls" ? state.tools.get(toolName ?? "") : undefined;
    if (unit === "toolCalls" && selected === undefined) deny("scope-denied");
    const input = structuredClone(args);
    const { signal, ...body } = request;
    const frozenRequest = structuredClone(body);
    const action: Action = unit === "modelCalls"
      ? { kind: "model.generate", sessionId }
      : { kind: "tool.invoke", sessionId, toolName, arguments: structuredClone(input) };
    if (ledger.used[unit] + ledger.reserved[unit] >= ledger.limits[unit]) deny("budget-denied");
    ledger.reserved[unit]++;
    let phase: "reserved" | "checking" | "released" | "dispatched" = "reserved";
    const release = () => {
      if (phase !== "reserved" && phase !== "checking") deny("reservation-denied");
      phase = "released";
      ledger.reserved[unit]--;
      ledger.pending.delete(reservation);
      state.controller.signal.removeEventListener("abort", cancel);
    };
    const reservation: Reservation = Object.freeze({
      release,
      dispatch: async () => {
        if (phase !== "reserved") deny("reservation-denied");
        phase = "checking";
        try {
          const decision = await this.authorize(action);
          if (phase !== "checking") deny("reservation-denied");
          if (!decision.allowed) deny("policy-denied");
          this.live();
          if (signal?.aborted) deny("cancelled");
          phase = "dispatched";
          ledger.reserved[unit]--;
          ledger.used[unit]++;
          ledger.pending.delete(reservation);
          state.controller.signal.removeEventListener("abort", cancel);
        } catch (error) {
          if (phase === "checking") release();
          throw error;
        }
        const combined = signal ? AbortSignal.any([state.controller.signal, signal]) : state.controller.signal;
        const pending = Promise.resolve(selected !== undefined ? selected.invoke(structuredClone(input))
          : state.model.generate({ ...structuredClone(frozenRequest), signal: combined }));
        ledger.active.add(pending);
        const finished = () => { ledger.active.delete(pending); };
        pending.then(finished, finished);
        return pending;
      },
    });
    ledger.pending.add(reservation);
    const cancel = () => {
      if (phase === "reserved" || phase === "checking") release();
    };
    state.controller.signal.addEventListener("abort", cancel, { once: true });
    try {
      const decision = await this.authorize(action);
      if (!decision.allowed) deny("policy-denied");
      this.live();
    } catch (error) {
      if (phase === "reserved") release();
      throw error;
    }
    return reservation;
  }

  async run(session: Session, prompt: string): Promise<Result> {
    this.live();
    const registry = new Registry();
    for (const [name, tool] of this.#state.tools) {
      const budgeted: Tool & SpecProvider = { name, description: tool.description,
        spec: () => (tool as Tool & SpecProvider).spec(), invoke: async args => {
        const pending = await this.reserve("toolCalls", name, args, undefined, session.id);
        return pending.dispatch();
      } };
      registry.register(budgeted);
    }
    const agent = new Agent({
      model: { generate: async request => {
        const pending = await this.reserve("modelCalls", undefined, {}, request, session.id);
        return await pending.dispatch() as Response;
      } },
      tools: registry, policy: this, scope: this.#state.tools.size
        ? { mode: "named", names: [...this.#state.tools.keys()] } : { mode: "none" },
      governed: true, signal: this.#state.controller.signal, maxSteps: 8,
    });
    return agent.run(session, prompt);
  }

  cancel(): void {
    this.#state.controller.abort();
    for (const child of this.#state.children) child.cancel();
  }

  async drain(): Promise<void> {
    await Promise.allSettled([...this.#state.ledger.active]);
  }
}

export function newRoot(model: Model, tools: readonly Tool[], delegable: readonly string[],
  ceiling: readonly string[], policy: Hook, limits: Limits): Node {
  return Node.createRoot(model, tools, delegable, ceiling, policy, limits);
}
