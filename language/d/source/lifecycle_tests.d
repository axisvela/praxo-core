module lifecycle_tests;

import praxo.agent;
import praxo.errors : PraxoError;
import praxo.json : parse;
import praxo.lifecycle;
import praxo.models;
import lifecycle_test_support;
import lifecycle_otel_tests : runOtelLifecycleTests;

private int countKey(int[string] counts, string key) {
    auto found = key in counts;
    return found is null ? 0 : *found;
}

private int[string] lifecycleCounts(LifecycleEvent[] events) {
    int[string] counts;
    foreach (event; events) {
        auto key = (event.kind is null ? "" : event.kind) ~ ":"
            ~ (event.phase is null ? "" : event.phase) ~ ":"
            ~ (event.outcome is null ? "" : event.outcome);
        counts[key] = countKey(counts, key) + 1;
    }
    return counts;
}

private bool eventContainsSecret(LifecycleEvent event, string secret) {
    string[] fields = [
        event.kind, event.phase, event.runId, event.rootRunId,
        event.parentRunId, event.actionId, event.attemptId, event.sessionId,
        event.outcome,
    ];
    if (event.error !is null) {
        fields ~= event.error.code;
        fields ~= event.error.category;
        fields ~= event.error.operation;
    }
    foreach (field; fields) {
        if (field !is null && lifecycleContainsSecret(field, secret)) return true;
    }
    return false;
}

private void testCoreLifecycleEvents() {
    auto observer = new LifecycleRecordingObserver;
    auto model = new LifecycleScriptModel([
        Message.assistant("", [
            ToolCall("call-1", "echo", parse(`{"value":"tool-secret"}`)),
        ]),
        Message.assistant("done"),
    ]);
    auto registry = new Registry;
    registry.register(new LifecycleEchoTool);
    auto options = new AgentOptions(model);
    options.tools = registry;
    options.allowedTools = ["echo"];
    options.policy = lifecycleAllowPolicy();
    options.lifecycle = &observer.observe;
    auto result = (new Agent(options)).run(Session("session-1"),
        "secret prompt");
    lifecycleCheck(result.output == "done" && result.steps == 2,
        "lifecycle core run result");
    lifecycleCheck(model.calls == 2, "lifecycle model calls");
    auto counts = lifecycleCounts(observer.events);
    string[] required = [
        "run:start:", "run:end:completed",
        "modelAction:start:", "modelAction:end:completed",
        "modelAttempt:start:", "modelAttempt:end:completed",
        "toolAction:start:", "toolAction:end:completed",
        "toolAttempt:start:", "toolAttempt:end:completed",
        "policy:start:", "policy:end:completed",
    ];
    foreach (key; required) {
        lifecycleCheck(countKey(counts, key) > 0,
            "missing lifecycle event " ~ key);
    }
    LifecycleEvent runStart;
    LifecycleEvent runEnd;
    string policyAction;
    string modelAction;
    string toolAction;
    foreach (event; observer.events) {
        lifecycleCheck(event.runId.length > 0 && event.rootRunId.length > 0
            && event.sessionId == "session-1" && event.atNanos > 0,
            "lifecycle correlation fields");
        lifecycleCheck(!eventContainsSecret(event, "secret prompt")
            && !eventContainsSecret(event, "tool-secret"),
            "lifecycle event privacy");
        if (event.kind == LIFECYCLE_RUN && event.phase == LIFECYCLE_START) {
            runStart = event;
        }
        if (event.kind == LIFECYCLE_RUN && event.phase == LIFECYCLE_END) {
            runEnd = event;
        }
        if (event.kind == LIFECYCLE_POLICY && event.actionId.length > 0) {
            policyAction = event.actionId;
        }
        if (event.kind == LIFECYCLE_MODEL_ACTION
                && event.actionId.length > 0) {
            modelAction = event.actionId;
        }
        if (event.kind == LIFECYCLE_TOOL_ACTION
                && event.actionId.length > 0) {
            toolAction = event.actionId;
        }
        if (event.kind == LIFECYCLE_MODEL_ATTEMPT) {
            lifecycleCheck(event.attemptId.length > 0
                && event.actionId.length > 0, "model attempt ids");
        }
        if (event.kind == LIFECYCLE_TOOL_ATTEMPT) {
            lifecycleCheck(event.attemptId.length > 0
                && event.actionId.length > 0, "tool attempt ids");
        }
    }
    lifecycleCheck(runStart.runId == runEnd.runId
        && runEnd.attemptId.length == 0, "run lifecycle identity");
    lifecycleCheck(policyAction.length > 0 && modelAction.length > 0
        && toolAction.length > 0, "lifecycle action ids");
    lifecycleCheck(policyAction == modelAction || policyAction == toolAction,
        "policy action id matches model or tool action");
}

