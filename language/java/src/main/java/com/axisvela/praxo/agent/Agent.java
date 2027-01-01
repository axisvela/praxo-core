package com.axisvela.praxo.agent;

import com.axisvela.praxo.ErrorClassifier;
import com.axisvela.praxo.ExecutionLedger;
import com.axisvela.praxo.ExecutionOutcome;
import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.context.ContextBudget;
import com.axisvela.praxo.context.Contexts;
import com.axisvela.praxo.context.ModelSummarizer;
import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.hitl.Interrupt;
import com.axisvela.praxo.hitl.InterruptAction;
import com.axisvela.praxo.hitl.InterruptDecision;
import com.axisvela.praxo.middleware.CallLimitMiddleware;
import com.axisvela.praxo.middleware.FallbackModel;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.MiddlewareToolCall;
import com.axisvela.praxo.middleware.ModelCall;
import com.axisvela.praxo.middleware.PiiMiddleware;
import com.axisvela.praxo.middleware.RunState;
import com.axisvela.praxo.middleware.StructuredOutput;
import com.axisvela.praxo.middleware.ToolResult;
import com.axisvela.praxo.middleware.ToolSelectionMiddleware;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Request;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.model.ToolSpec;
import com.axisvela.praxo.model.Usage;
import com.axisvela.praxo.policy.Action;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.stream.Streams;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

public final class Agent {
    private static final AtomicLong RUN_SEQUENCE = new AtomicLong();

    private static final class PreparedTool {
        private final MiddlewareToolCall toolCall;
        private final ToolCall active;
        private final ToolCall execution;
        private final Tool tool;
        private final boolean skip;
        private final Object value;
        private final Throwable error;
        private final String actionId;
        private final LifecycleSupport.Context lifecycleContext;

        private PreparedTool(MiddlewareToolCall toolCall, ToolCall active,
                ToolCall execution, Tool tool, boolean skip,
                Object value, Throwable error, String actionId,
                LifecycleSupport.Context lifecycleContext) {
            this.toolCall = toolCall;
            this.active = active;
            this.execution = execution;
            this.tool = tool;
            this.skip = skip;
            this.value = value;
            this.error = error;
            this.actionId = actionId;
            this.lifecycleContext = lifecycleContext;
        }
    }

    private record InterruptOutcome(boolean skip, Object value) {
    }

    private final AgentOptions options;
    private final String systemPrompt;
    private final List<Middleware> middleware;
    private final List<Middleware.ModelMiddleware> modelMiddleware;
    private final Set<String> governedTools;
    private final Registry governedRegistry;

    public Agent(AgentOptions options) {
        options = new AgentOptions(options);
        if (options.legacy) {
            if (options.requirePolicy && options.policy == null) {
                throw new PraxoException(
                        "AGENT_INVALID_OPTIONS",
                        "agent: require policy: policy is required");
            }
            if (options.requireToolScope && options.allowedTools.isEmpty()) {
                throw new PraxoException(
                        "AGENT_INVALID_OPTIONS",
                        "agent: require tool scope: allowedTools must not be empty");
            }
            this.governedTools = null;
            this.governedRegistry = null;
        } else {
            this.governedTools = resolveGoverned(options);
            Registry bound = new Registry();
            if (options.tools != null) {
                for (String name : this.governedTools) {
                    bound.register(options.tools.get(name));
                }
            }
            this.governedRegistry = bound;
        }
        this.options = options;
        String memory = Contexts.loadAgentsMd(options.memoryFiles);
        this.systemPrompt = memory.isEmpty()
                ? options.systemPrompt
                : (options.systemPrompt + "\n\n" + memory).trim();
        List<Middleware> items = new ArrayList<>(options.middleware);
        if (options.structuredOutput != null) {
            items.add(options.structuredOutput);
        }
        if (options.piiRedactor != null) {
            items.add(new PiiMiddleware(options.piiRedactor));
        }
        if (options.toolSelector != null) {
            items.add(new ToolSelectionMiddleware(options.toolSelector));
        }
        if (options.piiRedactor != null
                && options.compactor instanceof ModelSummarizer summarizer
                && summarizer.model() != null) {
            options.compactor = summarizer.withModel(
                    new RedactingModel(summarizer.model(),
                            new PiiMiddleware(options.piiRedactor)));
        }
        if (options.modelCallLimit > 0 || options.toolCallLimit > 0) {
            items.add(new CallLimitMiddleware(
                    options.modelCallLimit, options.toolCallLimit));
        }
        this.middleware = Middleware.merge(items);
        List<Middleware.ModelMiddleware> models =
                new ArrayList<>(options.modelMiddleware);
        if (options.fallbackModel != null) {
            models.add(FallbackModel.fallback(options.fallbackModel));
        }
        this.modelMiddleware = models;
    }

