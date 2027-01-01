module praxo.agent;

import core.atomic : atomicOp;
import std.algorithm : canFind, sort;
import std.array : array, join;
import std.conv : to;
import std.datetime : Clock, UTC;
import praxo.errors : ApprovalDeniedError, InterruptDecisionInvalidError,
    InterruptUnhandledError, PraxoError;
import praxo.hitl : INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT,
    INTERRUPT_RESPOND, Interrupt, InterruptApproval, InterruptHandler;
import praxo.json;
import praxo.lifecycle;
import praxo.models;
import praxo.runtime;

interface Model {
    Response generate(Request request);
}

interface StreamingModel : Model {
    Response generateStream(Request request, void delegate(string) onDelta);
}

interface Tool {
    string getName();
    string getDescription();
    JSONValue invoke(JSONValue arguments);
}

interface SpecProvider {
    ToolSpec getSpec();
}

class FuncTool : Tool, SpecProvider {
    private string name;
    private string description;
    private JSONValue delegate(JSONValue) fn;
    private JSONValue parameters;
    private string risk;

    this(string name, string description, JSONValue delegate(JSONValue) fn,
         JSONValue parameters = JSONValue.init, string risk = null) {
        this.name = name;
        this.description = description;
        this.fn = fn;
        this.parameters = parameters;
        this.risk = risk;
    }

    string getName() { return name; }
    string getDescription() { return description; }
    JSONValue invoke(JSONValue arguments) { return fn(arguments); }
    ToolSpec getSpec() {
        return ToolSpec(name, description, parameters, risk);
    }
}

class Registry {
    private Tool[string] tools;

    void register(Tool tool) {
        tools[tool.getName()] = tool;
    }

    Tool get(string name) {
        if (name !in tools) throw new PraxoError("TOOL_NOT_FOUND", "tool not found: " ~ name);
        return tools[name];
    }

    ToolSpec[] specs() {
        ToolSpec[] result;
        foreach (name, tool; tools) {
            if (auto provider = cast(SpecProvider) tool) {
                result ~= provider.getSpec();
            } else {
                result ~= ToolSpec(tool.getName(), tool.getDescription());
            }
        }
        result.sort!((a, b) => a.name < b.name);
        return result;
    }
}

class StaticModel : Model {
    private string content;

    this(string content) {
        this.content = content;
    }

    Response generate(Request request) {
        return Response(Message.assistant(content), Usage());
    }
}

alias BeforeToolHandler = void delegate(ToolCall call, string runId, string sessionId);

class ExecutionCorrelation {
    immutable string runId;
    immutable string rootRunId;
    immutable string parentRunId;
    immutable string sessionId;

    private this(string runId, string rootRunId, string parentRunId,
            string sessionId) {
        this.runId = runId;
        this.rootRunId = rootRunId;
        this.parentRunId = parentRunId;
        this.sessionId = sessionId;
    }
}

private ExecutionCorrelation currentCorrelationValue;
private shared long runSequence;

package struct CorrelationScope {
    private ExecutionCorrelation previous;
    private bool entered;

    void close() {
        if (!entered) return;
        currentCorrelationValue = previous;
        entered = false;
    }
}

package CorrelationScope enterCorrelation(string runId, string sessionId) {
    auto parent = currentCorrelationValue;
    auto rootRunId = runId;
    auto parentRunId = "";
    if (parent !is null && parent.runId.length > 0) {
        rootRunId = parent.rootRunId.length > 0 ? parent.rootRunId : parent.runId;
        parentRunId = parent.runId;
    }
    currentCorrelationValue = new ExecutionCorrelation(runId, rootRunId,
        parentRunId, sessionId);
    return CorrelationScope(parent, true);
}

ExecutionCorrelation currentCorrelation() {
    return currentCorrelationValue;
}

class AgentOptions {
    Model model;
    Registry tools;
    EventSink events;
    Decision delegate(Action) policy;
    string systemPrompt = "";
    ContextBudget* context;
    long maxSteps = 8;
    long maxTokens = 0;
    string[] allowedTools;
    string[] interruptOn;
    InterruptHandler onInterruptDecision;
    InterruptApproval onInterrupt;
    BeforeToolHandler[] beforeToolMiddleware;
    void delegate(string) onDelta;
    void delegate(StreamPart) onStream;
    LifecycleObserver lifecycle;
    bool requirePolicy = false;
    bool requireToolScope = false;

    this(Model model) {
        this.model = model;
    }
}

private struct InterruptOutcome {
    bool skip;
    bool edited;
    string response;
}

class Agent {
    private AgentOptions options;

