module praxo.candidate;

public import praxo.candidate.errors : CandidateError, boundaryCall, classify,
    EFFECT_COMMITTED, EFFECT_NO_EFFECT, EFFECT_UNKNOWN;
public import praxo.candidate.execution : BeforeToolHandler, Cancellation,
    ExecutionOutcome, Metrics, RunEndpoint, ToolCallState, ToolResultObserver;

import std.algorithm : canFind;
import std.conv : to;
import praxo.agent : Model, Registry, StreamingModel, Tool;
import praxo.errors : ApprovalDeniedError, InterruptDecisionInvalidError,
    InterruptUnhandledError, PraxoError;
import praxo.hitl : INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT,
    INTERRUPT_RESPOND, Interrupt, InterruptApproval, InterruptDecision,
    InterruptHandler;
import praxo.json : JSONType, JSONValue, equals, stringify;
import praxo.middleware : ModelHandler, ModelMiddleware;
import praxo.models : Action, Decision, Event, Message, Request, Response,
    RunResult, Session, SYSTEM, TOOL, ToolCall, ToolSpec, Usage, USER;
import praxo.runtime : CompactResult, ContextBudget, EventSink, compact;

enum string CANDIDATE_VERSION = "0.11.0";
enum string TARGET_SPEC_VERSION = "0.3.0";

class Options {
    Model model;
    Registry tools;
    EventSink events;
    Decision delegate(Action) policy;
    string systemPrompt = "";
    ContextBudget* context;
    long maxSteps = 8;
    long maxTokens = 0;
    string[] interruptOn;
    InterruptHandler onInterruptDecision;
    InterruptApproval onInterrupt;
    BeforeToolHandler[] beforeToolMiddleware;
    ModelMiddleware[] modelMiddleware;
    ToolResultObserver onToolResult;
    RunEndpoint onRunError;
    RunEndpoint onCleanup;
    Cancellation cancellation;
    Metrics metrics;
    void delegate(string) onDelta;
    bool requirePolicy = false;
    bool requireToolScope = false;
    bool allowNoPolicy = false;
    bool allowAllTools = false;
    bool toolScopeProvided = false;
    string[] toolScope;

    this(Model model) {
        this.model = model;
    }

    Options allRegisteredTools() {
        toolScopeProvided = true;
        toolScope = registryNames(tools);
        return this;
    }
}

private class RegistrySnapshot {
    private Tool[string] bound;
    private ToolSpec[] snapshot;

    this(Tool[string] bound, ToolSpec[] snapshot) {
        this.bound = bound;
        this.snapshot = snapshot;
    }

    Tool get(string name) {
        if (name !in bound) throw new PraxoError("TOOL_NOT_FOUND",
            "tool not found: " ~ name);
        return bound[name];
    }

    ToolSpec[] specs() {
        return snapshot.dup;
    }

    bool has(string name) {
        return (name in bound) !is null;
    }
}

private string[] registryNames(Registry registry) {
    if (registry is null) return [];
    string[] names;
    foreach (spec; registry.specs()) names ~= spec.name;
    return names;
}

private RegistrySnapshot snapshotRegistry(Registry registry, string[] names) {
    Tool[string] bound;
    ToolSpec[] specs;
    if (registry !is null) {
        foreach (spec; registry.specs()) {
            if (names.canFind(spec.name)) {
                bound[spec.name] = registry.get(spec.name);
                specs ~= spec;
            }
        }
    }
    return new RegistrySnapshot(bound, specs);
}

private class Effective {
    Model model;
    RegistrySnapshot tools;
    EventSink events;
    Decision delegate(Action) policy;
    string systemPrompt;
    ContextBudget* context;
    long maxSteps;
    long maxTokens;
    string[] interruptOn;
    InterruptHandler onInterruptDecision;
    InterruptApproval onInterrupt;
    BeforeToolHandler[] beforeToolMiddleware;
    ModelMiddleware[] modelMiddleware;
    ToolResultObserver onToolResult;
    RunEndpoint onRunError;
    RunEndpoint onCleanup;
    Cancellation cancellation;
    Metrics metrics;
    void delegate(string) onDelta;
    string[] allowedNames;
}