    public Result run(Session session, String prompt) throws Exception {
        if (options.deadlineMillis <= 0) {
            return runInternal(session, prompt);
        }
        try (ExecutionDeadline.Scope ignored =
                ExecutionDeadline.enter(options.deadlineMillis)) {
            if (ExecutionDeadline.expired()) {
                throw PraxoException.deadlineExceeded();
            }
            return runInternal(session, prompt);
        }
    }

    private Result runInternal(Session session, String prompt)
            throws Exception {
        Model model = options.model;
        if (model == null) {
            throw new IllegalArgumentException("agent: model is required");
        }
        String runId = "run-" + System.nanoTime() + "-" + RUN_SEQUENCE.incrementAndGet();
        try (ExecutionCorrelation.Scope ignored =
                ExecutionCorrelation.enter(runId, session.id);
                LifecycleSupport.Scope lifecycleIgnored =
                        LifecycleSupport.enterRun()) {
            return runCorrelated(session, prompt, runId);
        }
    }

    private Result runCorrelated(Session session, String prompt, String runId)
            throws Exception {
        int maxSteps = options.maxSteps > 0 ? options.maxSteps : 8;
        List<Message> messages = new ArrayList<>(session.messages);
        if (!systemPrompt.isEmpty()) {
            messages.add(0, Message.of(Message.SYSTEM, systemPrompt));
        }
        messages.add(Message.of(Message.USER, prompt));
        Usage usage = Usage.zero();
        boolean usageKnown = true;

        List<Middleware> entered = new ArrayList<>();
        try {
            beforeRun(new RunState(runId, session, prompt), entered);
        } catch (Exception error) {
            afterRun(entered, null, error);
            throw error;
        }
        LifecycleSupport.observe(options.lifecycle, LifecycleSupport.current(),
                LifecycleKind.RUN, LifecyclePhase.START, null);
            boolean afterRunInvoked = false;
            boolean completionStarted = false;
            boolean outcomeRecorded = false;
        ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor();
        try {
            Map<String, Object> values = new LinkedHashMap<>();
            values.put("prompt", prompt);
            values.put("messages", messages.size());
            emitStream(runId, session.id, Streams.VALUES, 0, values);
            emit(new Event("run.started", session.id, runId, null, null));
            for (int step = 1; step <= maxSteps; step++) {
                throwIfCancelled();
                String modelActionId = runId + ":model:" + step;
                Response response;
                try (LifecycleSupport.Scope actionScope =
                        LifecycleSupport.withAction(modelActionId)) {
                    LifecycleSupport.Context actionContext =
                            LifecycleSupport.current();
                    LifecycleSupport.observe(options.lifecycle, actionContext,
                            LifecycleKind.MODEL_ACTION, LifecyclePhase.START, null);
                    Throwable actionFailure = null;
                    try {
                        authorize(Action.of("model.generate", session.id));
                        messages = new ArrayList<>(compact(messages));
                        Request request = new Request(
                                null, messages, toolSpecs(), options.toolChoice,
                                options.responseFormat, null, 0);
                        ModelCall call = new ModelCall(runId, session.id, request);
                        beforeModel(call);
                        if (call.skip) {
                            if (call.response == null) {
                                throw new IllegalStateException(
                                        "agent: model middleware skipped without a response");
                            }
                            response = call.response;
                        } else {
                            LifecycleSupport.Context attemptContext =
                                    actionContext.nextAttempt("model");
                            LifecycleSupport.observe(options.lifecycle,
                                    attemptContext, LifecycleKind.MODEL_ATTEMPT,
                                    LifecyclePhase.START, null);
                            Throwable attemptFailure = null;
                            try {
                                response = AgentTasks.generate(
                                        call.request, executor, options, modelMiddleware);
                            } catch (Exception | Error error) {
                                attemptFailure = error;
                                throw error;
                            } finally {
                                LifecycleSupport.observe(options.lifecycle,
                                        attemptContext, LifecycleKind.MODEL_ATTEMPT,
                                        LifecyclePhase.END, attemptFailure);
                            }
                        }
                        afterModel(call, response);
                    } catch (Exception | Error error) {
                        actionFailure = error;
                        throw error;
                    } finally {
                        LifecycleSupport.observe(options.lifecycle, actionContext,
                                LifecycleKind.MODEL_ACTION, LifecyclePhase.END,
                                actionFailure);
                    }
                }
                emitStream(runId, session.id, Streams.MESSAGES, step,
                        response.message());
                if (response.usage() == null) {
                    usageKnown = false;
                } else {
                    usage = usage.plus(response.usage());
                }
                if (options.maxTokens > 0) {
                    if (!usageKnown) {
                        throw new PraxoException(
                                "AGENT_MAX_TOKENS",
                                "agent: max tokens exceeded: usage unavailable");
                    }
                    if (usage.inputTokens() + usage.outputTokens() > options.maxTokens) {
                        throw PraxoException.maxTokens();
                    }
                }
                if (response.message().toolCalls().isEmpty()) {
                    messages.add(response.message());
                    Result result = new Result(
                            runId, response.message().content(), step,
                            usageKnown ? usage : null);
                    afterRunInvoked = true;
                    Throwable cleanupError = afterRun(entered, result, null);
                    if (cleanupError instanceof Exception exception) {
                        throw exception;
                    }
                    if (cleanupError instanceof Error error) {
                        throw error;
                    }
                    if (cleanupError != null) {
                        throw new RuntimeException(cleanupError);
                    }
                    throwIfCancelled();
                    emitStream(runId, session.id, Streams.CHECKPOINT,
                            result.steps, result);
                    completionStarted = true;
                    emit(new Event("run.completed", session.id, runId, null, null));
                    outcomeRecorded = true;
                    recordOutcome(runId, session.id, "succeeded", "OK");
                    LifecycleSupport.observe(options.lifecycle,
                            LifecycleSupport.current(), LifecycleKind.RUN,
                            LifecyclePhase.END, null);
                    return result;
                }
                ToolBatch batch = invokeTools(
                        response.message().toolCalls(), runId, session.id,
                        step, messages.size() + 1, executor);
                messages.add(new Message(
                        response.message().role(),
                        response.message().content(),
                        response.message().contentBlocks(),
                        batch.calls(),
                        response.message().toolId()));
                messages.addAll(batch.messages());
            }
            throw PraxoException.maxSteps();
        } catch (Exception error) {
            Exception finalError = error;
            if (ExecutionDeadline.expired()
                    && ((error instanceof PraxoException praxo
                            && "AGENT_ABORTED".equals(praxo.code))
                            || error instanceof java.util.concurrent.CancellationException)) {
                finalError = PraxoException.deadlineExceeded();
                finalError.initCause(error);
            }
            if (!afterRunInvoked) {
                Throwable cleanupError = afterRun(entered, null, finalError);
                if (cleanupError != null && cleanupError != finalError) {
                    finalError.addSuppressed(cleanupError);
                }
            }
            if (!completionStarted) {
                if (finalError instanceof PraxoException praxo
                        && "AGENT_ABORTED".equals(praxo.code)) {
                    try {
                        Map<String, Object> status = new LinkedHashMap<>();
                        status.put("status", "cancelled");
                        status.put("reason", "AGENT_ABORTED");
                        emitStream(runId, session.id, Streams.VALUES, 0, status);
                    } catch (Exception ignored) {
                        // preserve the cancellation
                    }
                }
                try {
                    Map<String, Object> data = new LinkedHashMap<>();
                    data.put("error", finalError.getMessage());
                    emit(new Event("run.failed", session.id, runId, data, null));
                } catch (Exception ignored) {
                    // event sinks must not mask the run error
                }
            }
            if (!outcomeRecorded) {
                outcomeRecorded = true;
                try {
                    boolean cancelled = finalError instanceof PraxoException praxo
                            && "AGENT_ABORTED".equals(praxo.code);
                    String state = cancelled ? "cancelled" : "failed";
                    String reason = ErrorClassifier.classify(
                            finalError, "run.execute").code();
                    recordOutcome(runId, session.id, state, reason);
                } catch (Exception ledgerError) {
                    finalError.addSuppressed(ledgerError);
                }
            }
            LifecycleSupport.observe(options.lifecycle,
                    LifecycleSupport.current(), LifecycleKind.RUN,
                    LifecyclePhase.END, finalError);
            throw finalError;
        } finally {
            AgentTasks.close(executor);
        }
    }