    this(AgentOptions options) {
        if (options.requirePolicy && options.policy is null) {
            throw new PraxoError("AGENT_INVALID_OPTIONS",
                "agent: require policy: policy is required");
        }
        if (options.requireToolScope && options.allowedTools.length == 0) {
            throw new PraxoError("AGENT_INVALID_OPTIONS",
                "agent: require tool scope: allowedTools must not be empty");
        }
        this.options = options;
    }

    RunResult run(Session session, string prompt) {
        auto maxSteps = options.maxSteps > 0 ? options.maxSteps : 8;
        auto runId = "run-" ~ to!string(atomicOp!"+="(runSequence, 1));
        auto correlationScope = enterCorrelation(runId, session.id);
        scope(exit) correlationScope.close();
        auto correlation = currentCorrelation();
        auto lifecycleScope = new LifecycleScope(runId,
            correlation is null ? runId : correlation.rootRunId,
            correlation is null ? "" : correlation.parentRunId, session.id);
        Throwable runFailure;
        bool lifecycleStarted = false;
        scope(exit) {
            if (lifecycleStarted) {
                observeLifecycleEvent(options.lifecycle, lifecycleScope,
                    LifecycleIds.init, LIFECYCLE_RUN, LIFECYCLE_END, runFailure,
                    false);
            }
        }
        Message[] messages = session.messages.dup;
        if (options.systemPrompt.length > 0) {
            messages = Message.text(SYSTEM, options.systemPrompt) ~ messages;
        }
        messages ~= Message.text(USER, prompt);
        Usage usage;
        try {
            lifecycleStarted = true;
            observeLifecycleEvent(options.lifecycle, lifecycleScope,
                LifecycleIds.init, LIFECYCLE_RUN, LIFECYCLE_START, null, false);
            JSONValue[string] valuesData;
            valuesData["prompt"] = JSONValue(prompt);
            valuesData["messages"] = JSONValue(cast(long) messages.length);
            emitStream(runId, session.id, "values", 0, JSONValue(valuesData));
            emit("run.started", session.id, runId);
            for (long step = 1; step <= maxSteps; step++) {
                auto modelActionId = runId ~ ":model:" ~ step.to!string;
                auto modelIds = LifecycleIds(modelActionId, "");
                observeLifecycleEvent(options.lifecycle, lifecycleScope,
                    modelIds, LIFECYCLE_MODEL_ACTION, LIFECYCLE_START, null,
                    false);
                Response response;
                try {
                    authorize(Action("model.generate", session.id),
                        lifecycleScope, modelIds);
                    if (options.context !is null) {
                        auto result = compact(*options.context, messages);
                        if (!result.ok) throw new PraxoError("AGENT_CONTEXT_BUDGET", "context budget");
                        messages = result.messages;
                    }
                    auto request = Request(messages, advertisedTools());
                    auto attemptIds = LifecycleIds(modelActionId,
                        modelActionId ~ ":model:" ~
                        lifecycleScope.nextAttempt().to!string);
                    observeLifecycleEvent(options.lifecycle, lifecycleScope,
                        attemptIds, LIFECYCLE_MODEL_ATTEMPT, LIFECYCLE_START,
                        null, false);
                    try {
                        if (options.onDelta is null) {
                            response = options.model.generate(request);
                        } else {
                            auto streaming = cast(StreamingModel) options.model;
                            if (streaming is null) {
                                throw new PraxoError("AGENT_STREAM",
                                    "agent: model does not support streaming");
                            }
                            response = streaming.generateStream(request, options.onDelta);
                        }
                    } catch (Exception error) {
                        observeLifecycleEvent(options.lifecycle, lifecycleScope,
                            attemptIds, LIFECYCLE_MODEL_ATTEMPT, LIFECYCLE_END,
                            error, false);
                        throw error;
                    }
                    observeLifecycleEvent(options.lifecycle, lifecycleScope,
                        attemptIds, LIFECYCLE_MODEL_ATTEMPT, LIFECYCLE_END, null,
                        false);
                } catch (Exception error) {
                    observeLifecycleEvent(options.lifecycle, lifecycleScope,
                        modelIds, LIFECYCLE_MODEL_ACTION, LIFECYCLE_END, error,
                        false);
                    throw error;
                }
                observeLifecycleEvent(options.lifecycle, lifecycleScope,
                    modelIds, LIFECYCLE_MODEL_ACTION, LIFECYCLE_END, null, false);
                emitStream(runId, session.id, "messages", step, messageWire(response.message));
                usage = usage.plus(response.usage);
                if (options.maxTokens > 0 && usage.inputTokens + usage.outputTokens > options.maxTokens) {
                    throw new PraxoError("AGENT_MAX_TOKENS", "token budget");
                }
                messages ~= response.message;
                if (response.message.toolCalls.length == 0) {
                    auto result = RunResult(runId,
                        response.message.content is null ? "" : response.message.content,
                        step, usage);
                    emitStream(runId, session.id, "checkpoint", step,
                        runResultWire(result));
                    emit("run.completed", session.id, runId);
                    return result;
                }
                foreach (index, call; response.message.toolCalls) {
                    auto toolActionId = runId ~ ":tool:" ~ step.to!string ~ ":"
                        ~ index.to!string;
                    auto toolIds = LifecycleIds(toolActionId, "");
                    string effectiveName;
                    auto toolMessage = invokeTool(call, runId, session.id, step,
                        effectiveName, lifecycleScope, toolIds);
                    messages ~= toolMessage;
                    JSONValue[string] updateData;
                    updateData["messages"] = JSONValue(cast(long) messages.length);
                    updateData["tool"] = JSONValue(effectiveName);
                    emitStream(runId, session.id, "updates", step,
                        JSONValue(updateData));
                }
            }
            throw new PraxoError("AGENT_MAX_STEPS", "maximum steps");
        } catch (Exception error) {
            runFailure = error;
            try {
                emit("run.failed", session.id, runId);
            } catch (Exception) {
                // event sinks must not mask the run error
            }
            throw error;
        }
    }

