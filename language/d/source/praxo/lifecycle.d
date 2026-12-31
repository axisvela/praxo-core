module praxo.lifecycle;

import std.conv : to;
import std.datetime : Clock, UTC;
import praxo.errors : PraxoError;
import praxo.models : Action, Decision;

enum LIFECYCLE_RUN = "run";
enum LIFECYCLE_POLICY = "policy";
enum LIFECYCLE_MODEL_ACTION = "modelAction";
enum LIFECYCLE_MODEL_ATTEMPT = "modelAttempt";
enum LIFECYCLE_TOOL_ACTION = "toolAction";
enum LIFECYCLE_TOOL_ATTEMPT = "toolAttempt";

enum LIFECYCLE_START = "start";
enum LIFECYCLE_END = "end";

enum LIFECYCLE_OUTCOME_COMPLETED = "completed";
enum LIFECYCLE_OUTCOME_POLICY_DENIED = "policy-denied";
enum LIFECYCLE_OUTCOME_FAILED = "failed";
enum LIFECYCLE_OUTCOME_CANCELLED = "cancelled";
enum LIFECYCLE_OUTCOME_TIMEOUT = "timeout";
enum LIFECYCLE_OUTCOME_UNKNOWN = "unknown";

enum LIFECYCLE_V1 = "lifecycle-v1";
enum LIFECYCLE_LEGACY_EVENT_PROJECTION = "legacy-event-projection";

immutable string[] LIFECYCLE_KINDS = [
    LIFECYCLE_RUN, LIFECYCLE_POLICY, LIFECYCLE_MODEL_ACTION,
    LIFECYCLE_MODEL_ATTEMPT, LIFECYCLE_TOOL_ACTION, LIFECYCLE_TOOL_ATTEMPT,
];
immutable string[] LIFECYCLE_PHASES = [LIFECYCLE_START, LIFECYCLE_END];
immutable string[] LIFECYCLE_OUTCOMES = [
    LIFECYCLE_OUTCOME_COMPLETED, LIFECYCLE_OUTCOME_POLICY_DENIED,
    LIFECYCLE_OUTCOME_FAILED, LIFECYCLE_OUTCOME_CANCELLED,
    LIFECYCLE_OUTCOME_TIMEOUT, LIFECYCLE_OUTCOME_UNKNOWN,
];
immutable string[] LIFECYCLE_OBSERVATION_METRICS = [
    "praxo.execution.runs", "praxo.execution.run.duration",
    "praxo.execution.attempts",
];
immutable string[] LIFECYCLE_PRIVACY_EXCLUDED = [
    "scopeRef", "tenantId", "grant", "approvalToken", "prompt", "arguments",
    "output", "result", "credentials", "providerBody", "errorMessage",
];

struct LifecycleError {
    string code;
    string category;
    string operation;
}

struct LifecycleEvent {
    string kind;
    string phase;
    string runId;
    string rootRunId;
    string parentRunId;
    string actionId;
    string attemptId;
    string sessionId;
    long atNanos;
    string outcome;
    LifecycleError* error;
}

alias LifecycleObserver = void delegate(LifecycleEvent event);

struct W3cSpanContext {
    string traceId;
    string spanId;
    string flags = "01";
    string traceState;
}

struct W3cSpanLink {
    string traceId;
    string spanId;
    string traceState;
}

string lifecycleOperation(string kind) {
    switch (kind) {
        case LIFECYCLE_POLICY:
            return "policy.authorize";
        case LIFECYCLE_MODEL_ACTION:
        case LIFECYCLE_MODEL_ATTEMPT:
            return "model.generate";
        case LIFECYCLE_TOOL_ACTION:
        case LIFECYCLE_TOOL_ATTEMPT:
            return "tool.invoke";
        default:
            return "run.execute";
    }
}

string lifecycleSpanName(string kind) {
    switch (kind) {
        case LIFECYCLE_RUN:
            return "agent.run";
        case LIFECYCLE_POLICY:
            return "policy.evaluate";
        case LIFECYCLE_MODEL_ACTION:
            return "model.generate";
        case LIFECYCLE_MODEL_ATTEMPT:
            return "model.attempt";
        case LIFECYCLE_TOOL_ACTION:
            return "tool.invoke";
        case LIFECYCLE_TOOL_ATTEMPT:
            return "tool.attempt";
        default:
            return "execution.unknown";
    }
}