    private void recordOutcome(String runId, String sessionId, String state,
            String reason) throws Exception {
        ExecutionLedger.OutcomeLedger ledger = options.outcomeLedger;
        if (ledger == null) {
            return;
        }
        ledger.recordOutcome(new ExecutionLedger.OutcomeRecord(
                runId,
                sessionId,
                state,
                reason,
                ExecutionOutcome.EffectCertainty.UNKNOWN,
                false));
    }

    private List<Message> compact(List<Message> messages) throws Exception {
        ContextBudget budget = options.context;
        if (budget == null || budget.maxTokens() <= 0) {
            return messages;
        }
        List<Message> current = messages;
        if (options.compactor != null
                && Contexts.estimateTokens(current) > budget.maxTokens()) {
            current = options.compactor.compact(current, budget);
        }
        ContextBudget.Result result = budget.compact(current);
        if (!result.ok()) {
            throw PraxoException.contextBudget();
        }
        return result.messages();
    }

    private static Set<String> resolveGoverned(AgentOptions options) {
        if (options.policy == null && !options.allowNoPolicy) {
            throw new PraxoException(
                    "AGENT_INVALID_OPTIONS",
                    "agent: policy required unless explicitly allowed absent");
        }
        if (options.requirePolicy && options.allowNoPolicy) {
            throw new PraxoException(
                    "AGENT_INVALID_OPTIONS",
                    "agent: require policy conflicts with allow no policy");
        }
        if (options.scope != null && !options.allowedTools.isEmpty()) {
            throw new PraxoException(
                    "AGENT_INVALID_OPTIONS",
                    "agent: legacy allowedTools and scope must not be combined");
        }
        ToolScope scope = options.scope;
        if (scope == null) {
            if (options.allowedTools.isEmpty()) {
                throw new PraxoException(
                        "AGENT_INVALID_OPTIONS",
                        "agent: explicit tool scope required");
            }
            scope = ToolScope.named(options.allowedTools.toArray(new String[0]));
        }
        switch (scope.mode) {
            case NONE:
                return Set.of();
            case NAMED: {
                if (scope.names.isEmpty()) {
                    throw new PraxoException(
                            "AGENT_INVALID_OPTIONS",
                            "agent: named scope requires at least one name");
                }
                if (options.tools == null) {
                    throw new PraxoException(
                            "AGENT_INVALID_OPTIONS",
                            "agent: named scope requires a tool registry");
                }
                Set<String> registered = new HashSet<>();
                for (ToolSpec spec : options.tools.specs()) {
                    registered.add(spec.name());
                }
                for (String name : scope.names) {
                    if (!registered.contains(name)) {
                        throw new PraxoException(
                                "AGENT_INVALID_OPTIONS",
                                "agent: scoped tool " + name + " is not registered");
                    }
                }
                return Set.copyOf(scope.names);
            }
            case ALL_REGISTERED: {
                if (options.tools == null) {
                    return Set.of();
                }
                Set<String> all = new HashSet<>();
                for (ToolSpec spec : options.tools.specs()) {
                    all.add(spec.name());
                }
                return all;
            }
            default:
                throw new PraxoException(
                        "AGENT_INVALID_OPTIONS",
                        "agent: explicit tool scope required");
        }
    }

