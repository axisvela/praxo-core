module lifecycle_otel_aux_tests;

import std.conv : to;
import praxo.agent : Agent, AgentOptions;
import praxo.errors : PraxoError;
import praxo.json : JSONValue, get, getArray, getString;
import praxo.lifecycle;
import praxo.models : Event, Message, Session;
import praxo.otel : OtelMetrics, OtelSink;
import praxo.otel_lifecycle;
import lifecycle_test_support;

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

private void testLinksPropagationAndParent() {
    auto capture = new LifecycleCapture;
    auto settings = OtelLifecycleOptions.init;
    settings.transport = &capture.call;
    settings.linkArray = [
        W3cSpanLink("11111111111111111111111111111111",
            "1111111111111111", "vendor=link"),
    ];
    settings.links = delegate W3cSpanLink[](LifecycleEvent event) {
        W3cSpanLink[] result;
        if (event.kind == LIFECYCLE_RUN) {
            result ~= W3cSpanLink("22222222222222222222222222222222",
                "2222222222222222", "");
        }
        return result;
    };
    auto adapter = new OtelLifecycle(settings);
    auto options = new AgentOptions(
        new LifecycleScriptModel([Message.assistant("done")]));
    options.lifecycle = &adapter.observeLifecycle;
    (new Agent(options)).run(Session("session-1"), "go");
    auto spans = lifecycleTraceSpans(capture.endpoints, capture.bodies);
    auto run = lifecycleSpansNamed(spans, "agent.run")[0];
    auto links = getArray(run, "links");
    lifecycleCheck(links.length == 2, "lifecycle links attached");
    bool sawArrayLink = false;
    bool sawDelegateLink = false;
    foreach (link; links) {
        if (getString(link, "traceId")
                == "11111111111111111111111111111111") {
            sawArrayLink = true;
        }
        if (getString(link, "traceId")
                == "22222222222222222222222222222222") {
            sawDelegateLink = true;
        }
    }
    lifecycleCheck(sawArrayLink && sawDelegateLink,
        "lifecycle link contents");
    auto modelSpan = lifecycleSpansNamed(spans, "model.generate")[0];
    auto modelLinks = getArray(modelSpan, "links");
    lifecycleCheck(modelLinks.length == 1
        && getString(modelLinks[0], "traceId")
        == "11111111111111111111111111111111",
        "array links and delegate links scoped per event");

    auto propagator = newW3CPropagator();
    auto remote = W3cSpanContext(
        "0123456789abcdef0123456789abcdef", "0123456789abcdef", "01",
        "vendor=value,other=two");
    auto headers = propagator.inject(remote);
    lifecycleCheck(headers["traceparent"]
        == "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"
        && headers["tracestate"] == "vendor=value,other=two",
        "W3C inject headers");
    lifecycleCheck(("baggage" in headers) is null,
        "W3C inject excludes baggage");
    string[string] incoming = headers.dup;
    incoming["baggage"] = "tenant=secret";
    auto extracted = propagator.extract(incoming);
    lifecycleCheck(extracted.traceId == remote.traceId
        && extracted.spanId == remote.spanId
        && extracted.flags == "01"
        && extracted.traceState == "vendor=value,other=two",
        "W3C extract values");
    string[string] emptyHeaders;
    auto emptyContext = propagator.extract(emptyHeaders);
    lifecycleCheck(emptyContext.traceId.length == 0,
        "W3C extract missing traceparent");
    expectInvalidExtract(propagator, [
        "traceparent": "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01",
    ], "W3C rejects uppercase trace id");
    expectInvalidExtract(propagator, [
        "traceparent": "00-00000000000000000000000000000000-0123456789abcdef-01",
    ], "W3C rejects zero trace id");
    expectInvalidExtract(propagator, [
        "traceparent": "00-0123456789abcdef0123456789abcdef-0000000000000000-01",
    ], "W3C rejects zero span id");
    expectInvalidExtract(propagator, [
        "traceparent": "01-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
    ], "W3C rejects non-00 version");
    expectInvalidExtract(propagator, [
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01\n",
    ], "W3C rejects control characters");
    expectInvalidExtract(propagator, [
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        "tracestate": "vendor=one,vendor=two",
    ], "W3C rejects duplicate tracestate keys");
    expectInvalidExtract(propagator, [
        "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        "tracestate": "vendor=one\tbad",
    ], "W3C rejects tracestate control characters");
    bool invalidInject = false;
    try {
        formatTraceParent("0123456789ABCDEF0123456789ABCDEF",
            "0123456789abcdef", "01");
    } catch (InvalidTraceParentError) {
        invalidInject = true;
    }
    lifecycleCheck(invalidInject, "W3C inject rejects invalid ids");

    long tick = 1_000_000_000L;
    auto clockCapture = new LifecycleCapture;
    auto clockSettings = OtelLifecycleOptions.init;
    clockSettings.transport = &clockCapture.call;
    clockSettings.clock = delegate long() {
        tick += 10;
        return tick;
    };
    clockSettings.parent = W3cSpanContext(
        "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "bbbbbbbbbbbbbbbb", "01", "");
    auto clockAdapter = new OtelLifecycle(clockSettings);
    LifecycleEvent start;
    start.kind = LIFECYCLE_RUN;
    start.phase = LIFECYCLE_START;
    start.runId = "manual-run";
    start.rootRunId = "manual-run";
    start.sessionId = "manual-session";
    clockAdapter.observeLifecycle(start);
    LifecycleEvent finish;
    finish.kind = LIFECYCLE_RUN;
    finish.phase = LIFECYCLE_END;
    finish.runId = "manual-run";
    finish.rootRunId = "manual-run";
    finish.sessionId = "manual-session";
    finish.outcome = LIFECYCLE_OUTCOME_COMPLETED;
    clockAdapter.observeLifecycle(finish);
    auto clockSpans = lifecycleTraceSpans(clockCapture.endpoints,
        clockCapture.bodies);
    auto manualRun = lifecycleSpansNamed(clockSpans, "agent.run")[0];
    lifecycleCheck(getString(manualRun, "traceId")
        == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        && lifecycleString(manualRun, "parentSpanId") == "bbbbbbbbbbbbbbbb",
        "direct parent span context inherited");
    lifecycleCheck(lifecycleString(manualRun, "endTimeUnixNano").to!long
        >= lifecycleString(manualRun, "startTimeUnixNano").to!long,
        "clock timestamps non-negative duration");
}

private void testLegacySinkUnchanged() {
    auto traceCapture = new LifecycleCapture;
    auto sink = new OtelSink("http://127.0.0.1:4318/v1/traces",
        "praxo-core", null, &traceCapture.call);
    sink.emit(Event("run.started", "s1", "r1"));
    auto spans = lifecycleTraceSpans(traceCapture.endpoints,
        traceCapture.bodies);
    lifecycleCheck(spans.length == 1
        && getString(spans[0], "name") == "praxo.run.started",
        "legacy OtelSink span projection unchanged");

    auto metricCapture = new LifecycleCapture;
    auto metrics = new OtelMetrics("http://127.0.0.1:4318/v1/metrics",
        "praxo-core", &metricCapture.call);
    string[string] labels;
    labels["code"] = "AGENT_MAX_STEPS";
    labels["category"] = "resource";
    labels["operation"] = "run.execute";
    metrics.recordFailure(labels);
    auto records = lifecycleMetrics(metricCapture.endpoints,
        metricCapture.bodies);
    lifecycleCheck(records.length == 1
        && records[0].name == "praxo.execution.failures",
        "legacy OtelMetrics failure projection unchanged");
}

void runOtelLifecycleAuxTests() {
    testLinksPropagationAndParent();
    testLegacySinkUnchanged();
}
