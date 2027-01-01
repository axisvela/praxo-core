import { isDeepStrictEqual } from "node:util";

import {
  ContextBudget,
  ContextCompactor,
  ModelSummarizer,
  Offloader,
  estimateTokens,
  loadAgentsMd,
} from "./context";
import {
  AbortError,
  ApprovalDeniedError,
  ContextBudgetError,
  DeadlineExceededError,
  InterruptDecisionInvalidError,
  InterruptUnhandledError,
  MaxStepsError,
  MaxTokensError,
  PolicyDeniedError,
  PraxoError,
  StreamDeliveryError,
  ToolNotFoundError,
  attachSecondaryError,
} from "./errors";
import { classifyError } from "./classify";
import {
  EFFECT_UNKNOWN,
  OutcomeLedger,
  OutcomeRecord,
  deadlineExpired,
} from "./execution";
import { Event, Sink } from "./event";
import {
  INTERRUPT_APPROVE,
  INTERRUPT_EDIT,
  INTERRUPT_REJECT,
  INTERRUPT_RESPOND,
  Interrupt,
  InterruptApproval,
  InterruptDecision,
  InterruptHandler,
} from "./hitl";
import {
  Middleware,
  MiddlewareToolCall,
  ModelCall,
  ModelHandler,
  ModelMiddleware,
  PIIRedactor,
  RunState,
  StructuredOutput,
  ToolResult,
  ToolSelector,
  callLimitMiddleware,
  fallbackModel,
  maybeAwait,
  mergeMiddleware,
  piiMiddleware,
  toolSelectionMiddleware,
} from "./middleware";
import {
  Message,
  Model,
  Request,
  Response,
  ResponseFormat,
  ROLE_SYSTEM,
  ROLE_TOOL,
  ROLE_USER,
  StreamingModel,
  ToolCall,
  ToolSpec,
  Usage,
  usage,
} from "./model";
import { cleanupRunScoped } from "./internal/runscope";
import { copyOptions } from "./internal/agentoptions";
import { validateDecision } from "./internal/policydecision";
import { runWithCorrelation } from "./internal/correlation";
import { RunExecutionContext } from "./internal/runexecution";
import {
  LifecycleObserver,
  LIFECYCLE_END,
  LIFECYCLE_MODEL_ACTION,
  LIFECYCLE_MODEL_ATTEMPT,
  LIFECYCLE_POLICY,
  LIFECYCLE_RUN,
  LIFECYCLE_START,
  LIFECYCLE_TOOL_ACTION,
  LIFECYCLE_TOOL_ATTEMPT,
} from "./lifecycle";
import {
  createLifecycleScope,
  observeLifecycle,
  runWithLifecycleScope,
  withLifecycleAction,
  withLifecycleActionId,
  withLifecycleAttempt,
} from "./internal/lifecycle";
import { currentCorrelation } from "./correlation";
import { Action, Decision, Hook } from "./policy";
import {
  STREAM_CHECKPOINT,
  STREAM_MESSAGES,
  STREAM_TASKS,
  STREAM_UPDATES,
  STREAM_VALUES,
  StreamPart,
} from "./stream";
import { Registry, Tool } from "./tool";

let runSequence = 0;

function assertApprovalCallUnchanged(
  call: ToolCall,
  snapshot: ToolCall,
  interrupt: Interrupt,
  interruptSnapshot: ToolCall
): void {
  if (
    !isDeepStrictEqual(
      [call.id, call.name, call.arguments],
      [snapshot.id, snapshot.name, snapshot.arguments]
    ) ||
    !isDeepStrictEqual(
      [interrupt.call.id, interrupt.call.name, interrupt.call.arguments],
      [interruptSnapshot.id, interruptSnapshot.name, interruptSnapshot.arguments]
    )
  ) {
    throw new ApprovalDeniedError(
      `agent: tool call denied by approval: ${snapshot.name}: ` +
        "arguments changed after approval"
    );
  }
}

function nextRunId(): string {
  runSequence = (runSequence + 1) % Number.MAX_SAFE_INTEGER;
  return `run-${Date.now()}-${process.pid}-${runSequence}`;
}

export interface Session {
  id: string;
  tenantId?: string;
  workspaceId?: string;
  messages?: Message[];
}

export interface Result {
  runId: string;
  output: string;
  steps: number;
  usage?: Usage;
}

export type ToolScopeMode = "none" | "named" | "all-registered";

export interface ToolScope {
  mode: ToolScopeMode;
  names?: string[];
}

