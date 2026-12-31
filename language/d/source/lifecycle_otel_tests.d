module lifecycle_otel_tests;

import std.algorithm : startsWith;
import std.conv : to;
import praxo.agent;
import praxo.errors : PraxoError;
import praxo.json : JSONType, JSONValue, get, getArray, getString, parse;
import praxo.lifecycle;
import praxo.models : Action, Decision, Event, Message, Session, ToolCall;
import praxo.otel : OtelMetrics, OtelSink;
import praxo.otel_lifecycle;
import lifecycle_test_support;
import lifecycle_otel_aux_tests : runOtelLifecycleAuxTests;

private void expectInvalidExtract(W3CPropagator propagator,
    string[string] headers, string label) {
    bool rejected = false;
    try {
        propagator.extract(headers);
    } catch (InvalidTraceParentError error) {
        rejected = error.code == "AGENT_CORRELATION_INVALID";
    }
    lifecycleCheck(rejected, label);
}

private void testOtelTopologyMetricsAndPrivacy() {
    auto capture = new LifecycleCapture;
    auto settings = OtelLifecycleOptions.init;
    settings.transport = &capture.call;
    settings.traceparent = "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01";
    settings.tracestate = "vendor=value";
    auto adapter = new OtelLifecycle(settings);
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
    options.lifecycle = &adapter.observeLifecycle;
    options.events = adapter;
    auto result = (new Agent(options)).run(Session("session-1"),
        "secret prompt");
    lifecycleCheck(result.output == "done", "otel lifecycle run result");
    auto spans = lifecycleTraceSpans(capture.endpoints, capture.bodies);
    string[] names = [
        "agent.run", "policy.evaluate", "model.generate", "model.attempt",
        "tool.invoke", "tool.attempt",
    ];
    foreach (name; names) {
        lifecycleCheck(lifecycleHasSpan(spans, name),
            "missing lifecycle span " ~ name);
    }
    string[] spanIds;
    foreach (span; spans) {
        auto name = getString(span, "name");
        lifecycleCheck(!startsWith(name, "praxo."),
            "legacy event span leaked in lifecycle mode");
        auto traceId = getString(span, "traceId");
        auto spanId = getString(span, "spanId");
        lifecycleCheck(lifecycleValidHexId(traceId, 32),
            "invalid trace id");
        lifecycleCheck(lifecycleValidHexId(spanId, 16),
            "invalid span id");
        lifecycleCheck(lifecycleAttribute(lifecycleAttributesOf(span),
            "praxo.lifecycle.mode") == LIFECYCLE_V1,
            "lifecycle mode attribute");
        auto attributes = lifecycleAttributesOf(span);
        foreach (excluded; [
            "praxo.session.id", "praxo.run.id", "praxo.root_run.id",
            "praxo.parent_run.id", "praxo.action.id", "praxo.attempt.id",
        ]) {
            lifecycleCheck((excluded in attributes) is null,
                "default privacy leaked " ~ excluded);
        }
        foreach (excluded; LIFECYCLE_PRIVACY_EXCLUDED) {
            lifecycleCheck((excluded in attributes) is null
                && (("praxo." ~ excluded) in attributes) is null,
                "privacy excluded key leaked " ~ excluded);
        }
        auto start = lifecycleString(span, "startTimeUnixNano").to!long;
        auto end = lifecycleString(span, "endTimeUnixNano").to!long;
        lifecycleCheck(start > 0 && end >= start, "span duration negative");
        foreach (existing; spanIds) {
            lifecycleCheck(existing != spanId, "span id not unique");
        }
        spanIds ~= spanId;
    }
    auto run = lifecycleSpansNamed(spans, "agent.run")[0];
    auto modelAction = lifecycleSpansNamed(spans, "model.generate")[0];
    auto modelAttempt = lifecycleSpansNamed(spans, "model.attempt")[0];
    auto toolAction = lifecycleSpansNamed(spans, "tool.invoke")[0];
    auto toolAttempt = lifecycleSpansNamed(spans, "tool.attempt")[0];
    lifecycleCheck(getString(run, "traceId")
        == "0123456789abcdef0123456789abcdef"
        && lifecycleString(run, "parentSpanId")
        == "0123456789abcdef"
        && lifecycleString(run, "traceState") == "vendor=value",
        "run inherits initial parent context");
    foreach (span; spans) {
        lifecycleCheck(getString(span, "traceId")
            == "0123456789abcdef0123456789abcdef", "trace id inheritance");
    }
    lifecycleCheck(lifecycleString(modelAction, "parentSpanId")
        == getString(run, "spanId"), "model action parent run");
    lifecycleCheck(lifecycleString(modelAttempt, "parentSpanId")
        == getString(modelAction, "spanId"), "model attempt parent action");
    lifecycleCheck(lifecycleString(toolAction, "parentSpanId")
        == getString(run, "spanId"), "tool action parent run");
    lifecycleCheck(lifecycleString(toolAttempt, "parentSpanId")
        == getString(toolAction, "spanId"), "tool attempt parent action");
    auto policySpans = lifecycleSpansNamed(spans, "policy.evaluate");
    lifecycleCheck(policySpans.length >= 2, "policy spans emitted");
    string[] allowedParents;
    foreach (span; spans) {
        auto name = getString(span, "name");
        if (name == "agent.run" || name == "model.generate"
                || name == "tool.invoke") {
            allowedParents ~= getString(span, "spanId");
        }
    }
    foreach (policy; policySpans) {
        auto parentId = lifecycleString(policy, "parentSpanId");
        bool matched = false;
        foreach (candidate; allowedParents) {
            if (parentId == candidate) matched = true;
        }
        lifecycleCheck(matched, "policy parent is active action or run");
    }
    auto runAttributes = lifecycleAttributesOf(run);
    lifecycleCheck(lifecycleAttribute(runAttributes, "praxo.lifecycle.kind")
        == LIFECYCLE_RUN
        && lifecycleAttribute(runAttributes, "praxo.outcome") == "completed"
        && lifecycleStatusCode(run) == 1, "run status mapping");

    auto metrics = lifecycleMetrics(capture.endpoints, capture.bodies);
    bool sawRuns = false;
    bool sawDuration = false;
    bool sawAttempts = false;
    bool sawModelAttemptMetric = false;
    bool sawToolAttemptMetric = false;
    foreach (metric; metrics) {
        lifecycleCheck(metric.name != "praxo.execution.failures",
            "legacy failure metric in lifecycle mode");
        if (metric.name == "praxo.execution.runs") sawRuns = true;
        if (metric.name == "praxo.execution.run.duration") {
            sawDuration = true;
            lifecycleCheck(metric.unit == "s", "duration unit seconds");
            lifecycleCheck(get(metric.metric, "histogram").type
                == JSONType.object, "histogram metric");
        }
        if (metric.name == "praxo.execution.attempts") sawAttempts = true;
        JSONValue[] sumPoints;
        if (get(metric.metric, "sum").type == JSONType.object) {
            sumPoints = getArray(get(metric.metric, "sum"), "dataPoints");
        }
        JSONValue[] histPoints;
        if (get(metric.metric, "histogram").type == JSONType.object) {
            histPoints = getArray(get(metric.metric, "histogram"),
                "dataPoints");
        }
        auto points = sumPoints.length > 0 ? sumPoints : histPoints;
        foreach (point; points) {
            auto attributes = lifecycleAttributesOf(point);
            foreach (key, value; attributes) {
                lifecycleCheck(key == "outcome" || key == "code"
                    || key == "category" || key == "operation"
                    || key == "kind", "unbounded lifecycle metric label");
            }
            if (metric.name == "praxo.execution.attempts") {
                if (lifecycleAttribute(attributes, "kind") == "modelAttempt"
                        && lifecycleAttribute(attributes, "outcome")
                        == "completed") {
                    sawModelAttemptMetric = true;
                }
                if (lifecycleAttribute(attributes, "kind") == "toolAttempt"
                        && lifecycleAttribute(attributes, "outcome")
                        == "completed") {
                    sawToolAttemptMetric = true;
                }
            }
        }
    }
    lifecycleCheck(sawRuns && sawDuration && sawAttempts,
        "missing lifecycle metrics");
    lifecycleCheck(sawModelAttemptMetric && sawToolAttemptMetric,
        "attempt metric labels");
    lifecycleCheck(adapter.activeCount() == 0, "active spans not cleared");
    foreach (body; capture.bodies) {
        lifecycleCheck(!lifecycleContainsSecret(body, "secret prompt")
            && !lifecycleContainsSecret(body, "tool-secret"),
            "telemetry leaked raw content");
    }
}