private struct InterruptOutcome {
    bool skip;
    bool edited;
    string response;
}

class Runner {
    private Options options;
    private ExecutionOutcome outcome;
    private Decision delegate(Action) frozenPolicy;
    private bool frozenScopeProvided;
    private string[] frozenScope;
    private bool frozenAllTools;

    this(Options options) {
        this.options = options;
        if (options !is null) {
            this.frozenPolicy = options.policy;
            this.frozenScopeProvided = options.toolScopeProvided;
            if (options.toolScopeProvided) {
                this.frozenScope = options.toolScope.dup;
            }
            this.frozenAllTools = options.allowAllTools;
        }
    }

    ExecutionOutcome lastOutcome() {
        return outcome;
    }

    RunResult run(Session session, string prompt) {
        outcome = ExecutionOutcome("unknown", "", EFFECT_UNKNOWN);
        try {
            auto effective = snapshot();
            auto result = execute(effective, session, prompt);
            outcome = ExecutionOutcome("completed", "", EFFECT_COMMITTED);
            return result;
        } catch (Exception error) {
            auto classified = classify(error, "run.execute");
            outcome = ExecutionOutcome("failed", classified.code,
                classified.effectCertainty);
            if (classified is error) throw error;
            throw classified;
        }
    }

    private Effective snapshot() {
        if (options.model is null) {
            throw new CandidateError("AGENT_MODEL_REQUIRED", "configuration",
                "run.validate", "model required");
        }
        auto policy = frozenPolicy;
        if (policy is null && options.policy !is null) policy = options.policy;
        if (policy is null && (!options.allowNoPolicy || options.requirePolicy)) {
            throw new CandidateError("AGENT_POLICY_REQUIRED", "configuration",
                "run.validate", "policy required");
        }
        if (options.toolScopeProvided) {
            foreach (name; options.toolScope) {
                if (name is null || name.length == 0) {
                    throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
                        "run.validate", "scope must contain tool names");
                }
            }
        }
        bool scopeProvided = frozenScopeProvided || options.toolScopeProvided;
        bool allowAll = frozenAllTools && options.allowAllTools;
        if (!scopeProvided && (!allowAll || options.requireToolScope)) {
            throw new CandidateError("AGENT_TOOL_SCOPE_REQUIRED", "configuration",
                "run.validate", "scope required");
        }
        if (allowAll && scopeProvided) {
            throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
                "run.validate", "scope conflicts with all-tools opt-out");
        }

        string[] allowedNames;
        if (frozenScopeProvided) {
            if (options.toolScopeProvided) {
                foreach (name; options.toolScope) {
                    if (frozenScope.canFind(name) && !allowedNames.canFind(name)) {
                        allowedNames ~= name;
                    }
                }
            } else {
                allowedNames = frozenScope.dup;
            }
        } else if (options.toolScopeProvided) {
            allowedNames = options.toolScope.dup;
        } else {
            allowedNames = registryNames(options.tools);
        }

        auto effective = new Effective();
        effective.model = options.model;
        effective.tools = snapshotRegistry(options.tools, allowedNames);
        effective.events = options.events;
        effective.policy = policy;
        effective.systemPrompt = options.systemPrompt;
        effective.maxSteps = options.maxSteps;
        effective.maxTokens = options.maxTokens;
        effective.interruptOn = options.interruptOn.dup;
        effective.allowedNames = allowedNames;
        effective.modelMiddleware = options.modelMiddleware.dup;
        effective.onToolResult = options.onToolResult;
        effective.cancellation = options.cancellation;
        effective.metrics = options.metrics;

        auto cleanup = options.onCleanup;
        if (cleanup !is null) {
            effective.onCleanup = delegate void(string runId, Throwable error) {
                boundaryCall("run.cleanup", () { cleanup(runId, error); });
            };
        }

        auto errorHook = options.onRunError;
        if (errorHook !is null) {
            effective.onRunError = delegate void(string runId, Throwable error) {
                boundaryCall("hook.invoke", () { errorHook(runId, error); });
            };
        }

        if (options.context !is null) {
            effective.context = new ContextBudget;
            *effective.context = *options.context;
        }

        auto delta = options.onDelta;
        if (delta !is null) {
            effective.onDelta = delegate void(string value) {
                boundaryCall("stream.deliver", () { delta(value); });
            };
        }

        auto decision = options.onInterruptDecision;
        if (decision !is null) {
            effective.onInterruptDecision = delegate InterruptDecision(Interrupt value) {
                return boundaryCall("hook.invoke", () => decision(value));
            };
        }

        auto approval = options.onInterrupt;
        if (approval !is null) {
            effective.onInterrupt = delegate bool(Interrupt value) {
                return boundaryCall("hook.invoke", () => approval(value));
            };
        }

        if (options.beforeToolMiddleware.length > 0) {
            BeforeToolHandler[] middleware;
            foreach (handler; options.beforeToolMiddleware) {
                auto bound = handler;
                middleware ~= delegate void(ToolCallState state, string runId,
                    string sessionId) {
                    boundaryCall("middleware.invoke", () {
                        bound(state, runId, sessionId);
                    });
                };
            }
            effective.beforeToolMiddleware = middleware;
        }

        return effective;
    }

    private RunResult execute(Effective o, Session session, string prompt) {
        auto maxSteps = o.maxSteps > 0 ? o.maxSteps : 8;
        static long runSequence = 0;
        auto runId = "run-" ~ to!string(++runSequence);
        Message[] messages = session.messages.dup;
        if (o.systemPrompt.length > 0) {
            messages = Message.text(SYSTEM, o.systemPrompt) ~ messages;
        }
        messages ~= Message.text(USER, prompt);
        Usage usage;
        bool committed = false;
        try {
            emit(o, "run.started", session.id, runId);
            for (long step = 1; step <= maxSteps; step++) {
                checkCancelled(o);
                authorize(o, Action("model.generate", session.id));
                if (o.context !is null) {
                    auto compressed = boundaryCall("context.prepare", () {
                        return compact(*o.context, messages);
                    });
                    if (!compressed.ok) {
                        throw new PraxoError("AGENT_CONTEXT_BUDGET", "context budget");
                    }
                    messages = compressed.messages;
                }
                auto request = Request(messages, advertisedTools(o));
                auto response = callModel(o, request);
                checkCancelled(o);
                usage = usage.plus(response.usage);
                if (o.maxTokens > 0
                        && usage.inputTokens + usage.outputTokens > o.maxTokens) {
                    throw new PraxoError("AGENT_MAX_TOKENS", "token budget");
                }
                if (response.message.toolCalls.length == 0) {
                    checkCancelled(o);
                    committed = true;
                    emit(o, "run.completed", session.id, runId);
                    return RunResult(runId,
                        response.message.content is null ? "" : response.message.content,
                        step, usage);
                }
                auto batch = invokeBatch(o, response.message.toolCalls, runId, session.id);
                auto history = response.message;
                history.toolCalls = batch.effective;
                messages ~= history;
                messages ~= batch.results;
                if (batch.primary !is null) throw batch.primary;
            }
            throw new PraxoError("AGENT_MAX_STEPS", "maximum steps");
        } catch (Exception error) {
            auto classified = classify(error, "run.execute");
            if (o.metrics !is null) o.metrics.record(classified);
            if (o.onCleanup !is null) {
                try {
                    o.onCleanup(runId, classified);
                } catch (Exception) {
                }
            }
            if (!committed) {
                try {
                    emitFailure(o, session.id, runId, classified.projection());
                } catch (Exception) {
                }
            }
            if (o.onRunError !is null) {
                try {
                    o.onRunError(runId, classified);
                } catch (Exception) {
                }
            }
            throw classified;
        }
    }

    private Response callModel(Effective o, Request request) {
        ModelHandler handler;
        if (o.onDelta is null) {
            handler = delegate Response(Request value) {
                return o.model.generate(value);
            };
        } else {
            handler = delegate Response(Request value) {
                auto streaming = cast(StreamingModel) o.model;
                if (streaming is null) {
                    throw new PraxoError("MODEL_OPERATION_UNSUPPORTED",
                        "candidate: streaming unsupported");
                }
                return streaming.generateStream(value, o.onDelta);
            };
        }
        foreach_reverse (middleware; o.modelMiddleware) {
            handler = middleware(handler);
        }
        if (o.onDelta is null) {
            return boundaryCall("model.generate", () => handler(request));
        }
        return boundaryCall("model.stream", () => handler(request));
    }

    private void checkCancelled(Effective o) {
        if (o.cancellation !is null && o.cancellation.isCancelled()) {
            throw new PraxoError("AGENT_CANCELLED", "candidate: run cancelled");
        }
    }

    private struct Invocation {
        JSONValue value;
        Message message;
    }

    private struct BatchOutcome {
        ToolCall[] effective;
        Message[] results;
        Exception primary;
    }

    private BatchOutcome invokeBatch(Effective o, ToolCall[] calls, string runId,
        string sessionId) {
        BatchOutcome batch;
        foreach (call; calls) {
            auto state = new ToolCallState();
            state.call = cloneToolCall(call);
            JSONValue value;
            Message result;
            Exception failure;
            try {
                auto invocation = invokeOne(o, state, runId, sessionId);
                value = invocation.value;
                result = invocation.message;
            } catch (Exception error) {
                failure = error;
            }
            batch.effective ~= state.call;
            if (failure is null) {
                batch.results ~= result;
            } else if (batch.primary is null) {
                batch.primary = failure;
            }
            if (o.onToolResult !is null) {
                try {
                    o.onToolResult(state.call, value, failure, runId, sessionId);
                } catch (Exception) {
                }
            }
        }
        return batch;
    }

    private Invocation invokeOne(Effective o, ToolCallState state, string runId,
        string sessionId) {
        Invocation invocation;
        auto originalName = state.call.name;
        auto originalArguments = copyJson(state.call.arguments);
        if (!o.allowedNames.canFind(state.call.name)) {
            throw new PraxoError("AGENT_TOOL_NOT_ALLOWED", "tool not allowed");
        }
        authorize(o, Action("tool.invoke", sessionId, state.call.name,
            copyJson(state.call.arguments)));
        foreach (handler; o.beforeToolMiddleware) {
            handler(state, runId, sessionId);
        }
        InterruptOutcome outcome;
        if (!state.skip) {
            outcome = applyInterrupt(o, state.call, runId, sessionId);
        }
        if (state.skip || outcome.skip) {
            auto response = outcome.skip ? outcome.response : state.result;
            invocation.value = JSONValue(response);
            invocation.message = Message.tool(stringify(JSONValue(response)),
                state.call.id);
            return invocation;
        }
        if (!o.allowedNames.canFind(state.call.name)) {
            throw new PraxoError("AGENT_TOOL_NOT_ALLOWED", "tool not allowed");
        }
        if (outcome.edited || state.call.name != originalName
                || !equals(state.call.arguments, originalArguments)) {
            authorize(o, Action("tool.invoke", sessionId, state.call.name,
                state.call.arguments));
        }
        auto tool = boundaryCall("tool.resolve", () => o.tools.get(state.call.name));
        JSONValue[string] data;
        data["name"] = JSONValue(state.call.name);
        data["arguments"] = copyJson(state.call.arguments);
        emit(o, "tool.call", sessionId, runId, JSONValue(data));
        auto value = boundaryCall("tool.invoke", () => tool.invoke(state.call.arguments));
        invocation.value = value;
        invocation.message = boundaryCall("tool.result", () {
            return Message.tool(stringify(value), state.call.id);
        });
        return invocation;
    }

    private InterruptOutcome applyInterrupt(Effective o, ref ToolCall call,
        string runId, string sessionId) {
        try {
            return applyInterruptInner(o, call, runId, sessionId);
        } catch (Exception error) {
            auto classified = classify(error, "approval.decide");
            if (classified is error) throw error;
            throw classified;
        }
    }

    private InterruptOutcome applyInterruptInner(Effective o, ref ToolCall call,
        string runId, string sessionId) {
        InterruptOutcome outcome;
        if (!o.interruptOn.canFind(call.name)) return outcome;
        if (o.onInterruptDecision is null && o.onInterrupt is null) {
            throw new InterruptUnhandledError(
                "candidate: approval handler not configured: " ~ call.name);
        }
        JSONValue[string] data;
        data["name"] = JSONValue(call.name);
        data["arguments"] = copyJson(call.arguments);
        emit(o, "tool.interrupt", sessionId, runId, JSONValue(data));
        auto interrupt = Interrupt(runId, sessionId, call);
        if (o.onInterruptDecision !is null) {
            auto decision = o.onInterruptDecision(interrupt);
            if (decision.action == INTERRUPT_APPROVE) return outcome;
            if (decision.action == INTERRUPT_EDIT) {
                if (decision.arguments.type == JSONType.null_) {
                    throw new InterruptDecisionInvalidError(
                        "candidate: edit requires arguments");
                }
                call.arguments = decision.arguments;
                outcome.edited = true;
                return outcome;
            }
            if (decision.action == INTERRUPT_REJECT) {
                throw new ApprovalDeniedError(
                    "candidate: tool call denied by approval: " ~ call.name ~ ": "
                    ~ decision.reason);
            }
            if (decision.action == INTERRUPT_RESPOND) {
                outcome.skip = true;
                outcome.response = decision.response;
                return outcome;
            }
            throw new InterruptDecisionInvalidError(
                "candidate: invalid interrupt decision: " ~ decision.action);
        }
        if (!o.onInterrupt(interrupt)) {
            throw new ApprovalDeniedError(
                "candidate: tool call denied by approval: " ~ call.name);
        }
        return outcome;
    }

    private void authorize(Effective o, Action action) {
        if (o.policy is null) return;
        auto decision = boundaryCall("policy.authorize", () => o.policy(action));
        if (!decision.allowed) {
            throw new PraxoError("AGENT_POLICY_DENIED", "policy denied the action");
        }
    }

    private ToolSpec[] advertisedTools(Effective o) {
        return o.tools.specs();
    }

    private void emit(Effective o, string type, string sessionId, string runId,
        JSONValue data = JSONValue.init) {
        if (o.events is null) return;
        auto event = Event(type, sessionId, runId, data);
        try {
            o.events.emit(event);
        } catch (Exception error) {
            auto classified = classify(error, "sink.emit");
            if (classified is error) throw error;
            throw classified;
        }
    }

    private void emitFailure(Effective o, string sessionId, string runId,
        JSONValue projection) {
        emit(o, "run.failed", sessionId, runId, projection);
    }
}

private ToolCall cloneToolCall(ToolCall call) {
    return ToolCall(call.id, call.name, copyJson(call.arguments));
}

private JSONValue copyJson(JSONValue value) {
    switch (value.type) {
        case JSONType.null_:
            return JSONValue(null);
        case JSONType.string:
            return JSONValue(value.str);
        case JSONType.integer:
            return JSONValue(value.integer);
        case JSONType.uinteger:
            return JSONValue(value.uinteger);
        case JSONType.float_:
            return JSONValue(value.floating);
        case JSONType.true_:
            return JSONValue(true);
        case JSONType.false_:
            return JSONValue(false);
        case JSONType.array:
            JSONValue[] items;
            foreach (item; value.array) items ~= copyJson(item);
            return JSONValue(items);
        case JSONType.object:
            JSONValue[string] result;
            foreach (key, item; value.object) result[key] = copyJson(item);
            return JSONValue(result);
        default:
            return JSONValue(null);
    }
}