    private List<ToolSpec> toolSpecs() {
        if (governedRegistry != null) {
            return governedRegistry.specs();
        }
        if (options.tools == null) {
            return List.of();
        }
        List<ToolSpec> specs = options.tools.specs();
        if (options.allowedTools.isEmpty()) {
            return specs;
        }
        Set<String> allowed = Set.copyOf(options.allowedTools);
        List<ToolSpec> out = new ArrayList<>();
        for (ToolSpec spec : specs) {
            if (allowed.contains(spec.name())) {
                out.add(spec);
            }
        }
        return out;
    }

    private boolean toolAllowed(String name) {
        if (governedTools != null) {
            return governedTools.contains(name);
        }
        return options.allowedTools.isEmpty()
                || options.allowedTools.contains(name);
    }

    private static Map<String, Object> copyArguments(Map<String, Object> arguments) {
        return Json.asObject(Json.parse(Json.stringify(arguments)));
    }

    private static ToolCall copyCall(ToolCall call) {
        return new ToolCall(call.id(), call.name(), copyArguments(call.arguments()));
    }

    private static void checkApprovalCallUnchanged(
            ToolCall call, ToolCall snapshot, Interrupt interrupt,
            ToolCall interruptSnapshot) {
        if (!sameCall(call, snapshot) || !sameCall(interrupt.call, interruptSnapshot)) {
            throw PraxoException.approvalDenied(
                    "agent: tool call denied by approval: " + snapshot.name()
                    + ": arguments changed after approval");
        }
    }