private void testPolicyDenialAndFailureOutcomes() {
    auto denyObserver = new LifecycleRecordingObserver;
    auto denyModel = new LifecycleScriptModel([Message.assistant("done")]);
    auto denyOptions = new AgentOptions(denyModel);
    denyOptions.policy = lifecycleDenyPolicy();
    denyOptions.lifecycle = &denyObserver.observe;
    string deniedCode;
    try {
        (new Agent(denyOptions)).run(Session("session-1"), "secret prompt");
    } catch (PraxoError error) {
        deniedCode = error.code;
    }
    lifecycleCheck(deniedCode == "POLICY_ERROR",
        "legacy policy denial code preserved");
    lifecycleCheck(denyModel.calls == 0, "denied model not called");
    auto denyCounts = lifecycleCounts(denyObserver.events);
    lifecycleCheck(countKey(denyCounts, "run:end:policy-denied") == 1
        && countKey(denyCounts, "policy:end:policy-denied") > 0
        && countKey(denyCounts, "modelAction:end:policy-denied") > 0,
        "policy denial outcomes");
    foreach (event; denyObserver.events) {
        lifecycleCheck(!eventContainsSecret(event, "secret prompt"),
            "policy denial privacy");
        if ((event.kind == LIFECYCLE_RUN || event.kind == LIFECYCLE_POLICY
                || event.kind == LIFECYCLE_MODEL_ACTION)
                && event.phase == LIFECYCLE_END
                && event.outcome == LIFECYCLE_OUTCOME_POLICY_DENIED) {
            lifecycleCheck(event.error !is null
                && event.error.code == "AGENT_POLICY_DENIED"
                && event.error.category == "governance"
                && event.error.operation == "policy.authorize",
                "policy denial error class");
        }
    }

    auto backendObserver = new LifecycleRecordingObserver;
    auto backendOptions = new AgentOptions(
        new LifecycleScriptModel([Message.assistant("done")]));
    backendOptions.policy = delegate Decision(Action action) {
        throw new Exception("secret-policy-backend");
    };
    backendOptions.lifecycle = &backendObserver.observe;
    string backendCode;
    try {
        (new Agent(backendOptions)).run(Session("session-1"), "go");
    } catch (PraxoError error) {
        backendCode = error.code;
    }
    lifecycleCheck(backendCode == "POLICY_ERROR",
        "legacy policy backend failure code");
    bool sawBackendClass = false;
    foreach (event; backendObserver.events) {
        lifecycleCheck(!eventContainsSecret(event, "secret-policy-backend"),
            "policy backend privacy");
        if (event.kind == LIFECYCLE_POLICY && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_FAILED
                && event.error !is null
                && event.error.code == "AGENT_POLICY_FAILED"
                && event.error.category == "governance"
                && event.error.operation == "policy.authorize",
                "policy backend failure class");
            sawBackendClass = true;
        }
    }
    lifecycleCheck(sawBackendClass, "policy backend span observed");

    auto modelObserver = new LifecycleRecordingObserver;
    auto failingModel = new LifecycleScriptModel([Message.assistant("done")]);
    failingModel.ordinaryFailure = new Exception("secret-model-body");
    auto modelOptions = new AgentOptions(failingModel);
    modelOptions.policy = lifecycleAllowPolicy();
    modelOptions.lifecycle = &modelObserver.observe;
    bool modelFailed = false;
    try {
        (new Agent(modelOptions)).run(Session("session-1"), "go");
    } catch (Exception) {
        modelFailed = true;
    }
    lifecycleCheck(modelFailed, "model failure propagated");
    bool sawModelAttempt = false;
    bool sawRunFailure = false;
    foreach (event; modelObserver.events) {
        lifecycleCheck(!eventContainsSecret(event, "secret-model-body"),
            "model failure privacy");
        if (event.kind == LIFECYCLE_MODEL_ATTEMPT
                && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_FAILED
                && event.error !is null
                && event.error.code == "AGENT_MODEL_FAILED"
                && event.error.category == "model"
                && event.error.operation == "model.generate",
                "model attempt failure class");
            sawModelAttempt = true;
        }
        if (event.kind == LIFECYCLE_RUN && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_FAILED
                && event.error !is null
                && event.error.code == "EXECUTION_INTERNAL"
                && event.error.category == "internal",
                "run failure class");
            sawRunFailure = true;
        }
    }
    lifecycleCheck(sawModelAttempt && sawRunFailure,
        "model failure events observed");

    auto toolObserver = new LifecycleRecordingObserver;
    auto toolModel = new LifecycleScriptModel([
        Message.assistant("", [
            ToolCall("call-1", "fail", parse(`{"value":"x"}`)),
        ]),
        Message.assistant("done"),
    ]);
    auto toolRegistry = new Registry;
    toolRegistry.register(new LifecycleFailingTool);
    auto toolOptions = new AgentOptions(toolModel);
    toolOptions.tools = toolRegistry;
    toolOptions.allowedTools = ["fail"];
    toolOptions.policy = lifecycleAllowPolicy();
    toolOptions.lifecycle = &toolObserver.observe;
    bool toolFailed = false;
    try {
        (new Agent(toolOptions)).run(Session("session-1"), "go");
    } catch (Exception) {
        toolFailed = true;
    }
    lifecycleCheck(toolFailed, "tool failure propagated");
    bool sawToolAttempt = false;
    bool sawToolAction = false;
    foreach (event; toolObserver.events) {
        lifecycleCheck(!eventContainsSecret(event, "secret-tool-failure"),
            "tool failure privacy");
        if (event.kind == LIFECYCLE_TOOL_ATTEMPT
                && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_FAILED
                && event.error !is null
                && event.error.code == "TOOL_INVOCATION_FAILED"
                && event.error.category == "tool"
                && event.error.operation == "tool.invoke",
                "tool attempt failure class");
            sawToolAttempt = true;
        }
        if (event.kind == LIFECYCLE_TOOL_ACTION
                && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_FAILED
                && event.error !is null
                && event.error.code == "TOOL_INVOCATION_FAILED",
                "tool action failure class");
            sawToolAction = true;
        }
    }
    lifecycleCheck(sawToolAttempt && sawToolAction,
        "tool failure events observed");

    auto cancelObserver = new LifecycleRecordingObserver;
    auto cancelModel = new LifecycleScriptModel([Message.assistant("done")]);
    cancelModel.praxoFailure = new PraxoError("AGENT_CANCELLED",
        "secret cancellation");
    auto cancelOptions = new AgentOptions(cancelModel);
    cancelOptions.lifecycle = &cancelObserver.observe;
    try {
        (new Agent(cancelOptions)).run(Session("session-1"), "go");
    } catch (PraxoError) {
    }
    bool sawCancel = false;
    foreach (event; cancelObserver.events) {
        lifecycleCheck(!eventContainsSecret(event, "secret cancellation"),
            "cancel privacy");
        if (event.kind == LIFECYCLE_RUN && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_CANCELLED
                && event.error !is null
                && event.error.code == "AGENT_CANCELLED"
                && event.error.category == "lifecycle"
                && event.error.operation == "run.execute",
                "cancelled outcome class");
            sawCancel = true;
        }
    }
    lifecycleCheck(sawCancel, "cancelled outcome observed");

    auto timeoutObserver = new LifecycleRecordingObserver;
    auto timeoutModel = new LifecycleScriptModel([Message.assistant("done")]);
    timeoutModel.praxoFailure = new PraxoError("AGENT_DEADLINE_EXCEEDED",
        "secret timeout");
    auto timeoutOptions = new AgentOptions(timeoutModel);
    timeoutOptions.lifecycle = &timeoutObserver.observe;
    try {
        (new Agent(timeoutOptions)).run(Session("session-1"), "go");
    } catch (PraxoError) {
    }
    bool sawTimeout = false;
    foreach (event; timeoutObserver.events) {
        lifecycleCheck(!eventContainsSecret(event, "secret timeout"),
            "timeout privacy");
        if (event.kind == LIFECYCLE_RUN && event.phase == LIFECYCLE_END) {
            lifecycleCheck(event.outcome == LIFECYCLE_OUTCOME_TIMEOUT
                && event.error !is null
                && event.error.code == "AGENT_DEADLINE_EXCEEDED"
                && event.error.category == "lifecycle",
                "timeout outcome class");
            sawTimeout = true;
        }
    }
    lifecycleCheck(sawTimeout, "timeout outcome observed");
}

void runLifecycleTests() {
    testCoreLifecycleEvents();
    testPolicyDenialAndFailureOutcomes();
    runOtelLifecycleTests();
}
