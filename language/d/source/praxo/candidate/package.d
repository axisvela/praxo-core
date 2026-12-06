module praxo.candidate;

public import praxo.candidate.errors : CandidateError, boundaryCall, classify;

import std.algorithm : canFind;
import std.conv : to;
import praxo.agent : BeforeToolHandler, Model, Registry, StreamingModel, Tool;
import praxo.errors : ApprovalDeniedError, InterruptDecisionInvalidError,
    InterruptUnhandledError, PraxoError;
import praxo.hitl : INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT,
    INTERRUPT_RESPOND, Interrupt, InterruptApproval, InterruptDecision,
    InterruptHandler;
import praxo.json : JSONType, JSONValue, equals, stringify;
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

    this(Options options) {
        this.options = options;
    }

    RunResult run(Session session, string prompt) {
        try {
            auto effective = snapshot();
            return execute(effective, session, prompt);
        } catch (Exception error) {
            auto classified = classify(error, "run.execute");
            if (classified is error) throw error;
            throw classified;
        }
    }

    private Effective snapshot() {
        if (options.model is null) {
            throw new CandidateError("AGENT_MODEL_REQUIRED", "configuration",
                "run.validate", "model required");
        }
        if (options.policy is null && (!options.allowNoPolicy || options.requirePolicy)) {
            throw new CandidateError("AGENT_POLICY_REQUIRED", "configuration",
                "run.validate", "policy required");
        }
        if (!options.toolScopeProvided && (!options.allowAllTools || options.requireToolScope)) {
            throw new CandidateError("AGENT_TOOL_SCOPE_REQUIRED", "configuration",
                "run.validate", "scope required");
        }
        if (options.allowAllTools && options.toolScopeProvided) {
            throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
                "run.validate", "scope conflicts with all-tools opt-out");
        }
        if (options.toolScopeProvided) {
            foreach (name; options.toolScope) {
                if (name is null || name.length == 0) {
                    throw new CandidateError("AGENT_INVALID_OPTIONS", "configuration",
                        "run.validate", "scope must contain tool names");
                }
            }
        }

        string[] allowedNames;
        if (options.toolScopeProvided) {
            allowedNames = options.toolScope.dup;
        } else {
            allowedNames = registryNames(options.tools);
        }

        auto effective = new Effective();
        effective.model = options.model;
        effective.tools = snapshotRegistry(options.tools, allowedNames);
        effective.events = options.events;
        effective.policy = options.policy;
        effective.systemPrompt = options.systemPrompt;
        effective.maxSteps = options.maxSteps;
        effective.maxTokens = options.maxTokens;
        effective.interruptOn = options.interruptOn.dup;
        effective.allowedNames = allowedNames;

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
                middleware ~= delegate void(ToolCall call, string runId, string sessionId) {
                    boundaryCall("middleware.invoke", () {
                        bound(call, runId, sessionId);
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
        bool completing = false;
        try {
            emit(o, "run.started", session.id, runId);
            for (long step = 1; step <= maxSteps; step++) {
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
                Response response;
                if (o.onDelta is null) {
                    response = boundaryCall("model.generate", () {
                        return o.model.generate(request);
                    });
                } else {
                    response = boundaryCall("model.stream", () {
                        auto streaming = cast(StreamingModel) o.model;
                        if (streaming is null) {
                            throw new PraxoError("MODEL_OPERATION_UNSUPPORTED",
                                "candidate: streaming unsupported");
                        }
                        return streaming.generateStream(request, o.onDelta);
                    });
                }
                usage = usage.plus(response.usage);
                if (o.maxTokens > 0
                        && usage.inputTokens + usage.outputTokens > o.maxTokens) {
                    throw new PraxoError("AGENT_MAX_TOKENS", "token budget");
                }
                messages ~= response.message;
                if (response.message.toolCalls.length == 0) {
                    completing = true;
                    emit(o, "run.completed", session.id, runId);
                    return RunResult(runId,
                        response.message.content is null ? "" : response.message.content,
                        step, usage);
                }
                foreach (call; response.message.toolCalls) {
                    messages ~= invokeTool(o, call, runId, session.id);
                }
            }
            throw new PraxoError("AGENT_MAX_STEPS", "maximum steps");
        } catch (Exception error) {
            auto classified = classify(error, "run.execute");
            if (!completing) {
                try {
                    emitFailure(o, session.id, runId, classified.projection());
                } catch (Exception) {
                }
            }
            throw classified;
        }
    }

    private Message invokeTool(Effective o, ToolCall call, string runId, string sessionId) {
        auto originalName = call.name;
        auto originalArguments = copyJson(call.arguments);
        if (!o.allowedNames.canFind(originalName)) {
            throw new PraxoError("AGENT_TOOL_NOT_ALLOWED", "tool not allowed");
        }
        authorize(o, Action("tool.invoke", sessionId, originalName, originalArguments));
        foreach (handler; o.beforeToolMiddleware) {
            handler(call, runId, sessionId);
        }
        auto active = call;
        auto outcome = applyInterrupt(o, active, runId, sessionId);
        if (outcome.skip) {
            return Message.tool(stringify(JSONValue(outcome.response)), active.id);
        }
        if (!o.allowedNames.canFind(active.name)) {
            throw new PraxoError("AGENT_TOOL_NOT_ALLOWED", "tool not allowed");
        }
        if (outcome.edited || active.name != originalName
                || !equals(active.arguments, originalArguments)) {
            authorize(o, Action("tool.invoke", sessionId, active.name, active.arguments));
        }
        auto tool = boundaryCall("tool.resolve", () => o.tools.get(active.name));
        JSONValue[string] data;
        data["name"] = JSONValue(active.name);
        data["arguments"] = copyJson(active.arguments);
        emit(o, "tool.call", sessionId, runId, JSONValue(data));
        auto value = boundaryCall("tool.invoke", () => tool.invoke(active.arguments));
        return boundaryCall("tool.result", () {
            return Message.tool(stringify(value), active.id);
        });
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