    private static boolean sameCall(ToolCall left, ToolCall right) {
        return left.id().equals(right.id())
                && left.name().equals(right.name())
                && copyArguments(left.arguments()).equals(copyArguments(right.arguments()));
    }

    private record ToolBatch(List<Message> messages, List<ToolCall> calls) {
    }

    private record ToolOutcome(Message message, ToolCall call) {
    }

    private static final class ToolStreamState {
        private final int baseMessages;
        private int successful;
        private boolean failed;

        private ToolStreamState(int baseMessages) {
            this.baseMessages = baseMessages;
        }
    }

    private ToolBatch invokeTools(
            List<ToolCall> calls, String runId, String sessionId, int step,
            int baseMessages, ExecutorService executor) throws Exception {
        ToolStreamState state = new ToolStreamState(baseMessages);
        AgentTasks.Finisher<PreparedTool, ToolResult, Message> finish =
                (item, result) -> {
                    try {
                        Message message = finishTool(
                                item, result, runId, sessionId, step);
                        if (!state.failed) {
                            state.successful += 1;
                            Map<String, Object> data = new LinkedHashMap<>();
                            data.put("messages",
                                    state.baseMessages + state.successful);
                            data.put("tool", item.active.name());
                            emitStream(runId, sessionId, Streams.UPDATES,
                                    step, data);
                        }
                        return message;
                    } catch (Exception error) {
                        state.failed = true;
                        throw error;
                    } catch (Error error) {
                        state.failed = true;
                        throw error;
                    }
                };
        if (options.maxParallelTools <= 1 || calls.size() <= 1) {
            List<Message> out = new ArrayList<>();
            List<ToolCall> effective = new ArrayList<>();
            for (int index = 0; index < calls.size(); index++) {
                ToolCall call = calls.get(index);
                String actionId = runId + ":tool:" + step + ":" + index;
                PreparedTool item = prepareTool(
                        call, runId, sessionId, step, actionId);
                effective.add(item.active);
                ToolOutcome outcome = AgentTasks.single(
                        item, executor, options.cancellation,
                        this::executeTool,
                        (current, result) -> new ToolOutcome(
                                finish.finish(current, result),
                                current.active));
                out.add(outcome.message());
            }
            return new ToolBatch(out, effective);
        }
        List<PreparedTool> prepared = new ArrayList<>();
        for (int index = 0; index < calls.size(); index++) {
            String actionId = runId + ":tool:" + step + ":" + index;
            prepared.add(prepareTool(
                    calls.get(index), runId, sessionId, step, actionId));
        }
        List<Message> messages = AgentTasks.parallel(prepared,
                options.maxParallelTools, executor, options.cancellation,
                this::executeTool, finish);
        List<ToolCall> effective = new ArrayList<>();
        for (PreparedTool item : prepared) {
            effective.add(item.active);
        }
        return new ToolBatch(messages, effective);
    }