export interface AgentOptions {
  model: Model;
  tools?: Registry;
  events?: Sink;
  policy?: Hook;
  systemPrompt?: string;
  memoryFiles?: string[];
  context?: ContextBudget;
  compactor?: ContextCompactor;
  offloader?: Offloader;
  offloadThresholdBytes?: number;
  middleware?: Middleware[];
  modelMiddleware?: ModelMiddleware[];
  structuredOutput?: StructuredOutput;
  allowedTools?: string[];
  toolSelector?: ToolSelector;
  piiRedactor?: PIIRedactor;
  modelCallLimit?: number;
  toolCallLimit?: number;
  fallbackModel?: Model;
  toolChoice?: string;
  responseFormat?: ResponseFormat;
  maxSteps?: number;
  maxTokens?: number;
  maxParallelTools?: number;
  onDelta?: (delta: string) => void;
  onStream?: (part: StreamPart) => void | Promise<void>;
  signal?: AbortSignal;
  interruptOn?: string[];
  onInterruptDecision?: InterruptHandler;
  onInterrupt?: InterruptApproval;
  requirePolicy?: boolean;
  requireToolScope?: boolean;
  scope?: ToolScope;
  allowNoPolicy?: boolean;
  governed?: boolean;
  legacy?: boolean;
  deadlineMs?: number;
  outcomeLedger?: OutcomeLedger;
  lifecycle?: LifecycleObserver;
}

function resolveGoverned(options: AgentOptions): Set<string> {
  if (!options.policy && !options.allowNoPolicy) {
    throw new Error("agent: policy required unless explicitly allowed absent");
  }
  if (options.requirePolicy && options.allowNoPolicy) {
    throw new Error("agent: require policy conflicts with allow no policy");
  }
  if (options.scope && (options.allowedTools ?? []).length > 0) {
    throw new Error("agent: legacy allowedTools and scope must not be combined");
  }
  const scope =
    options.scope ??
    ((options.allowedTools ?? []).length > 0
      ? { mode: "named" as const, names: [...(options.allowedTools ?? [])] }
      : undefined);
  if (!scope) {
    throw new Error("agent: explicit tool scope required");
  }
  if (scope.mode === "none") {
    return new Set();
  }
  if (scope.mode === "named") {
    const names = scope.names ?? [];
    if (!names.length) {
      throw new Error("agent: named scope requires at least one name");
    }
    if (!options.tools) {
      throw new Error("agent: named scope requires a tool registry");
    }
    const registered = new Set(options.tools.specs().map((spec) => spec.name));
    for (const name of names) {
      if (!registered.has(name)) {
        throw new Error(`agent: scoped tool ${JSON.stringify(name)} is not registered`);
      }
    }
    return new Set(names);
  }
  if (scope.mode === "all-registered") {
    return new Set((options.tools?.specs() ?? []).map((spec) => spec.name));
  }
  throw new Error(`agent: unknown tool scope mode ${JSON.stringify(scope.mode)}`);
}

function bindGovernedTools(
  tools: Registry | undefined,
  names: Set<string>
): Registry {
  const bound = new Registry();
  if (!tools) return bound;
  for (const name of [...names].sort()) {
    bound.register(tools.get(name));
  }
  return bound;
}

interface PreparedTool {
  toolCall: MiddlewareToolCall;
  active: ToolCall;
  execution: ToolCall;
  tool?: Tool;
  skip: boolean;
  value?: unknown;
  error?: unknown;
  actionId: string;
}

interface ExecutedTool {
  result: ToolResult;
  started: boolean;
}

export class Agent {
  private readonly systemPrompt: string;
  private readonly middleware: Middleware[];
  private readonly modelMiddleware: ModelMiddleware[];
  private readonly interruptOn: Set<string>;
  private readonly governedTools: Set<string> | null;
  private readonly governedRegistry: Registry | null;
  private readonly executionOptions: AgentOptions;
  private readonly runExecution = new RunExecutionContext();