package struct LifecycleIds {
    string actionId;
    string attemptId;
}

package class PolicyDeniedFailure : PraxoError {
    this(string message) {
        super("POLICY_ERROR", message);
    }
}

package class LifecycleScope {
    string runId;
    string rootRunId;
    string parentRunId;
    string sessionId;
    private long attempts;

    this(string runId, string rootRunId, string parentRunId, string sessionId) {
        this.runId = runId;
        this.rootRunId = rootRunId;
        this.parentRunId = parentRunId;
        this.sessionId = sessionId;
    }

    long nextAttempt() {
        attempts++;
        return attempts;
    }
}

package struct LifecycleClassification {
    string outcome;
    LifecycleError error;
}

private bool cancellableOperation(string operation) {
    return operation == "run.execute" || operation == "model.generate"
        || operation == "model.stream" || operation == "tool.invoke";
}

private LifecycleClassification boundaryClassification(string operation) {
    LifecycleClassification result;
    result.outcome = LIFECYCLE_OUTCOME_FAILED;
    switch (operation) {
        case "policy.authorize":
            result.error = LifecycleError("AGENT_POLICY_FAILED", "governance",
                operation);
            return result;
        case "tool.resolve":
            result.error = LifecycleError("TOOL_NOT_FOUND", "tool", operation);
            return result;
        case "tool.validate":
            result.error = LifecycleError("TOOL_ARGUMENTS_INVALID", "tool",
                operation);
            return result;
        case "tool.invoke":
            result.error = LifecycleError("TOOL_INVOCATION_FAILED", "tool",
                operation);
            return result;
        case "tool.result":
            result.error = LifecycleError("TOOL_RESULT", "tool", operation);
            return result;
        case "model.generate":
        case "model.stream":
            result.error = LifecycleError("AGENT_MODEL_FAILED", "model",
                operation);
            return result;
        case "middleware.invoke":
            result.error = LifecycleError("MIDDLEWARE_FAILED", "internal",
                operation);
            return result;
        case "hook.invoke":
            result.error = LifecycleError("HOOK_FAILED", "internal", operation);
            return result;
        case "sink.emit":
            result.error = LifecycleError("SINK_DELIVERY_FAILED", "transport",
                operation);
            return result;
        case "stream.deliver":
            result.error = LifecycleError("STREAM_DELIVERY_FAILED", "transport",
                operation);
            return result;
        case "run.cleanup":
            result.error = LifecycleError("EXECUTION_CLEANUP_FAILED", "lifecycle",
                operation);
            return result;
        default:
            result.error = LifecycleError("EXECUTION_INTERNAL", "internal",
                "run.execute");
            return result;
    }
}

package LifecycleClassification classifyLifecycle(Throwable error, string operation,
    bool policyDenied) {
    LifecycleClassification result;
    string code = "";
    auto praxo = cast(PraxoError) error;
    if (praxo !is null) code = praxo.code;
    bool markedDenied = cast(PolicyDeniedFailure) error !is null;
    if (policyDenied || markedDenied || code == "AGENT_APPROVAL_DENIED"
            || code == "AGENT_POLICY_DENIED") {
        result.outcome = LIFECYCLE_OUTCOME_POLICY_DENIED;
    } else if (code == "AGENT_CANCELLED") {
        result.outcome = LIFECYCLE_OUTCOME_CANCELLED;
    } else if (code == "AGENT_DEADLINE_EXCEEDED") {
        result.outcome = LIFECYCLE_OUTCOME_TIMEOUT;
    } else {
        result.outcome = LIFECYCLE_OUTCOME_FAILED;
    }
    if (policyDenied || markedDenied) {
        result.error = LifecycleError("AGENT_POLICY_DENIED", "governance",
            "policy.authorize");
    } else if (code == "AGENT_APPROVAL_DENIED") {
        result.error = LifecycleError("AGENT_APPROVAL_DENIED", "governance",
            "approval.decide");
    } else if (code == "AGENT_POLICY_DENIED") {
        result.error = LifecycleError("AGENT_POLICY_DENIED", "governance",
            "policy.authorize");
    } else if (code == "AGENT_POLICY_FAILED" || code == "POLICY_ERROR") {
        result.error = LifecycleError("AGENT_POLICY_FAILED", "governance",
            "policy.authorize");
    } else if (code == "AGENT_MAX_STEPS") {
        result.error = LifecycleError("AGENT_MAX_STEPS", "resource",
            "run.execute");
    } else if (code == "AGENT_MAX_TOKENS") {
        result.error = LifecycleError("AGENT_MAX_TOKENS", "resource",
            "run.execute");
    } else if (code == "AGENT_INTERRUPT_UNHANDLED") {
        result.error = LifecycleError("AGENT_INTERRUPT_UNHANDLED",
            "configuration", "approval.decide");
    } else if (code == "AGENT_CANCELLED" && cancellableOperation(operation)) {
        result.error = LifecycleError("AGENT_CANCELLED", "lifecycle", operation);
    } else if (code == "AGENT_DEADLINE_EXCEEDED"
            && cancellableOperation(operation)) {
        result.error = LifecycleError("AGENT_DEADLINE_EXCEEDED", "lifecycle",
            operation);
    } else {
        auto boundary = boundaryClassification(operation);
        result.error = boundary.error;
    }
    return result;
}