private void testCorrelationOptInAndStatusMapping() {
    auto capture = new LifecycleCapture;
    auto settings = OtelLifecycleOptions.init;
    settings.transport = &capture.call;
    settings.includeCorrelationIds = true;
    auto adapter = new OtelLifecycle(settings);
    auto options = new AgentOptions(
        new LifecycleScriptModel([Message.assistant("done")]));
    options.policy = lifecycleDenyPolicy();
    options.lifecycle = &adapter.observeLifecycle;
    string code;
    try {
        (new Agent(options)).run(Session("session-1"), "go");
    } catch (PraxoError error) {
        code = error.code;
    }
    lifecycleCheck(code == "POLICY_ERROR", "denial propagated");
    auto spans = lifecycleTraceSpans(capture.endpoints, capture.bodies);
    auto run = lifecycleSpansNamed(spans, "agent.run")[0];
    auto runAttributes = lifecycleAttributesOf(run);
    lifecycleCheck(lifecycleAttribute(runAttributes, "praxo.outcome")
        == "policy-denied"
        && lifecycleAttribute(runAttributes, "praxo.session.id") == "session-1"
        && lifecycleAttribute(runAttributes, "praxo.run.id").length > 0
        && lifecycleAttribute(runAttributes, "praxo.root_run.id").length > 0
        && lifecycleStatusCode(run) == 0,
        "policy denied run status and opt-in correlation");
    auto policySpans = lifecycleSpansNamed(spans, "policy.evaluate");
    lifecycleCheck(policySpans.length > 0, "policy denial span present");
    auto policy = policySpans[0];
    auto policyAttributes = lifecycleAttributesOf(policy);
    lifecycleCheck(lifecycleAttribute(policyAttributes, "praxo.outcome")
        == "policy-denied"
        && lifecycleAttribute(policyAttributes, "praxo.error.code")
        == "AGENT_POLICY_DENIED"
        && lifecycleAttribute(policyAttributes, "praxo.error.category")
        == "governance"
        && lifecycleAttribute(policyAttributes, "praxo.error.operation")
        == "policy.authorize"
        && lifecycleAttribute(policyAttributes, "praxo.action.id").length > 0
        && lifecycleStatusCode(policy) == 0,
        "policy denial span attributes");

    auto failCapture = new LifecycleCapture;
    auto failSettings = OtelLifecycleOptions.init;
    failSettings.transport = &failCapture.call;
    auto failAdapter = new OtelLifecycle(failSettings);
    auto failingModel = new LifecycleScriptModel([Message.assistant("done")]);
    failingModel.ordinaryFailure = new Exception("secret-model-body");
    auto failOptions = new AgentOptions(failingModel);
    failOptions.lifecycle = &failAdapter.observeLifecycle;
    try {
        (new Agent(failOptions)).run(Session("session-1"), "go");
    } catch (Exception) {
    }
    auto failSpans = lifecycleTraceSpans(failCapture.endpoints,
        failCapture.bodies);
    auto failedRun = lifecycleSpansNamed(failSpans, "agent.run")[0];
    auto failedAttempt = lifecycleSpansNamed(failSpans, "model.attempt")[0];
    lifecycleCheck(lifecycleStatusCode(failedRun) == 2
        && lifecycleStatusMessage(failedRun) == "EXECUTION_INTERNAL"
        && lifecycleAttribute(lifecycleAttributesOf(failedRun),
            "praxo.outcome") == "failed",
        "failed run status mapping");
    lifecycleCheck(lifecycleStatusCode(failedAttempt) == 2
        && lifecycleStatusMessage(failedAttempt) == "AGENT_MODEL_FAILED",
        "failed attempt status mapping");
    auto failedMetrics = lifecycleMetrics(failCapture.endpoints,
        failCapture.bodies);
    bool sawFailedAttempt = false;
    foreach (metric; failedMetrics) {
        if (metric.name != "praxo.execution.attempts") continue;
        foreach (point; getArray(get(metric.metric, "sum"), "dataPoints")) {
            auto attributes = lifecycleAttributesOf(point);
            if (lifecycleAttribute(attributes, "kind") == "modelAttempt"
                    && lifecycleAttribute(attributes, "outcome") == "failed") {
                sawFailedAttempt = true;
            }
        }
    }
    lifecycleCheck(sawFailedAttempt, "failed attempt metric labels");
    foreach (body; failCapture.bodies) {
        lifecycleCheck(!lifecycleContainsSecret(body, "secret-model-body"),
            "failed span leaked raw error");
    }

    auto cancelCapture = new LifecycleCapture;
    auto cancelSettings = OtelLifecycleOptions.init;
    cancelSettings.transport = &cancelCapture.call;
    auto cancelAdapter = new OtelLifecycle(cancelSettings);
    auto cancelModel = new LifecycleScriptModel([Message.assistant("done")]);
    cancelModel.praxoFailure = new PraxoError("AGENT_CANCELLED", "cancelled");
    auto cancelOptions = new AgentOptions(cancelModel);
    cancelOptions.lifecycle = &cancelAdapter.observeLifecycle;
    try {
        (new Agent(cancelOptions)).run(Session("session-1"), "go");
    } catch (PraxoError) {
    }
    auto cancelSpans = lifecycleTraceSpans(cancelCapture.endpoints,
        cancelCapture.bodies);
    auto cancelledRun = lifecycleSpansNamed(cancelSpans, "agent.run")[0];
    lifecycleCheck(lifecycleStatusCode(cancelledRun) == 2
        && lifecycleStatusMessage(cancelledRun) == "AGENT_CANCELLED",
        "cancelled status mapping");
}