  constructor(readonly options: AgentOptions) {
    options = copyOptions(options);
    if (options.piiRedactor && options.compactor instanceof ModelSummarizer) {
      const pii = piiMiddleware(options.piiRedactor);
      options.compactor = options.compactor.withModel((base) => ({
        async generate(request: Request): Promise<Response> {
          const call: ModelCall = { runId: "", sessionId: "", request };
          if (pii.beforeModel) await maybeAwait(pii.beforeModel(call));
          if (!call.request) {
            throw new Error("agent: redaction replaced request with null");
          }
          return base.generate(call.request);
        },
      }));
    }
    this.executionOptions = options;
    this.options = copyOptions(options);
    if ((options.governed ?? true) && !options.legacy) {
      this.governedTools = resolveGoverned(options);
      this.governedRegistry = bindGovernedTools(
        options.tools,
        this.governedTools
      );
    } else {
      if (options.requirePolicy && !options.policy) {
        throw new Error("agent: require policy: policy is required");
      }
      if (options.requireToolScope && !(options.allowedTools ?? []).length) {
        throw new Error("agent: require tool scope: allowedTools must not be empty");
      }
      this.governedTools = null;
      this.governedRegistry = null;
    }
    this.interruptOn = new Set(options.interruptOn ?? []);
    const memory = loadAgentsMd(options.memoryFiles ?? []);
    this.systemPrompt = memory
      ? `${options.systemPrompt ?? ""}\n\n${memory}`.trim()
      : options.systemPrompt ?? "";

    const middleware = [...(options.middleware ?? [])];
    if (options.structuredOutput) {
      middleware.push(options.structuredOutput.middleware());
    }
    if (options.piiRedactor) {
      middleware.push(piiMiddleware(options.piiRedactor));
    }
    if (options.toolSelector) {
      middleware.push(toolSelectionMiddleware(options.toolSelector));
    }
    if (
      (options.modelCallLimit ?? 0) > 0 ||
      (options.toolCallLimit ?? 0) > 0
    ) {
      middleware.push(
        callLimitMiddleware(
          options.modelCallLimit ?? 0,
          options.toolCallLimit ?? 0
        )
      );
    }
    this.middleware = mergeMiddleware(middleware);

    const modelMiddleware = [...(options.modelMiddleware ?? [])];
    if (options.fallbackModel) {
      modelMiddleware.push(fallbackModel(options.fallbackModel));
    }
    this.modelMiddleware = modelMiddleware;
  }

  async run(session: Session, prompt: string): Promise<Result> {
    const runId = nextRunId();
    const parent = currentCorrelation();
    const correlation = {
      runId,
      rootRunId: parent?.rootRunId || runId,
      parentRunId: parent?.runId ?? "",
      sessionId: session.id,
    };
    const scope = createLifecycleScope(
      runId,
      correlation.rootRunId,
      correlation.parentRunId,
      session.id
    );
    return runWithCorrelation(correlation, () =>
      runWithLifecycleScope(scope, () =>
        this.runExecution.run(
          this.executionOptions.signal,
          this.executionOptions.deadlineMs,
          () => this.runCore(session, prompt, runId)
        )
      )
    );
  }