package long lifecycleNowNanos() {
    return Clock.currTime(UTC()).stdTime * 100;
}

package void observeLifecycleEvent(LifecycleObserver observer,
    LifecycleScope scopeState, LifecycleIds ids, string kind, string phase,
    Throwable error, bool policyDenied) {
    if (observer is null) return;
    LifecycleEvent event;
    event.kind = kind;
    event.phase = phase;
    event.atNanos = lifecycleNowNanos();
    if (scopeState !is null) {
        event.runId = scopeState.runId;
        event.rootRunId = scopeState.rootRunId;
        event.parentRunId = scopeState.parentRunId;
        event.sessionId = scopeState.sessionId;
    }
    event.actionId = ids.actionId;
    event.attemptId = ids.attemptId;
    if (error !is null) {
        auto classification = classifyLifecycle(error, lifecycleOperation(kind),
            policyDenied);
        event.outcome = classification.outcome;
        auto info = new LifecycleError;
        info.code = classification.error.code;
        info.category = classification.error.category;
        info.operation = classification.error.operation;
        event.error = info;
    } else if (phase == LIFECYCLE_END) {
        event.outcome = LIFECYCLE_OUTCOME_COMPLETED;
    }
    try {
        observer(event);
    } catch (Exception) {
    }
}

package void authorizeWithLifecycle(Decision delegate(Action) policy,
    Action action, LifecycleObserver observer, LifecycleScope scopeState,
    LifecycleIds ids) {
    auto policyIds = ids;
    if (scopeState !is null && ids.actionId.length > 0) {
        policyIds.attemptId = ids.actionId ~ ":policy:" ~
            scopeState.nextAttempt().to!string;
    }
    observeLifecycleEvent(observer, scopeState, policyIds, LIFECYCLE_POLICY,
        LIFECYCLE_START, null, false);
    Decision decision;
    try {
        decision = policy(action);
    } catch (PraxoError error) {
        if (error.code == "AGENT_CANCELLED"
                || error.code == "AGENT_DEADLINE_EXCEEDED") {
            observeLifecycleEvent(observer, scopeState, policyIds,
                LIFECYCLE_POLICY, LIFECYCLE_END, error, false);
            throw error;
        }
        auto wrapped = new PraxoError("POLICY_ERROR", "policy backend failed");
        observeLifecycleEvent(observer, scopeState, policyIds, LIFECYCLE_POLICY,
            LIFECYCLE_END, wrapped, false);
        throw wrapped;
    } catch (Exception error) {
        auto wrapped = new PraxoError("POLICY_ERROR", "policy backend failed");
        observeLifecycleEvent(observer, scopeState, policyIds, LIFECYCLE_POLICY,
            LIFECYCLE_END, wrapped, false);
        throw wrapped;
    }
    if (!decision.allowed) {
        auto denied = new PolicyDeniedFailure("policy denied the action");
        observeLifecycleEvent(observer, scopeState, policyIds, LIFECYCLE_POLICY,
            LIFECYCLE_END, denied, true);
        throw denied;
    }
    observeLifecycleEvent(observer, scopeState, policyIds, LIFECYCLE_POLICY,
        LIFECYCLE_END, null, false);
}