    private void emitStream(string runId, string sessionId, string kind,
        long step, JSONValue data) {
        if (options.onStream is null) return;
        StreamPart part;
        part.runId = runId;
        part.sessionId = sessionId;
        part.kind = kind;
        part.step = step;
        part.data = data;
        part.at = Clock.currTime(UTC()).toISOString();
        options.onStream(part);
    }

    private Message invokeTool(ToolCall call, string runId, string sessionId,
        long step, out string effectiveName, LifecycleScope lifecycleScope,
        LifecycleIds toolIds) {
        auto originalName = call.name;
        auto originalArguments = cloneJson(call.arguments);
        if (options.allowedTools.length > 0 && !options.allowedTools.canFind(originalName)) {
            throw new PraxoError("AGENT_TOOL_NOT_ALLOWED", "tool not allowed");
        }
        authorize(Action("tool.invoke", sessionId, originalName, originalArguments),
            lifecycleScope, toolIds);
        foreach (handler; options.beforeToolMiddleware) handler(call, runId, sessionId);
        auto active = call;
        auto outcome = applyInterrupt(active, runId, sessionId);
        effectiveName = active.name;
        if (outcome.skip) {
            JSONValue[string] endData;
            endData["status"] = JSONValue("end");
            endData["name"] = JSONValue(active.name);
            endData["result"] = JSONValue(outcome.response);
            emitStream(runId, sessionId, "tasks", step, JSONValue(endData));
            return Message.tool(stringify(JSONValue(outcome.response)), active.id);
        }
        if (options.allowedTools.length > 0 && !options.allowedTools.canFind(active.name)) {
            throw new PraxoError("AGENT_TOOL_NOT_ALLOWED", "tool not allowed");
        }
        if (outcome.edited || active.name != originalName
            || !equals(active.arguments, originalArguments)) {
            authorize(Action("tool.invoke", sessionId, active.name, active.arguments),
                lifecycleScope, toolIds);
        }
        if (options.tools is null) throw new PraxoError("TOOL_NOT_FOUND", "tool is not registered");
        auto tool = options.tools.get(active.name);
        JSONValue[string] data;
        data["name"] = JSONValue(active.name);
        data["arguments"] = cloneJson(active.arguments);
        emit("tool.call", sessionId, runId, JSONValue(data));
        JSONValue[string] startData;
        startData["status"] = JSONValue("start");
        startData["name"] = JSONValue(active.name);
        startData["arguments"] = cloneJson(active.arguments);
        emitStream(runId, sessionId, "tasks", step, JSONValue(startData));
        observeLifecycleEvent(options.lifecycle, lifecycleScope, toolIds,
            LIFECYCLE_TOOL_ACTION, LIFECYCLE_START, null, false);
        auto attemptIds = LifecycleIds(toolIds.actionId,
            toolIds.actionId ~ ":tool:" ~
            lifecycleScope.nextAttempt().to!string);
        observeLifecycleEvent(options.lifecycle, lifecycleScope, attemptIds,
            LIFECYCLE_TOOL_ATTEMPT, LIFECYCLE_START, null, false);
        JSONValue value;
        try {
            value = tool.invoke(active.arguments);
        } catch (Exception error) {
            observeLifecycleEvent(options.lifecycle, lifecycleScope, attemptIds,
                LIFECYCLE_TOOL_ATTEMPT, LIFECYCLE_END, error, false);
            observeLifecycleEvent(options.lifecycle, lifecycleScope, toolIds,
                LIFECYCLE_TOOL_ACTION, LIFECYCLE_END, error, false);
            JSONValue[string] endData;
            endData["status"] = JSONValue("end");
            endData["name"] = JSONValue(active.name);
            endData["result"] = JSONValue(null);
            endData["error"] = JSONValue(error.msg);
            emitStream(runId, sessionId, "tasks", step, JSONValue(endData));
            throw error;
        }
        observeLifecycleEvent(options.lifecycle, lifecycleScope, attemptIds,
            LIFECYCLE_TOOL_ATTEMPT, LIFECYCLE_END, null, false);
        observeLifecycleEvent(options.lifecycle, lifecycleScope, toolIds,
            LIFECYCLE_TOOL_ACTION, LIFECYCLE_END, null, false);
        JSONValue[string] endData;
        endData["status"] = JSONValue("end");
        endData["name"] = JSONValue(active.name);
        endData["result"] = cloneJson(value);
        emitStream(runId, sessionId, "tasks", step, JSONValue(endData));
        return Message.tool(stringify(value), active.id);
    }