  private async runCore(session: Session, prompt: string, runId: string): Promise<Result> {
    const model = this.executionOptions.model;
    if (!model) throw new Error("agent: model is required");
    this.throwIfAborted();
    const maxSteps =
      (this.executionOptions.maxSteps ?? 8) > 0 ? this.executionOptions.maxSteps ?? 8 : 8;
    const messages: Message[] = [...(session.messages ?? [])];
    if (this.systemPrompt) {
      messages.unshift({
        role: ROLE_SYSTEM,
        content: this.systemPrompt,
      });
    }
    messages.push({ role: ROLE_USER, content: prompt });
    let total = usage();
    let usageKnown = true;

    const entered: Middleware[] = [];
    try {
      await this.beforeRun({ runId, session, prompt }, entered);
    } catch (error) {
      try {
        await this.afterRun(entered, null, error);
      } catch {
        // preserve the startup error and emit no run events
      }
      cleanupRunScoped(entered, runId);
      throw error;
    }
    let afterRunInvoked = false;
    let completionStarted = false;
    let outcomeRecorded = false;
    let lifecycleError: unknown;
    const lifecycle = this.executionOptions.lifecycle;
    await observeLifecycle(lifecycle, LIFECYCLE_RUN, LIFECYCLE_START);
    try {
      await this.emitStream({
        runId,
        sessionId: session.id,
        kind: STREAM_VALUES,
        step: 0,
        data: { prompt, messages: messages.length },
      });
      await this.emit({ type: "run.started", sessionId: session.id, runId });
      for (let step = 1; step <= maxSteps; step += 1) {
        const response = await withLifecycleAction(
          lifecycle,
          LIFECYCLE_MODEL_ACTION,
          `${runId}:model:${step}`,
          async () => {
            this.throwIfAborted();
            await this.authorize({
              kind: "model.generate",
              sessionId: session.id,
            });
            this.throwIfAborted();
            const compacted = await this.compact(messages);
            if (compacted !== messages) {
              messages.length = 0;
              messages.push(...compacted);
            }

            const request: Request = {
              messages,
              tools: this.toolSpecs(),
              toolChoice: this.executionOptions.toolChoice,
              responseFormat: this.executionOptions.responseFormat,
              signal: this.runExecution.signal,
            };
            const modelCall: ModelCall = {
              runId,
              sessionId: session.id,
              request,
            };
            await this.beforeModel(modelCall);
            this.throwIfAborted();
            let modelResponse: Response;
            if (modelCall.skip) {
              if (!modelCall.response) {
                throw new Error(
                  "agent: model middleware skipped without a response"
                );
              }
              modelResponse = modelCall.response;
            } else {
              modelResponse = await withLifecycleAttempt(
                lifecycle,
                LIFECYCLE_MODEL_ATTEMPT,
                "model",
                () => this.generate(modelCall.request)
              );
            }
            await this.afterModel(modelCall, modelResponse);
            return modelResponse;
          }
        );
        await this.emitStream({
          runId,
          sessionId: session.id,
          kind: STREAM_MESSAGES,
          step,
          data: response.message,
        });
        if (response.usage) {
          total = usage(
            total.inputTokens + response.usage.inputTokens,
            total.outputTokens + response.usage.outputTokens,
            (total.cachedTokens ?? 0) + (response.usage.cachedTokens ?? 0)
          );
        } else {
          usageKnown = false;
        }
        if ((this.executionOptions.maxTokens ?? 0) > 0) {
          if (!usageKnown) {
            throw new MaxTokensError(
              "agent: max tokens exceeded: usage unavailable"
            );
          }
          if (
            total.inputTokens + total.outputTokens >
            (this.executionOptions.maxTokens ?? 0)
          ) {
            throw new MaxTokensError();
          }
        }
        if (!response.message.toolCalls?.length) {
          messages.push(response.message);
          const result: Result = {
            runId,
            output: response.message.content ?? "",
            steps: step,
            usage: usageKnown ? total : undefined,
          };
          afterRunInvoked = true;
          const cleanupError = await this.afterRun(entered, result, null);
          if (cleanupError) {
            throw cleanupError;
          }
          this.throwIfAborted();
          await this.emitStream({
            runId,
            sessionId: session.id,
            kind: STREAM_CHECKPOINT,
            step: result.steps,
            data: result,
          });
          completionStarted = true;
          await this.emit({
            type: "run.completed",
            sessionId: session.id,
            runId,
          });
          outcomeRecorded = true;
          await this.recordOutcome(runId, session.id, "succeeded", "OK");
          return result;
        }
        const batch = await this.invokeTools(
          response.message.toolCalls,
          runId,
          session.id,
          step,
          messages.length + 1
        );
        response.message.toolCalls = batch.calls;
        messages.push(response.message);
        messages.push(...batch.messages);
      }
      throw new MaxStepsError();
    } catch (error) {
      let finalError: unknown = error;
      if (
        (deadlineExpired() || this.runExecution.deadlineAborted) &&
        error instanceof Error &&
        (error.name === "AbortError" ||
          (error instanceof PraxoError && error.code === "AGENT_ABORTED"))
      ) {
        finalError = new DeadlineExceededError();
      } else if (
        this.isAborted() &&
        error instanceof Error &&
        error.name === "AbortError" &&
        !(error instanceof AbortError)
      ) {
        const wrapped = new AbortError(error.message);
        Object.defineProperty(wrapped, "cause", {
          value: error,
          configurable: true,
          writable: true,
          enumerable: false,
        });
        finalError = wrapped;
      }
      lifecycleError = finalError;
      if (!afterRunInvoked) {
        const cleanupError = await this.afterRun(entered, null, finalError);
        if (cleanupError) attachSecondaryError(finalError, cleanupError);
      }
      if (!completionStarted) {
        const cancelled =
          finalError instanceof AbortError ||
          (finalError instanceof Error && finalError.name === "AbortError");
        if (cancelled) {
          try {
            await this.emitStream({
              runId,
              sessionId: session.id,
              kind: STREAM_VALUES,
              data: {
                status: "cancelled",
                reason: classifyError(finalError, "run.execute").code,
              },
            });
          } catch {
            // preserve the cancellation
          }
        }
        try {
          await this.emit({
            type: "run.failed",
            sessionId: session.id,
            runId,
            data: {
              error: finalError instanceof Error ? finalError.message : String(finalError),
            },
          });
        } catch {
          // event sinks must not mask the run error
        }
      }
      if (!outcomeRecorded) {
        outcomeRecorded = true;
        try {
          const cancelled =
            finalError instanceof AbortError ||
            (finalError instanceof Error && finalError.name === "AbortError");
          const state = cancelled ? "cancelled" : "failed";
          const reason = cancelled
            ? classifyError(finalError, "run.execute").code
            : classifyError(finalError, "run.execute").code;
          await this.recordOutcome(runId, session.id, state, reason);
        } catch (ledgerError) {
          attachSecondaryError(finalError, ledgerError);
        }
      }
      throw finalError;
    } finally {
      await observeLifecycle(
        lifecycle,
        LIFECYCLE_RUN,
        LIFECYCLE_END,
        lifecycleError
      );
      cleanupRunScoped(entered, runId);
    }
  }

