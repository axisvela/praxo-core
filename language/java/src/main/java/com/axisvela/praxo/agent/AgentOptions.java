package com.axisvela.praxo.agent;

import com.axisvela.praxo.ExecutionLedger;
import com.axisvela.praxo.context.ContextBudget;
import com.axisvela.praxo.context.ContextCompactor;
import com.axisvela.praxo.context.Offloader;
import com.axisvela.praxo.event.Sink;
import com.axisvela.praxo.hitl.InterruptApproval;
import com.axisvela.praxo.hitl.InterruptHandler;
import com.axisvela.praxo.middleware.Middleware;
import com.axisvela.praxo.middleware.PiiRedactor;
import com.axisvela.praxo.middleware.StructuredOutput;
import com.axisvela.praxo.middleware.ToolSelector;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.ResponseFormat;
import com.axisvela.praxo.policy.Hook;
import com.axisvela.praxo.stream.StreamHandler;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.util.Json;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Consumer;

public final class AgentOptions {
    public Model model;
    public Registry tools;
    public Sink events;
    public Hook policy;
    public String systemPrompt = "";
    public List<String> memoryFiles = new ArrayList<>();
    public ContextBudget context;
    public ContextCompactor compactor;
    public Offloader offloader;
    public int offloadThresholdBytes;
    public List<Middleware> middleware = new ArrayList<>();
    public List<Middleware.ModelMiddleware> modelMiddleware = new ArrayList<>();
    public StructuredOutput structuredOutput;
    public List<String> allowedTools = new ArrayList<>();
    public ToolSelector toolSelector;
    public PiiRedactor piiRedactor;
    public int modelCallLimit;
    public int toolCallLimit;
    public Model fallbackModel;
    public String toolChoice;
    public ResponseFormat responseFormat;
    public int maxSteps = 8;
    public long maxTokens;
    public int maxParallelTools = 1;
    public Consumer<String> onDelta;
    public StreamHandler onStream;
    public CancellationToken cancellation;
    public List<String> interruptOn = new ArrayList<>();
    public InterruptHandler onInterruptDecision;
    public InterruptApproval onInterrupt;
    public boolean requirePolicy;
    public boolean requireToolScope;
    public ToolScope scope;
    public boolean allowNoPolicy;
    public boolean legacy;
    public long deadlineMillis;
    public ExecutionLedger.OutcomeLedger outcomeLedger;
    public LifecycleObserver lifecycle;

    public AgentOptions(Model model) {
        this.model = model;
    }

    AgentOptions(AgentOptions source) {
        model = source.model;
        tools = source.tools;
        events = source.events;
        policy = source.policy;
        systemPrompt = source.systemPrompt;
        memoryFiles = new ArrayList<>(source.memoryFiles);
        context = source.context;
        compactor = source.compactor;
        offloader = source.offloader;
        offloadThresholdBytes = source.offloadThresholdBytes;
        middleware = new ArrayList<>(source.middleware);
        modelMiddleware = new ArrayList<>(source.modelMiddleware);
        structuredOutput = source.structuredOutput;
        allowedTools = new ArrayList<>(source.allowedTools);
        toolSelector = source.toolSelector;
        piiRedactor = source.piiRedactor;
        modelCallLimit = source.modelCallLimit;
        toolCallLimit = source.toolCallLimit;
        fallbackModel = source.fallbackModel;
        toolChoice = source.toolChoice;
        responseFormat = source.responseFormat == null ? null : new ResponseFormat(
                source.responseFormat.name(), source.responseFormat.schema() == null
                        ? null : Json.asObject(copySchema(source.responseFormat.schema())));
        maxSteps = source.maxSteps;
        maxTokens = source.maxTokens;
        maxParallelTools = source.maxParallelTools;
        onDelta = source.onDelta;
        onStream = source.onStream;
        cancellation = source.cancellation;
        interruptOn = new ArrayList<>(source.interruptOn);
        onInterruptDecision = source.onInterruptDecision;
        onInterrupt = source.onInterrupt;
        requirePolicy = source.requirePolicy;
        requireToolScope = source.requireToolScope;
        scope = source.scope;
        allowNoPolicy = source.allowNoPolicy;
        legacy = source.legacy;
        deadlineMillis = source.deadlineMillis;
        outcomeLedger = source.outcomeLedger;
        lifecycle = source.lifecycle;
    }

    public static AgentOptions legacy(Model model) {
        AgentOptions options = new AgentOptions(model);
        options.legacy = true;
        return options;
    }

    private static Object copySchema(Object value) {
        if (value instanceof Map<?, ?> map) {
            Map<Object, Object> copy = new LinkedHashMap<>();
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                copy.put(entry.getKey(), copySchema(entry.getValue()));
            }
            return copy;
        }
        if (value instanceof List<?> list) {
            List<Object> copy = new ArrayList<>();
            for (Object item : list) {
                copy.add(copySchema(item));
            }
            return copy;
        }
        return value;
    }
}