private void testNonBlockingFailureModeAndLabels() {
    auto badSettings = OtelLifecycleOptions.init;
    badSettings.mode = "legacy";
    bool modeRejected = false;
    try {
        new OtelLifecycle(badSettings);
    } catch (PraxoError error) {
        modeRejected = error.code == "AGENT_INVALID_OPTIONS"
            && lifecycleContainsSecret(error.msg,
                "lifecycle mode must be lifecycle-v1");
    }
    lifecycleCheck(modeRejected, "invalid lifecycle mode rejected");

    auto failing = new LifecycleCapture;
    failing.status = 503;
    failing.responseBody = "downstream unavailable";
    auto failSettings = OtelLifecycleOptions.init;
    failSettings.transport = &failing.call;
    auto failAdapter = new OtelLifecycle(failSettings);
    auto options = new AgentOptions(
        new LifecycleScriptModel([Message.assistant("done")]));
    options.lifecycle = &failAdapter.observeLifecycle;
    auto result = (new Agent(options)).run(Session("session-1"), "go");
    lifecycleCheck(result.output == "done",
        "export failure does not affect run");
    lifecycleCheck(failAdapter.exportErrors.length > 0
        && lifecycleContainsSecret(failAdapter.exportErrors[0], "503")
        && lifecycleContainsSecret(failAdapter.exportErrors[0], "downstream")
        && failAdapter.exportErrors[0].length <= 512,
        "bounded export error recorded");

    auto throwing = new LifecycleCapture;
    throwing.shouldThrow = true;
    auto throwSettings = OtelLifecycleOptions.init;
    throwSettings.transport = &throwing.call;
    auto throwAdapter = new OtelLifecycle(throwSettings);
    auto throwOptions = new AgentOptions(
        new LifecycleScriptModel([Message.assistant("done")]));
    throwOptions.lifecycle = &throwAdapter.observeLifecycle;
    lifecycleCheck((new Agent(throwOptions)).run(Session("session-1"), "go")
        .output == "done", "transport exception non-blocking");
    lifecycleCheck(throwAdapter.exportErrors.length > 0
        && lifecycleContainsSecret(throwAdapter.exportErrors[0], "transport"),
        "transport exception bounded error recorded");

    string[string] validLabels;
    validLabels["outcome"] = "completed";
    validLabels["code"] = "EXECUTION_INTERNAL";
    validLabels["category"] = "internal";
    validLabels["operation"] = "run.execute";
    validLabels["kind"] = LIFECYCLE_MODEL_ATTEMPT;
    auto projected = validateLifecycleMetricLabels(validLabels);
    lifecycleCheck(projected.length == 5, "bounded metric labels accepted");
    bool rejectedExtra = false;
    try {
        string[string] invalid;
        invalid["outcome"] = "completed";
        invalid["praxo.run.id"] = "run-1";
        validateLifecycleMetricLabels(invalid);
    } catch (PraxoError error) {
        rejectedExtra = error.code == "AGENT_INVALID_OPTIONS";
    }
    lifecycleCheck(rejectedExtra, "extra metric label rejected");
    bool rejectedEmpty = false;
    try {
        string[string] invalid;
        invalid["outcome"] = "";
        validateLifecycleMetricLabels(invalid);
    } catch (PraxoError error) {
        rejectedEmpty = error.code == "AGENT_INVALID_OPTIONS";
    }
    lifecycleCheck(rejectedEmpty, "empty metric label rejected");

    auto defaultCapture = new LifecycleCapture;
    auto defaultSettings = OtelLifecycleOptions.init;
    defaultSettings.transport = &defaultCapture.call;
    auto defaultAdapter = new OtelLifecycle(defaultSettings);
    auto defaultOptions = new AgentOptions(
        new LifecycleScriptModel([Message.assistant("done")]));
    defaultOptions.lifecycle = &defaultAdapter.observeLifecycle;
    (new Agent(defaultOptions)).run(Session("session-1"), "go");
    bool sawTraces = false;
    bool sawMetrics = false;
    foreach (endpoint; defaultCapture.endpoints) {
        if (endpoint == "http://127.0.0.1:4318/v1/traces") sawTraces = true;
        if (endpoint == "http://127.0.0.1:4318/v1/metrics") sawMetrics = true;
        lifecycleCheck(endpoint == "http://127.0.0.1:4318/v1/traces"
            || endpoint == "http://127.0.0.1:4318/v1/metrics",
            "default lifecycle endpoints");
    }
    lifecycleCheck(sawTraces && sawMetrics,
        "default traces and metrics endpoints used");
}

void runOtelLifecycleTests() {
    testOtelTopologyMetricsAndPrivacy();
    testCorrelationOptInAndStatusMapping();
    testNonBlockingFailureModeAndLabels();
    runOtelLifecycleAuxTests();
}