  private async recordOutcome(
    runId: string,
    sessionId: string,
    state: OutcomeRecord["state"],
    reason: string
  ): Promise<void> {
    const ledger = this.executionOptions.outcomeLedger;
    if (!ledger) return;
    await maybeAwait(
      ledger.recordOutcome({
        runId,
        sessionId,
        state,
        reason,
        effectCertainty: EFFECT_UNKNOWN,
        retryAuthorized: false,
      })
    );
  }

  private async compact(messages: Message[]): Promise<Message[]> {
    const budget = this.executionOptions.context;
    if (!budget || budget.maxTokens <= 0) return messages;
    let current = messages;
    if (
      this.executionOptions.compactor &&
      estimateTokens(current) > budget.maxTokens
    ) {
      current = await this.executionOptions.compactor.compact(current, budget);
    }
    const [out, ok] = budget.compact(current);
    if (!ok) throw new ContextBudgetError();
    return out;
  }

  private toolSpecs(): ToolSpec[] {
    if (this.governedRegistry !== null) {
      return this.governedRegistry.specs();
    }
    const specs = this.executionOptions.tools?.specs() ?? [];
    const allowed = this.executionOptions.allowedTools ?? [];
    if (!allowed.length) return specs;
    const set = new Set(allowed);
    return specs.filter((spec) => set.has(spec.name));
  }

  private toolAllowed(name: string): boolean {
    if (this.governedTools !== null) {
      return this.governedTools.has(name);
    }
    const allowed = this.executionOptions.allowedTools ?? [];
    return !allowed.length || allowed.includes(name);
  }

  private async generate(request: Request): Promise<Response> {
    const model = this.executionOptions.model;
    const base: ModelHandler = async (req) => {
      if (this.executionOptions.onDelta) {
        const streaming = model as Partial<StreamingModel>;
        if (typeof streaming.generateStream === "function") {
          return streaming.generateStream(req, this.executionOptions.onDelta);
        }
      }
      return model.generate(req);
    };
    let handler = base;
    for (let index = this.modelMiddleware.length - 1; index >= 0; index -= 1) {
      handler = this.modelMiddleware[index](handler);
    }
    return handler(request);
  }

  private async invokeTools(
    calls: ToolCall[],
    runId: string,
    sessionId: string,
    step: number,
    baseMessages: number
  ): Promise<{ messages: Message[]; calls: ToolCall[] }> {
    const limit = this.executionOptions.maxParallelTools ?? 1;
    if (limit <= 1 || calls.length <= 1) {
      const out: Message[] = [];
      const effective: ToolCall[] = [];
      for (let index = 0; index < calls.length; index += 1) {
        const call = calls[index];
        const item = await this.invokeTool(
          call,
          runId,
          sessionId,
          step,
          baseMessages + out.length + 1,
          index
        );
        out.push(item.message);
        effective.push(item.call);
      }
      return { messages: out, calls: effective };
    }
    const prepared: PreparedTool[] = [];
    for (let index = 0; index < calls.length; index += 1) {
      prepared.push(
        await this.prepareTool(calls[index], runId, sessionId, step, index)
      );
    }
    const outcomes = new Array<ExecutedTool | undefined>(prepared.length);
    let next = 0;
    const workers = Math.min(limit, prepared.length);
    await Promise.all(
      Array.from({ length: workers }, async () => {
        while (true) {
          if (this.isAborted()) return;
          const index = next;
          next += 1;
          if (index >= prepared.length) return;
          try {
            outcomes[index] = await this.executePrepared(prepared[index]);
          } catch (error) {
            outcomes[index] = {
              result: { value: undefined, error },
              started: true,
            };
          }
        }
      })
    );
    const out = new Array<Message | undefined>(prepared.length);
    let firstError: unknown;
    let failed = false;
    let successCount = 0;
    for (let index = 0; index < prepared.length; index += 1) {
      const outcome = outcomes[index];
      if (!outcome || !outcome.started) continue;
      try {
        out[index] = await this.finishTool(
          prepared[index],
          outcome.result,
          step
        );
        successCount += 1;
        if (!failed) {
          try {
            await this.emitStream({
              runId,
              sessionId,
              kind: STREAM_UPDATES,
              step,
              data: {
                messages: baseMessages + successCount,
                tool: prepared[index].active.name,
              },
            });
          } catch (error) {
            failed = true;
            firstError = error;
          }
        }
      } catch (error) {
        if (!failed) {
          failed = true;
          firstError = error;
        }
      }
    }
    if (failed) throw firstError;
    this.throwIfAborted();
    return {
      messages: out.filter((message): message is Message => message !== undefined),
      calls: prepared.map((item) => item.active),
    };
  }