    private InterruptOutcome applyInterrupt(ref ToolCall call, string runId, string sessionId) {
        InterruptOutcome outcome;
        if (!options.interruptOn.canFind(call.name)) return outcome;
        if (options.onInterruptDecision is null && options.onInterrupt is null) {
            throw new InterruptUnhandledError(
                "agent: approval handler not configured: " ~ call.name);
        }
        JSONValue[string] data;
        data["name"] = JSONValue(call.name);
        data["arguments"] = cloneJson(call.arguments);
        emit("tool.interrupt", sessionId, runId, JSONValue(data));
        auto snapshot = ToolCall(call.id, call.name, cloneJson(call.arguments));
        auto interruptCall = ToolCall(call.id, call.name, cloneJson(call.arguments));
        auto interrupt = Interrupt(runId, sessionId, interruptCall);
        if (options.onInterruptDecision !is null) {
            auto decision = options.onInterruptDecision(interrupt);
            ensureApprovalCallUnchanged(call, snapshot, interrupt.call, snapshot);
            if (decision.action == INTERRUPT_APPROVE) return outcome;
            if (decision.action == INTERRUPT_EDIT) {
                if (decision.arguments.type == JSONType.null_) {
                    throw new InterruptDecisionInvalidError("agent: edit requires arguments");
                }
                call.arguments = cloneJson(decision.arguments);
                outcome.edited = true;
                return outcome;
            }
            if (decision.action == INTERRUPT_REJECT) {
                throw new ApprovalDeniedError(
                    "agent: tool call denied by approval: " ~ snapshot.name ~ ": "
                    ~ decision.reason);
            }
            if (decision.action == INTERRUPT_RESPOND) {
                outcome.skip = true;
                outcome.response = decision.response;
                return outcome;
            }
            throw new InterruptDecisionInvalidError(
                "agent: invalid interrupt decision: " ~ decision.action);
        }
        auto approved = options.onInterrupt(interrupt);
        ensureApprovalCallUnchanged(call, snapshot, interrupt.call, snapshot);
        if (!approved) {
            throw new ApprovalDeniedError(
                "agent: tool call denied by approval: " ~ snapshot.name);
        }
        return outcome;
    }

    private static void ensureApprovalCallUnchanged(
        ToolCall call, ToolCall snapshot,
        ToolCall interruptCall, ToolCall interruptSnapshot) {
        auto same = call.id == snapshot.id && call.name == snapshot.name
            && equals(call.arguments, snapshot.arguments)
            && interruptCall.id == interruptSnapshot.id
            && interruptCall.name == interruptSnapshot.name
            && equals(interruptCall.arguments, interruptSnapshot.arguments);
        if (!same) {
            throw new ApprovalDeniedError(
                "agent: tool call denied by approval: " ~ snapshot.name
                ~ ": arguments changed after approval");
        }
    }

    private ToolSpec[] advertisedTools() {
        if (options.tools is null) return [];
        auto specs = options.tools.specs();
        if (options.allowedTools.length == 0) return specs;
        ToolSpec[] filtered;
        foreach (spec; specs) {
            if (options.allowedTools.canFind(spec.name)) filtered ~= spec;
        }
        return filtered;
    }

    private void authorize(Action action, LifecycleScope lifecycleScope,
        LifecycleIds ids) {
        if (options.policy is null) return;
        authorizeWithLifecycle(options.policy, action, options.lifecycle,
            lifecycleScope, ids);
    }

    private void emit(string type, string sessionId, string runId, JSONValue data = JSONValue.init) {
        if (options.events is null) return;
        options.events.emit(Event(type, sessionId, runId, data));
    }
}

RunResult runAgent(AgentOptions options, Session session, string prompt) {
    return new Agent(options).run(session, prompt);
}
