package com.axisvela.praxo.agent;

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

        private PreparedTool(MiddlewareToolCall toolCall, ToolCall active,
                ToolCall execution, Tool tool, boolean skip,
                Object value, Throwable error) {
            this.toolCall = toolCall;
            this.active = active;
            this.execution = execution;
            this.tool = tool;
            this.skip = skip;
            this.value = value;
            this.error = error;
        }
    }

    private record InterruptOutcome(boolean skip, Object value) {
    }

    private final AgentOptions options;
    private final String systemPrompt;
    private final List<Middleware> middleware;
    private final List<Middleware.ModelMiddleware> modelMiddleware;
    private final Set<String> governedTools;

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
        } else {
            this.governedTools = resolveGoverned(options);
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
        Model model = options.model;
        if (model == null) {
            throw new IllegalArgumentException("agent: model is required");
        }
        int maxSteps = options.maxSteps > 0 ? options.maxSteps : 8;
        String runId = "run-" + System.nanoTime() + "-" + RUN_SEQUENCE.incrementAndGet();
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
            boolean afterRunInvoked = false;
            boolean completionStarted = false;
        ExecutorService executor = Executors.newVirtualThreadPerTaskExecutor();
        try {
            emit(new Event("run.started", session.id, runId, null, null));
            for (int step = 1; step <= maxSteps; step++) {
                throwIfCancelled();
                authorize(Action.of("model.generate", session.id));
                messages = new ArrayList<>(compact(messages));
                Request request = new Request(
                        null, messages, toolSpecs(), options.toolChoice,
                        options.responseFormat, null, 0);
                ModelCall call = new ModelCall(runId, session.id, request);
                beforeModel(call);
                Response response;
                if (call.skip) {
                    if (call.response == null) {
                        throw new IllegalStateException(
                                "agent: model middleware skipped without a response");
                    }
                    response = call.response;
                } else {
                    response = AgentTasks.generate(
                            call.request, executor, options, modelMiddleware);
                }
                afterModel(call, response);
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
                    completionStarted = true;
                    emit(new Event("run.completed", session.id, runId, null, null));
                    return result;
                }
                ToolBatch batch = invokeTools(
                        response.message().toolCalls(), runId, session.id,
                        executor);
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
            if (!afterRunInvoked) {
                afterRun(entered, null, error);
            }
            if (!completionStarted) {
                try {
                    Map<String, Object> data = new LinkedHashMap<>();
                    data.put("error", error.getMessage());
                    emit(new Event("run.failed", session.id, runId, data, null));
                } catch (Exception ignored) {
                    // event sinks must not mask the run error
                }
            }
            throw error;
        } finally {
            AgentTasks.close(executor);
        }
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
        if (options.tools == null) {
            return List.of();
        }
        List<ToolSpec> specs = options.tools.specs();
        if (governedTools != null) {
            List<ToolSpec> out = new ArrayList<>();
            for (ToolSpec spec : specs) {
                if (governedTools.contains(spec.name())) {
                    out.add(spec);
                }
            }
            return out;
        }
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

    private record ToolBatch(List<Message> messages, List<ToolCall> calls) {
    }

    private record ToolOutcome(Message message, ToolCall call) {
    }

    private ToolBatch invokeTools(
            List<ToolCall> calls, String runId, String sessionId,
            ExecutorService executor) throws Exception {
        if (options.maxParallelTools <= 1 || calls.size() <= 1) {
            List<Message> out = new ArrayList<>();
            List<ToolCall> effective = new ArrayList<>();
            for (ToolCall call : calls) {
                ToolOutcome item = invokeTool(call, runId, sessionId, executor);
                out.add(item.message());
                effective.add(item.call());
            }
            return new ToolBatch(out, effective);
        }
        List<PreparedTool> prepared = new ArrayList<>();
        for (ToolCall call : calls) {
            prepared.add(prepareTool(call, runId, sessionId));
        }
        List<Message> messages = AgentTasks.parallel(prepared,
                options.maxParallelTools, executor, options.cancellation,
                this::executePrepared, this::finishTool);
        List<ToolCall> effective = new ArrayList<>();
        for (PreparedTool item : prepared) {
            effective.add(item.active);
        }
        return new ToolBatch(messages, effective);
    }

    private ToolOutcome invokeTool(
            ToolCall call, String runId, String sessionId,
            ExecutorService executor) throws Exception {
        PreparedTool prepared = prepareTool(call, runId, sessionId);
        return AgentTasks.single(prepared, executor, options.cancellation,
                this::executePrepared,
                (item, result) -> new ToolOutcome(
                        finishTool(item, result), item.active));
    }

    private PreparedTool prepareTool(
            ToolCall call, String runId, String sessionId) throws Exception {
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
                    toolCall.result, toolCall.error);
        }
        if (!toolAllowed(active.name())) {
            throw new IllegalArgumentException(
                    "agent: tool " + active.name() + " is not allowed");
        }
        InterruptOutcome interrupt = applyInterrupt(toolCall, runId, sessionId);
        active = toolCall.call;
        if (interrupt.skip()) {
            return new PreparedTool(
                    toolCall, active, active, null, true, interrupt.value(), null);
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
        Tool tool = options.tools.get(execution.name());
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("name", execution.name());
        data.put("arguments", copyArguments(execution.arguments()));
        emit(new Event("tool.call", sessionId, runId, data, null));
        return new PreparedTool(
                toolCall, active, execution, tool, false, null, null);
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
        Interrupt interrupt = new Interrupt(runId, sessionId, call);
        if (options.onInterruptDecision != null) {
            InterruptDecision decision = options.onInterruptDecision.decide(interrupt);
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
                            call.id(), call.name(),
                            copyArguments(decision.arguments));
                    return new InterruptOutcome(false, null);
                case InterruptAction.REJECT:
                    throw PraxoException.approvalDenied(
                            "agent: tool call denied by approval: "
                                    + call.name() + ": " + decision.reason);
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
                    "agent: tool call denied by approval: " + call.name());
        }
        return new InterruptOutcome(false, null);
    }

    private ToolResult executePrepared(PreparedTool prepared) {
        if (prepared.skip) {
            return new ToolResult(prepared.value, prepared.error);
        }
        try {
            return new ToolResult(prepared.tool.invoke(
                    copyArguments(prepared.execution.arguments())), null);
        } catch (Exception caught) {
            return new ToolResult(null, caught);
        }
    }

    private Message finishTool(PreparedTool prepared, ToolResult result)
            throws Exception {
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
        Decision decision = options.policy.authorize(action);
        if (!decision.allowed()) {
            throw new PraxoException(
                    "AGENT_POLICY_DENIED",
                    "agent: " + action.kind() + " denied: "
                            + (decision.reason() == null ? "" : decision.reason()));
        }
    }

    private void throwIfCancelled() {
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
}