  private async invokeTool(
    call: ToolCall,
    runId: string,
    sessionId: string,
    step: number,
    messageCount: number,
    index = 0
  ): Promise<{ message: Message; call: ToolCall }> {
    const prepared = await this.prepareTool(
      call,
      runId,
      sessionId,
      step,
      index
    );
    const executed = await this.executePrepared(prepared);
    if (!executed.started) {
      throw executed.result.error ?? new AbortError();
    }
    const message = await this.finishTool(prepared, executed.result, step);
    await this.emitStream({
      runId,
      sessionId,
      kind: STREAM_UPDATES,
      step,
      data: { messages: messageCount, tool: prepared.active.name },
    });
    return { message, call: prepared.active };
  }

  private async prepareTool(
    call: ToolCall,
    runId: string,
    sessionId: string,
    step: number,
    index = 0
  ): Promise<PreparedTool> {
    const actionId = `${runId}:tool:${step}:${index}`;
    this.throwIfAborted();
    const originalName = call.name;
    const originalArguments = structuredClone(call.arguments);
    if (!this.toolAllowed(originalName)) {
      throw new Error(`agent: tool ${originalName} is not allowed`);
    }
    await this.authorize(
      {
        kind: "tool.invoke",
        sessionId,
        toolName: originalName,
        arguments: structuredClone(originalArguments),
      },
      actionId
    );
    if (!this.executionOptions.tools) {
      throw new ToolNotFoundError(
        `tool ${originalName} is not registered`
      );
    }
    const toolCall: MiddlewareToolCall = {
      runId,
      sessionId,
      call,
    };
    await this.beforeTool(toolCall);
    const active = toolCall.call;
    if (toolCall.skip) {
      return {
        toolCall,
        active,
        execution: active,
        skip: true,
        value: toolCall.result,
        error: toolCall.error,
        actionId,
      };
    }
    if (!this.toolAllowed(active.name)) {
      throw new Error(`agent: tool ${active.name} is not allowed`);
    }
    const interrupted = await this.applyInterrupt(active, runId, sessionId);
    if (interrupted) {
      return {
        toolCall,
        active,
        execution: active,
        skip: true,
        value: interrupted.result,
        actionId,
      };
    }
    if (!this.toolAllowed(active.name)) {
      throw new Error(`agent: tool ${active.name} is not allowed`);
    }
    if (
      active.name !== originalName ||
      !isDeepStrictEqual(active.arguments, originalArguments)
    ) {
      await this.authorize(
        {
          kind: "tool.invoke",
          sessionId,
          toolName: active.name,
          arguments: structuredClone(active.arguments),
        },
        actionId
      );
    }
    const execution: ToolCall = {
      id: active.id,
      name: active.name,
      arguments: structuredClone(active.arguments),
    };
    const tool = (this.governedRegistry ?? this.executionOptions.tools).get(
      execution.name
    );
    await this.emit({
      type: "tool.call",
      sessionId,
      runId,
      data: {
        name: execution.name,
        arguments: structuredClone(execution.arguments),
      },
    });
    await this.emitStream({
      runId,
      sessionId,
      kind: STREAM_TASKS,
      step,
      data: {
        status: "start",
        name: execution.name,
        arguments: structuredClone(execution.arguments),
      },
    });
    return { toolCall, active, execution, tool, skip: false, actionId };
  }

