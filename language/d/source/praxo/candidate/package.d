module praxo.candidate;

public import praxo.candidate.errors : CandidateError, boundaryCall, classify,
    EFFECT_COMMITTED, EFFECT_NO_EFFECT, EFFECT_UNKNOWN;
public import praxo.candidate.execution : BeforeToolHandler, Cancellation,
    DeadlineScope, ExecutionOutcome, MemoryOutcomeLedger, Metrics, OutcomeLedger,
    OutcomeRecord, RunEndpoint, ToolCallState, ToolResultObserver,
    attachSecondary, currentDeadlineNanos, deadlineActive, deadlineExpired,
    deadlineOwned, enterDeadline, remainingMillis, secondaryErrors,
    validateOutcomeRecord;

import core.atomic : atomicOp;
import std.algorithm : canFind;
import std.conv : to;
import std.datetime : Clock, UTC;
import praxo.agent : Model, Registry, StreamingModel, Tool, enterCorrelation;
import praxo.candidate.snapshot;
import praxo.errors : ApprovalDeniedError, InterruptDecisionInvalidError,
    InterruptUnhandledError, PraxoError;
import praxo.hitl : INTERRUPT_APPROVE, INTERRUPT_EDIT, INTERRUPT_REJECT,
    INTERRUPT_RESPOND, Interrupt, InterruptApproval, InterruptDecision,
    InterruptHandler;
import praxo.json : JSONType, JSONValue, equals, stringify;
import praxo.middleware : ModelHandler, ModelMiddleware;
import praxo.models : Action, Decision, Event, Message, Request, Response,
    RunResult, Session, StreamPart, SYSTEM, TOOL, ToolCall, ToolSpec, Usage, USER,
    messageWire, runResultWire;
import praxo.runtime : CompactResult, ContextBudget, EventSink, compact;

enum string CANDIDATE_VERSION = "0.11.0";
enum string TARGET_SPEC_VERSION = "0.3.0";

private shared long runSequence;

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
    long deadlineMs = -1;
    OutcomeLedger outcomeLedger;
    void delegate(string) onDelta;
    void delegate(StreamPart) onStream;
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

class Runner {
    private Options options;
    private ExecutionOutcome outcome;
    private Decision delegate(Action) frozenPolicy;
    private bool frozenScopeProvided;
    private string[] frozenScope;
    private bool frozenAllTools;
    private RegistrySnapshot frozenTools;
    private string[] frozenToolNames;

    this(Options options) {
        this.options = options;
        this.frozenTools = snapshotRegistry(null, []);
        if (options !is null) {
            this.frozenPolicy = options.policy;
            this.frozenScopeProvided = options.toolScopeProvided;
            if (options.toolScopeProvided) {
                this.frozenScope = options.toolScope.dup;
            }
            this.frozenAllTools = options.allowAllTools;
            this.frozenToolNames = registryNames(options.tools);
            this.frozenTools = snapshotRegistry(options.tools, this.frozenToolNames);
        }
    }

    ExecutionOutcome lastOutcome() {
        return outcome;
    }