    private PreparedTool prepareTool(
            ToolCall call, String runId, String sessionId, int step,
            String actionId) throws Exception {
        try (LifecycleSupport.Scope actionScope =
                LifecycleSupport.withAction(actionId)) {
            LifecycleSupport.Context lifecycleContext =
                    LifecycleSupport.current();
            String originalName = call.name();
            Map<String, Object> originalArguments = copyArguments(call.arguments());
            if (!toolAllowed(originalName)) {
                throw new IllegalArgumentException(
                        "agent: tool " + originalName + " is not allowed");
            }
            authorize(new Action("tool.invoke", sessionId, originalName,
                    copyArguments(originalArguments)));
            if (options.tools == null) {
                throw PraxoException.toolNotFound(
                        "tool " + originalName + " is not registered");
            }
            MiddlewareToolCall toolCall = new MiddlewareToolCall(
                    runId, sessionId, call);
            beforeTool(toolCall);
            ToolCall active = toolCall.call;
            if (toolCall.skip) {
                return new PreparedTool(
                        toolCall, active, active, null, true,
                        toolCall.result, toolCall.error,
                        actionId, lifecycleContext);
            }
            if (!toolAllowed(active.name())) {
                throw new IllegalArgumentException(
                        "agent: tool " + active.name() + " is not allowed");
            }
            InterruptOutcome interrupt = applyInterrupt(toolCall, runId, sessionId);
            active = toolCall.call;
            if (interrupt.skip()) {
                return new PreparedTool(
                        toolCall, active, active, null, true,
                        interrupt.value(), null, actionId, lifecycleContext);
            }
            if (!toolAllowed(active.name())) {
                throw new IllegalArgumentException(
                        "agent: tool " + active.name() + " is not allowed");
            }
            if (!active.name().equals(originalName)
                    || !active.arguments().equals(originalArguments)) {
                authorize(new Action("tool.invoke", sessionId, active.name(),
                        copyArguments(active.arguments())));
            }
            ToolCall execution = new ToolCall(
                    active.id(), active.name(), copyArguments(active.arguments()));
            Registry tools = governedRegistry != null
                    ? governedRegistry : options.tools;
            Tool tool = tools.get(execution.name());
            Map<String, Object> data = new LinkedHashMap<>();
            data.put("name", execution.name());
            data.put("arguments", copyArguments(execution.arguments()));
            emit(new Event("tool.call", sessionId, runId, data, null));
            Map<String, Object> task = new LinkedHashMap<>();
            task.put("status", "start");
            task.put("name", execution.name());
            task.put("arguments", copyArguments(execution.arguments()));
            emitStream(runId, sessionId, Streams.TASKS, step, task);
            return new PreparedTool(
                    toolCall, active, execution, tool, false, null, null,
                    actionId, lifecycleContext);
        }
    }

    private InterruptOutcome applyInterrupt(
            MiddlewareToolCall toolCall, String runId, String sessionId)
            throws Exception {
        ToolCall call = toolCall.call;
        if (!options.interruptOn.contains(call.name())) {
            return new InterruptOutcome(false, null);
        }
        if (options.onInterruptDecision == null && options.onInterrupt == null) {
            throw PraxoException.interruptUnhandled();
        }
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("name", call.name());
        data.put("arguments", copyArguments(call.arguments()));
        emit(new Event("tool.interrupt", sessionId, runId, data, null));
        ToolCall snapshot = copyCall(call);
        ToolCall interruptCall = copyCall(call);
        Interrupt interrupt = new Interrupt(runId, sessionId, interruptCall);
        if (options.onInterruptDecision != null) {
            InterruptDecision decision = options.onInterruptDecision.decide(interrupt);
            checkApprovalCallUnchanged(toolCall.call, snapshot, interrupt, snapshot);
            if (decision == null) {
                throw PraxoException.interruptDecisionInvalid(
                        "agent: invalid interrupt decision");
            }
            switch (decision.action == null ? "" : decision.action) {
                case InterruptAction.APPROVE:
                    return new InterruptOutcome(false, null);
                case InterruptAction.EDIT:
                    if (decision.arguments == null) {
                        throw PraxoException.interruptDecisionInvalid(
                                "agent: edit requires arguments");
                    }
                    toolCall.call = new ToolCall(
                            snapshot.id(), snapshot.name(),
                            copyArguments(decision.arguments));
                    return new InterruptOutcome(false, null);
                case InterruptAction.REJECT:
                    throw PraxoException.approvalDenied(
                            "agent: tool call denied by approval: "
                                    + snapshot.name() + ": " + decision.reason);
                case InterruptAction.RESPOND:
                    return new InterruptOutcome(true, decision.response);
                default:
                    throw PraxoException.interruptDecisionInvalid(
                            "agent: invalid interrupt decision: "
                                    + decision.action);
            }
        }
        if (!options.onInterrupt.approve(interrupt)) {
            throw PraxoException.approvalDenied(
                    "agent: tool call denied by approval: " + snapshot.name());
        }
        checkApprovalCallUnchanged(toolCall.call, snapshot, interrupt, snapshot);
        return new InterruptOutcome(false, null);
    }