  private async applyInterrupt(
    call: ToolCall,
    runId: string,
    sessionId: string
  ): Promise<{ result: unknown } | undefined> {
    if (!this.interruptOn.has(call.name)) return undefined;
    if (
      !this.executionOptions.onInterruptDecision &&
      !this.executionOptions.onInterrupt
    ) {
      throw new InterruptUnhandledError(
        `agent: approval handler not configured: ${call.name}`
      );
    }
    await this.emit({
      type: "tool.interrupt",
      sessionId,
      runId,
      data: {
        name: call.name,
        arguments: structuredClone(call.arguments),
      },
    });
    const callSnapshot = structuredClone(call);
    const interruptCall = structuredClone(call);
    const interrupt: Interrupt = { runId, sessionId, call: interruptCall };
    if (this.executionOptions.onInterruptDecision) {
      const decision = await maybeAwait(
        this.executionOptions.onInterruptDecision(interrupt)
      );
      assertApprovalCallUnchanged(call, callSnapshot, interrupt, callSnapshot);
      const action = decision?.action;
      if (action === INTERRUPT_APPROVE) return undefined;
      if (action === INTERRUPT_EDIT) {
        if (decision.arguments === undefined) {
          throw new InterruptDecisionInvalidError(
            "agent: edit requires arguments"
          );
        }
        call.arguments = structuredClone(decision.arguments);
        return undefined;
      }
      if (action === INTERRUPT_REJECT) {
        throw new ApprovalDeniedError(
          `agent: tool call denied by approval: ${callSnapshot.name}: ` +
            `${decision.reason ?? ""}`
        );
      }
      if (action === INTERRUPT_RESPOND) {
        return { result: decision.response ?? "" };
      }
      throw new InterruptDecisionInvalidError(
        `agent: invalid interrupt decision: ${String(action)}`
      );
    }
    const approval = this.executionOptions.onInterrupt!;
    const approved = await maybeAwait(approval(interrupt));
    assertApprovalCallUnchanged(call, callSnapshot, interrupt, callSnapshot);
    if (!approved) {
      throw new ApprovalDeniedError(
        `agent: tool call denied by approval: ${callSnapshot.name}`
      );
    }
    return undefined;
  }

  private async executePrepared(
    prepared: PreparedTool
  ): Promise<ExecutedTool> {
    if (prepared.skip) {
      return {
        result: { value: prepared.value, error: prepared.error },
        started: true,
      };
    }
    if (this.isAborted()) {
      return {
        result: { value: undefined, error: new AbortError() },
        started: false,
      };
    }
    const lifecycle = this.executionOptions.lifecycle;
    return withLifecycleAction(
      lifecycle,
      LIFECYCLE_TOOL_ACTION,
      prepared.actionId,
      async () => {
        if (this.isAborted()) {
          return {
            result: { value: undefined, error: new AbortError() },
            started: false,
          };
        }
        try {
          const value = await withLifecycleAttempt(
            lifecycle,
            LIFECYCLE_TOOL_ATTEMPT,
            "tool",
            () =>
              prepared.tool!.invoke(
                structuredClone(prepared.execution.arguments)
              )
          );
          return { result: { value }, started: true };
        } catch (caught) {
          return { result: { value: undefined, error: caught }, started: true };
        }
      }
    );
  }

  private async finishTool(
    prepared: PreparedTool,
    result: ToolResult,
    step: number
  ): Promise<Message> {
    const primaryError = result.error;
    let observerError: unknown;
    let observerFailed = false;
    try {
      await this.afterTool(prepared.toolCall, result);
    } catch (caught) {
      observerFailed = true;
      observerError = caught;
    }
    if (observerFailed) {
      const chosen =
        primaryError !== undefined && primaryError !== null
          ? primaryError
          : result.error;
      if (chosen !== undefined && chosen !== null) {
        attachSecondaryError(chosen, observerError);
        throw chosen;
      }
      throw observerError;
    }
    const taskData: Record<string, unknown> = {
      status: "end",
      name: prepared.execution.name,
      result: result.value,
    };
    if (result.error !== undefined && result.error !== null) {
      taskData.error =
        result.error instanceof Error
          ? result.error.message
          : String(result.error);
    }
    await this.emitStream({
      runId: prepared.toolCall.runId,
      sessionId: prepared.toolCall.sessionId,
      kind: STREAM_TASKS,
      step,
      data: taskData,
    });
    if (result.error !== undefined && result.error !== null) {
      throw result.error;
    }
    const active = prepared.execution;
    let content: string;
    try {
      const raw = Buffer.from(JSON.stringify(result.value) ?? "null", "utf8");
      content = raw.toString("utf8");
      const threshold = this.executionOptions.offloadThresholdBytes ?? 0;
      if (this.executionOptions.offloader && threshold > 0 && raw.length > threshold) {
        const ref = await this.executionOptions.offloader.offload(
          active.name,
          active.id,
          raw
        );
        if (!ref) {
          throw new Error(
            "agent: offloader returned an empty placeholder"
          );
        }
        content = ref;
      }
    } catch (caught) {
      if (caught instanceof Error && caught.message.includes("offloader")) {
        throw caught;
      }
      throw new Error(
        `agent: tool ${active.name} result is not JSON-serializable: ${String(caught)}`
      );
    }
    return { role: ROLE_TOOL, content, toolId: active.id };
  }