    RunResult run(Session session, string prompt) {
        if (options !is null && options.deadlineMs != -1 && options.deadlineMs <= 0) {
            throw newDeadlineError();
        }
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

    private CandidateError newDeadlineError(Throwable cause = null) {
        return new CandidateError("AGENT_DEADLINE_EXCEEDED", "lifecycle",
            "run.execute", "agent: execution deadline exceeded", cause);
    }

    private void checkDeadline() {
        if (deadlineExpired()) throw newDeadlineError();
    }

    private void recordOutcome(Effective o, string runId, string sessionId,
        string state, string reason) {
        if (o.outcomeLedger is null) return;
        OutcomeRecord record;
        record.runId = runId;
        record.sessionId = sessionId;
        record.state = state;
        record.reason = reason;
        record.effectCertainty = EFFECT_UNKNOWN;
        record.retryAuthorized = false;
        o.outcomeLedger.recordOutcome(record);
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
            allowedNames = frozenToolNames.dup;
        }

        auto effective = new Effective();
        effective.model = options.model;
        effective.tools = scopedRegistry(frozenTools, allowedNames);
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
        effective.deadlineMs = options.deadlineMs;
        effective.outcomeLedger = options.outcomeLedger;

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

        auto stream = options.onStream;
        if (stream !is null) {
            effective.onStream = delegate void(StreamPart part) {
                boundaryCall("stream.deliver", () { stream(part); });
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
        auto runId = "run-" ~ to!string(atomicOp!"+="(runSequence, 1));
        auto correlationScope = enterCorrelation(runId, session.id);
        scope(exit) correlationScope.close();
        Message[] messages = session.messages.dup;
        if (o.systemPrompt.length > 0) {
            messages = Message.text(SYSTEM, o.systemPrompt) ~ messages;
        }
        messages ~= Message.text(USER, prompt);
        Usage usage;
        bool committed = false;
        bool outcomeRecorded = false;
        DeadlineScope deadlineScope;
        if (o.deadlineMs > 0) deadlineScope = enterDeadline(o.deadlineMs);
        scope(exit) deadlineScope.close();
        try {
            JSONValue[string] valuesData;
            valuesData["prompt"] = JSONValue(prompt);
            valuesData["messages"] = JSONValue(cast(long) messages.length);
            emitStream(o, runId, session.id, "values", 0, JSONValue(valuesData));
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
                Response response;
                try {
                    checkDeadline();
                    response = callModel(o, request);
                } catch (Exception error) {
                    if (deadlineExpired()) throw newDeadlineError(error);
                    throw error;
                }
                checkDeadline();
                emitStream(o, runId, session.id, "messages", step,
                    messageWire(response.message));
                checkCancelled(o);
                usage = usage.plus(response.usage);
                if (o.maxTokens > 0
                        && usage.inputTokens + usage.outputTokens > o.maxTokens) {
                    throw new PraxoError("AGENT_MAX_TOKENS", "token budget");
                }
                if (response.message.toolCalls.length == 0) {
                    checkCancelled(o);
                    auto result = RunResult(runId,
                        response.message.content is null ? "" : response.message.content,
                        step, usage);
                    emitStream(o, runId, session.id, "checkpoint", step,
                        runResultWire(result));
                    committed = true;
                    emit(o, "run.completed", session.id, runId);
                    outcomeRecorded = true;
                    recordOutcome(o, runId, session.id, "succeeded", "OK");
                    return result;
                }
                auto batch = invokeBatch(o, response.message.toolCalls, runId,
                    session.id, step, cast(long) messages.length);
                auto history = response.message;
                history.toolCalls = batch.effective;
                messages ~= history;
                messages ~= batch.results;
                if (batch.primary !is null) throw batch.primary;
            }
            throw new PraxoError("AGENT_MAX_STEPS", "maximum steps");
        } catch (Exception error) {
            auto classified = classify(error, "run.execute");
            if (deadlineExpired()
                    && (classified.code == "AGENT_CANCELLED"
                        || classified.code == "AGENT_ABORTED")) {
                auto expired = newDeadlineError(error);
                expired.attachSecondary(classified);
                classified = expired;
            }
            if (o.metrics !is null) o.metrics.record(classified);
            if (o.onCleanup !is null) {
                try {
                    o.onCleanup(runId, classified);
                } catch (Exception cleanupError) {
                    attachSecondary(classified, cleanupError);
                }
            }
            if (!committed) {
                if (classified.code == "AGENT_CANCELLED") {
                    emitCancellationProjection(o, runId, session.id);
                }
                try {
                    emitFailure(o, session.id, runId, classified.projection());
                } catch (Exception reportError) {
                    attachSecondary(classified, reportError);
                }
            }
            if (o.onRunError !is null) {
                try {
                    o.onRunError(runId, classified);
                } catch (Exception hookError) {
                    attachSecondary(classified, hookError);
                }
            }
            if (!outcomeRecorded) {
                outcomeRecorded = true;
                auto state = (classified.code == "AGENT_CANCELLED"
                    || classified.code == "AGENT_ABORTED") ? "cancelled" : "failed";
                try {
                    recordOutcome(o, runId, session.id, state, classified.code);
                } catch (Exception ledgerError) {
                    attachSecondary(classified, ledgerError);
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
        checkDeadline();
        if (o.cancellation !is null && o.cancellation.isCancelled()) {
            throw new PraxoError("AGENT_CANCELLED", "candidate: run cancelled");
        }
    }

    private void emitCancellationProjection(Effective o, string runId,
        string sessionId) {
        JSONValue[string] data;
        data["status"] = JSONValue("cancelled");
        data["reason"] = JSONValue("AGENT_CANCELLED");
        try {
            emitStream(o, runId, sessionId, "values", 0, JSONValue(data));
        } catch (Exception) {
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

    private bool isStreamFailure(Exception error) {
        auto candidate = cast(CandidateError) error;
        return candidate !is null
            && candidate.code == "STREAM_DELIVERY_FAILED"
            && candidate.operation == "stream.deliver";
    }

    private bool isDeadlineFailure(Exception error) {
        auto candidate = cast(CandidateError) error;
        return candidate !is null && candidate.code == "AGENT_DEADLINE_EXCEEDED";
    }

    private void emitStream(Effective o, string runId, string sessionId,
        string kind, long step, JSONValue data) {
        if (o.onStream is null) return;
        StreamPart part;
        part.runId = runId;
        part.sessionId = sessionId;
        part.kind = kind;
        part.step = step;
        part.data = data;
        part.at = Clock.currTime(UTC()).toISOString();
        o.onStream(part);
    }

    private BatchOutcome invokeBatch(Effective o, ToolCall[] calls, string runId,
        string sessionId, long step, long baseMessages) {
        BatchOutcome batch;
        foreach (call; calls) {
            bool priorPrimary = batch.primary !is null;
            auto state = new ToolCallState();
            state.call = cloneToolCall(call);
            JSONValue value;
            Message result;
            Exception failure;
            try {
                auto invocation = invokeOne(o, state, runId, sessionId, step);
                value = invocation.value;
                result = invocation.message;
            } catch (Exception error) {
                failure = error;
            }
            if (isStreamFailure(failure)) {
                if (batch.primary is null) batch.primary = failure;
                break;
            }
            if (isDeadlineFailure(failure)) {
                if (batch.primary is null) batch.primary = failure;
                break;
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
            if (failure is null && !priorPrimary) {
                JSONValue[string] updateData;
                updateData["messages"] = JSONValue(
                    baseMessages + 1 + cast(long) batch.results.length);
                updateData["tool"] = JSONValue(state.call.name);
                emitStream(o, runId, sessionId, "updates", step,
                    JSONValue(updateData));
            }
        }
        return batch;
    }

    private Invocation invokeOne(Effective o, ToolCallState state, string runId,
        string sessionId, long step) {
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
            JSONValue[string] endData;
            endData["status"] = JSONValue("end");
            endData["name"] = JSONValue(state.call.name);
            endData["result"] = copyJson(invocation.value);
            emitStream(o, runId, sessionId, "tasks", step, JSONValue(endData));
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
        JSONValue[string] startData;
        startData["status"] = JSONValue("start");
        startData["name"] = JSONValue(state.call.name);
        startData["arguments"] = copyJson(state.call.arguments);
        emitStream(o, runId, sessionId, "tasks", step, JSONValue(startData));
        JSONValue value;
        try {
            checkDeadline();
            value = boundaryCall("tool.invoke", () => tool.invoke(state.call.arguments));
        } catch (Exception error) {
            if (deadlineExpired()) throw newDeadlineError(error);
            JSONValue[string] endData;
            endData["status"] = JSONValue("end");
            endData["name"] = JSONValue(state.call.name);
            endData["result"] = JSONValue(null);
            endData["error"] = JSONValue(error.msg);
            emitStream(o, runId, sessionId, "tasks", step, JSONValue(endData));
            throw error;
        }
        checkDeadline();
        JSONValue[string] endData;
        endData["status"] = JSONValue("end");
        endData["name"] = JSONValue(state.call.name);
        endData["result"] = copyJson(value);
        emitStream(o, runId, sessionId, "tasks", step, JSONValue(endData));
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
        auto snapshotCall = cloneToolCall(call);
        auto interrupt = Interrupt(runId, sessionId, cloneToolCall(snapshotCall));
        if (o.onInterruptDecision !is null) {
            auto decision = o.onInterruptDecision(interrupt);
            ensureApprovalSnapshotUnchanged(call, snapshotCall, interrupt.call);
            if (decision.action == INTERRUPT_APPROVE) {
                call = cloneToolCall(snapshotCall);
                return outcome;
            }
            if (decision.action == INTERRUPT_EDIT) {
                if (decision.arguments.type == JSONType.null_) {
                    throw new InterruptDecisionInvalidError(
                        "candidate: edit requires arguments");
                }
                call.arguments = copyJson(decision.arguments);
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
        bool approved = o.onInterrupt(interrupt);
        ensureApprovalSnapshotUnchanged(call, snapshotCall, interrupt.call);
        if (!approved) {
            throw new ApprovalDeniedError(
                "candidate: tool call denied by approval: " ~ call.name);
        }
        call = cloneToolCall(snapshotCall);
        return outcome;
    }

    private static void ensureApprovalSnapshotUnchanged(ToolCall current,
        ToolCall snapshot, ToolCall interruptCall) {
        bool same = current.id == snapshot.id && current.name == snapshot.name
            && equals(current.arguments, snapshot.arguments)
            && interruptCall.id == snapshot.id
            && interruptCall.name == snapshot.name
            && equals(interruptCall.arguments, snapshot.arguments);
        if (!same) {
            throw new ApprovalDeniedError(
                "candidate: tool call denied by approval: " ~ snapshot.name
                ~ ": arguments changed after approval");
        }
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