    private ToolResult executeTool(PreparedTool prepared) {
        if (prepared.skip) {
            return executePrepared(prepared);
        }
        LifecycleSupport.Context actionContext = prepared.lifecycleContext;
        LifecycleSupport.observe(options.lifecycle, actionContext,
                LifecycleKind.TOOL_ACTION, LifecyclePhase.START, null);
        Throwable failure = null;
        try {
            ToolResult result = executePrepared(prepared);
            failure = result.error;
            return result;
        } catch (RuntimeException | Error error) {
            failure = error;
            throw error;
        } finally {
            LifecycleSupport.observe(options.lifecycle, actionContext,
                    LifecycleKind.TOOL_ACTION, LifecyclePhase.END, failure);
        }
    }

    private ToolResult executePrepared(PreparedTool prepared) {
        if (prepared.skip) {
            return new ToolResult(prepared.value, prepared.error);
        }
        LifecycleSupport.Context attemptContext =
                prepared.lifecycleContext == null
                        ? null
                        : prepared.lifecycleContext.nextAttempt("tool");
        LifecycleSupport.observe(options.lifecycle, attemptContext,
                LifecycleKind.TOOL_ATTEMPT, LifecyclePhase.START, null);
        Throwable failure = null;
        try {
            return new ToolResult(prepared.tool.invoke(
                    copyArguments(prepared.execution.arguments())), null);
        } catch (Exception caught) {
            failure = caught;
            return new ToolResult(null, caught);
        } catch (Error error) {
            failure = error;
            throw error;
        } finally {
            LifecycleSupport.observe(options.lifecycle, attemptContext,
                    LifecycleKind.TOOL_ATTEMPT, LifecyclePhase.END, failure);
        }
    }

    private Message finishTool(PreparedTool prepared, ToolResult result,
            String runId, String sessionId, int step) throws Exception {
        Throwable primaryError = result.error;
        Throwable observerError = null;
        try {
            afterTool(prepared.toolCall, result);
        } catch (Throwable caught) {
            observerError = caught;
        }
        if (observerError != null) {
            Throwable chosen = primaryError != null
                    ? primaryError : result.error;
            if (chosen != null) {
                if (observerError != chosen) {
                    chosen.addSuppressed(observerError);
                }
                if (chosen instanceof RuntimeException runtime) {
                    throw runtime;
                }
                if (chosen instanceof Error error) {
                    throw error;
                }
                throw new RuntimeException(chosen);
            }
            if (observerError instanceof RuntimeException runtime) {
                throw runtime;
            }
            if (observerError instanceof Error error) {
                throw error;
            }
            throw new RuntimeException(observerError);
        }
        Map<String, Object> task = new LinkedHashMap<>();
        task.put("status", "end");
        task.put("name", prepared.active.name());
        task.put("result", result.value);
        if (result.error != null) {
            task.put("error", errorMessage(result.error));
        }
        emitStream(runId, sessionId, Streams.TASKS, step, task);
        if (result.error != null) {
            if (result.error instanceof RuntimeException runtime) {
                throw runtime;
            }
            if (result.error instanceof Error error) {
                throw error;
            }
            throw new RuntimeException(result.error);
        }
        String content = Json.stringify(result.value);
        byte[] raw = content.getBytes(StandardCharsets.UTF_8);
        if (options.offloader != null
                && options.offloadThresholdBytes > 0
                && raw.length > options.offloadThresholdBytes) {
            String reference = options.offloader.offload(
                    prepared.execution.name(), prepared.execution.id(), raw);
            if (reference == null || reference.isEmpty()) {
                throw new IllegalStateException(
                        "agent: offloader returned an empty placeholder");
            }
            content = reference;
        }
        return Message.tool(content, prepared.active.id());
    }

    private void beforeRun(RunState state, List<Middleware> entered)
            throws Exception {
        for (Middleware item : middleware) {
            entered.add(item);
            item.beforeRun(state);
        }
    }

    private void beforeModel(ModelCall call) throws Exception {
        for (Middleware item : middleware) {
            item.beforeModel(call);
            if (call.skip) {
                break;
            }
        }
    }