  private async beforeRun(
    state: RunState,
    entered: Middleware[]
  ): Promise<void> {
    for (const middleware of this.middleware) {
      entered.push(middleware);
      if (middleware.beforeRun) {
        await maybeAwait(middleware.beforeRun(state));
      }
    }
  }

  private async beforeModel(call: ModelCall): Promise<void> {
    for (const middleware of this.middleware) {
      if (middleware.beforeModel) {
        await maybeAwait(middleware.beforeModel(call));
      }
      if (call.skip) break;
    }
  }

  private async afterModel(
    call: ModelCall,
    response: Response
  ): Promise<void> {
    for (const middleware of this.middleware) {
      if (middleware.afterModel) {
        await maybeAwait(middleware.afterModel(call, response));
      }
    }
  }

  private async beforeTool(call: MiddlewareToolCall): Promise<void> {
    for (const middleware of this.middleware) {
      if (middleware.beforeTool) {
        await maybeAwait(middleware.beforeTool(call));
      }
      if (call.skip) break;
    }
  }

  private async afterTool(
    call: MiddlewareToolCall,
    result: ToolResult
  ): Promise<void> {
    for (const middleware of this.middleware) {
      if (middleware.afterTool) {
        await maybeAwait(middleware.afterTool(call, result));
      }
    }
  }

  private async afterRun(
    entered: Middleware[],
    result: Result | null,
    error: unknown
  ): Promise<unknown | null> {
    let firstError: unknown = null;
    for (const middleware of entered) {
      if (!middleware.afterRun) continue;
      try {
        await maybeAwait(middleware.afterRun(result, error));
      } catch (caught) {
        if (firstError === null) {
          firstError = caught;
        } else {
          attachSecondaryError(firstError, caught);
        }
        if (error === null || error === undefined) {
          error = caught;
        }
      }
    }
    return firstError;
  }

  private isAborted(): boolean {
    return Boolean(this.runExecution.signal?.aborted);
  }

  private throwIfAborted(): void {
    if (this.isAborted()) {
      if (deadlineExpired() || this.runExecution.deadlineAborted) {
        throw new DeadlineExceededError();
      }
      throw new AbortError();
    }
    if (deadlineExpired() || this.runExecution.deadlineAborted) {
      throw new DeadlineExceededError();
    }
  }

  private async authorize(action: Action, actionId?: string): Promise<void> {
    const policy = this.executionOptions.policy;
    if (!policy) return;
    const lifecycle = this.executionOptions.lifecycle;
    const check = () =>
      withLifecycleAttempt(lifecycle, LIFECYCLE_POLICY, "policy", async () => {
        const decision = validateDecision(
          await maybeAwait(policy.authorize(action))
        );
        if (!decision.allowed) {
          throw new PolicyDeniedError(
            `agent: ${action.kind} denied: ${decision.reason ?? ""}`
          );
        }
      });
    if (actionId === undefined) {
      await check();
      return;
    }
    await withLifecycleActionId(actionId, check);
  }

  private async emit(event: Event): Promise<void> {
    if (!this.executionOptions.events) return;
    await this.executionOptions.events.emit({
      ...event,
      at: event.at ?? new Date().toISOString(),
    });
  }

  private async emitStream(part: StreamPart): Promise<void> {
    const callback = this.executionOptions.onStream;
    if (!callback) return;
    try {
      await maybeAwait(
        callback({
          ...part,
          at: part.at ?? new Date().toISOString(),
        })
      );
    } catch (error) {
      if (this.governedTools === null) throw error;
      const message =
        error instanceof Error ? error.message : String(error);
      throw new StreamDeliveryError(
        message || "stream delivery failed",
        error
      );
    }
  }
}

export type { Decision };