    private void afterModel(ModelCall call, Response response) throws Exception {
        for (Middleware item : middleware) {
            item.afterModel(call, response);
        }
    }

    private void beforeTool(MiddlewareToolCall call) throws Exception {
        for (Middleware item : middleware) {
            item.beforeTool(call);
            if (call.skip) {
                break;
            }
        }
    }

    private void afterTool(MiddlewareToolCall call, ToolResult result)
            throws Exception {
        for (Middleware item : middleware) {
            item.afterTool(call, result);
        }
    }

    private Throwable afterRun(List<Middleware> entered, Result result,
            Throwable error) {
        Throwable firstError = null;
        for (Middleware item : entered) {
            try {
                item.afterRun(result, error);
            } catch (Throwable caught) {
                if (firstError == null) {
                    firstError = caught;
                } else if (firstError != caught) {
                    firstError.addSuppressed(caught);
                }
                if (error == null) {
                    error = caught;
                }
            }
        }
        return firstError;
    }

    private void authorize(Action action) throws Exception {
        if (options.policy == null) {
            return;
        }
        LifecycleSupport.Context base = LifecycleSupport.current();
        LifecycleSupport.Context policyContext =
                base == null ? null : base.nextAttempt("policy");
        LifecycleSupport.observe(options.lifecycle, policyContext,
                LifecycleKind.POLICY, LifecyclePhase.START, null);
        Decision decision;
        try {
            decision = options.policy.authorize(action);
        } catch (PraxoException error) {
            LifecycleSupport.observe(options.lifecycle, policyContext,
                    LifecycleKind.POLICY, LifecyclePhase.END, error);
            throw error;
        } catch (Exception error) {
            PraxoException failure = PraxoException.policy("policy backend failed");
            failure.initCause(error);
            LifecycleSupport.observe(options.lifecycle, policyContext,
                    LifecycleKind.POLICY, LifecyclePhase.END, failure);
            throw failure;
        }
        if (decision == null) {
            PraxoException failure =
                    PraxoException.policy("policy: invalid authorization decision");
            LifecycleSupport.observe(options.lifecycle, policyContext,
                    LifecycleKind.POLICY, LifecyclePhase.END, failure);
            throw failure;
        }
        if (!decision.allowed()) {
            PraxoException denied = new PraxoException(
                    "AGENT_POLICY_DENIED",
                    "agent: " + action.kind() + " denied: "
                            + (decision.reason() == null ? "" : decision.reason()));
            LifecycleSupport.observe(options.lifecycle, policyContext,
                    LifecycleKind.POLICY, LifecyclePhase.END, denied);
            throw denied;
        }
        LifecycleSupport.observe(options.lifecycle, policyContext,
                LifecycleKind.POLICY, LifecyclePhase.END, null);
    }

    private void throwIfCancelled() {
        if (ExecutionDeadline.expired()) {
            throw PraxoException.deadlineExceeded();
        }
        if (options.cancellation != null && options.cancellation.isCancelled()) {
            throw PraxoException.aborted();
        }
    }

    private void emit(Event event) throws Exception {
        if (options.events == null) {
            return;
        }
        options.events.emit(event.at() == null
                ? new Event(event.type(), event.sessionId(), event.runId(),
                        event.data(), Instant.now().toString())
                : event);
    }

    private void emitStream(String runId, String sessionId, String kind,
            int step, Object data) throws Exception {
        if (options.onStream == null) {
            return;
        }
        Streams.StreamPart part = new Streams.StreamPart(
                runId, sessionId, kind, step, data, Instant.now().toString());
        try {
            options.onStream.accept(part);
        } catch (Exception error) {
            if (options.legacy) {
                throw error;
            }
            throw classifyStreamFailure(error);
        }
    }

    static PraxoException classifyStreamFailure(Throwable error) {
        ErrorClassifier.ErrorClass classified =
                ErrorClassifier.classify(error, "stream.deliver");
        if (error instanceof PraxoException praxo
                && praxo.code.equals(classified.code())) {
            return praxo;
        }
        PraxoException mapped = new PraxoException(
                classified.code(), errorMessage(error));
        mapped.initCause(error);
        return mapped;
    }

    private static String errorMessage(Throwable error) {
        String message = error.getMessage();
        return message == null || message.isEmpty()
                ? error.toString() : message;
    }
}
