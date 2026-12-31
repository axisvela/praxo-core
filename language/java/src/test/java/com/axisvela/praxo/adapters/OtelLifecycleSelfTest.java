package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.agent.Agent;
import com.axisvela.praxo.agent.AgentOptions;
import com.axisvela.praxo.agent.LifecycleEvent;
import com.axisvela.praxo.agent.LifecycleKind;
import com.axisvela.praxo.agent.LifecycleOutcome;
import com.axisvela.praxo.agent.LifecyclePhase;
import com.axisvela.praxo.agent.Session;
import com.axisvela.praxo.model.Message;
import com.axisvela.praxo.model.Model;
import com.axisvela.praxo.model.Response;
import com.axisvela.praxo.model.ToolCall;
import com.axisvela.praxo.policy.Decision;
import com.axisvela.praxo.tool.Registry;
import com.axisvela.praxo.tool.Tool;
import com.axisvela.praxo.util.Json;

import java.time.Instant;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

public final class OtelLifecycleSelfTest {
    private OtelLifecycleSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        recordsTopologyDurationsMetricsAndPrivacy();
        correlationOptInAndPolicyDenialStatus();
        linksPropagationAndValidation();
        modeAndNonBlockingExport();
        System.out.println("otel lifecycle ok");
    }

    private static void recordsTopologyDurationsMetricsAndPrivacy()
            throws Exception {
        List<OtelSink.HttpRequest> requests =
                Collections.synchronizedList(new ArrayList<>());
        OtelLifecycle.Options options = new OtelLifecycle.Options();
        options.endpoint = "http://otel.test/v1/traces";
        options.metricsEndpoint = "http://otel.test/v1/metrics";
        options.serviceName = "praxo-test";
        options.transport = request -> {
            requests.add(request);
            return new OtelSink.HttpResponse(200, "");
        };
        OtelLifecycle observer = new OtelLifecycle(options);
        runAgent(observer, true);

        List<Map<String, Object>> spans = traceSpans(requests);
        Map<String, List<Map<String, Object>>> byName = new HashMap<>();
        for (Map<String, Object> span : spans) {
            byName.computeIfAbsent((String) span.get("name"),
                    key -> new ArrayList<>()).add(span);
        }
        for (String name : List.of("agent.run", "policy.evaluate",
                "model.generate", "model.attempt", "tool.invoke",
                "tool.attempt")) {
            check(byName.containsKey(name), "missing span " + name);
        }
        Map<String, Object> run = byName.get("agent.run").get(0);
        Map<String, Object> modelAction = byName.get("model.generate").get(0);
        Map<String, Object> modelAttempt = byName.get("model.attempt").get(0);
        Map<String, Object> toolAction = byName.get("tool.invoke").get(0);
        Map<String, Object> toolAttempt = byName.get("tool.attempt").get(0);
        check(run.get("parentSpanId") == null, "root run has no parent");
        check(modelAction.get("parentSpanId").equals(run.get("spanId")),
                "model action parent");
        check(modelAttempt.get("parentSpanId").equals(modelAction.get("spanId")),
                "model attempt parent");
        check(toolAction.get("parentSpanId").equals(run.get("spanId")),
                "tool action parent");
        check(toolAttempt.get("parentSpanId").equals(toolAction.get("spanId")),
                "tool attempt parent");
        for (Map<String, Object> span : spans) {
            check(Long.parseLong((String) span.get("endTimeUnixNano"))
                            >= Long.parseLong((String) span.get("startTimeUnixNano")),
                    "negative duration");
            check(((String) span.get("traceId")).length() == 32,
                    "trace id shape");
            check(((String) span.get("spanId")).length() == 16,
                    "span id shape");
            Map<String, String> attrs = attributes(span);
            for (String key : List.of("praxo.session.id", "praxo.run.id",
                    "praxo.root_run.id", "praxo.action.id",
                    "praxo.attempt.id")) {
                check(!attrs.containsKey(key), "privacy leaked " + key);
            }
        }
        Map<String, String> runAttrs = attributes(run);
        check("completed".equals(runAttrs.get("praxo.outcome")), "run outcome");
        check("lifecycle-v1".equals(runAttrs.get("praxo.lifecycle.mode")),
                "lifecycle mode");
        check(statusCode(run) == 1, "completed status");
        String traceBody = Json.stringify(requests.get(0).body());
        check(!traceBody.contains("session-1"), "session id leaked");

        Map<String, Map<String, Object>> metrics = metricsByName(requests);
        check(metrics.containsKey("praxo.execution.runs"), "runs metric");
        check(metrics.containsKey("praxo.execution.run.duration"),
                "duration metric");
        check(metrics.containsKey("praxo.execution.attempts"),
                "attempts metric");
        check(!metrics.containsKey("praxo.execution.failures"),
                "legacy failure metric duplicated");
        Map<String, String> runLabels = metricLabels(metrics.get("praxo.execution.runs"));
        check("completed".equals(runLabels.get("outcome")), "run metric outcome");
        check(!runLabels.containsKey("run_id"), "run id metric label");
        Map<String, String> attemptLabels =
                metricLabels(metrics.get("praxo.execution.attempts"));
        check(attemptLabels.containsKey("kind")
                && attemptLabels.containsKey("outcome"), "attempt labels");
    }

    private static void correlationOptInAndPolicyDenialStatus()
            throws Exception {
        List<OtelSink.HttpRequest> requests =
                Collections.synchronizedList(new ArrayList<>());
        OtelLifecycle.Options options = new OtelLifecycle.Options();
        options.endpoint = "http://otel.test/v1/traces";
        options.metricsEndpoint = "http://otel.test/v1/metrics";
        options.includeCorrelationIds = true;
        options.transport = request -> {
            requests.add(request);
            return new OtelSink.HttpResponse(200, "");
        };
        OtelLifecycle observer = new OtelLifecycle(options);
        try {
            runAgent(observer, false);
            throw new AssertionError("expected policy denial");
        } catch (PraxoException error) {
            check("AGENT_POLICY_DENIED".equals(error.code), "denial code");
        }
        List<Map<String, Object>> spans = traceSpans(requests);
        Map<String, Object> run = findSpan(spans, "agent.run");
        Map<String, String> attrs = attributes(run);
        check("policy-denied".equals(attrs.get("praxo.outcome")),
                "denial outcome");
        check(!attrs.getOrDefault("praxo.run.id", "").isEmpty(),
                "opted-in run id");
        check("session-1".equals(attrs.get("praxo.session.id")),
                "opted-in session id");
        check(statusCode(run) == 0, "policy denial status is unset");
        boolean sawPolicy = false;
        for (Map<String, Object> span : spans) {
            if (!"policy.evaluate".equals(span.get("name"))) {
                continue;
            }
            sawPolicy = true;
            Map<String, String> policyAttrs = attributes(span);
            if ("policy-denied".equals(policyAttrs.get("praxo.outcome"))) {
                check("AGENT_POLICY_DENIED".equals(
                        policyAttrs.get("praxo.error.code")),
                        "policy error code");
            }
        }
        check(sawPolicy, "missing policy span");
        check(!metricsByName(requests).containsKey("praxo.execution.failures"),
                "legacy failure metric");
    }

    private static void linksPropagationAndValidation() {
        W3cPropagator propagator = new W3cPropagator();
        OtelLifecycle.SpanContext remote = new OtelLifecycle.SpanContext(
                "0123456789abcdef0123456789abcdef",
                "0123456789abcdef", "01", "vendor=value");
        Map<String, String> headers = propagator.inject(remote);
        check(headers.get("traceparent").equals(
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"),
                "traceparent encode");
        check("vendor=value".equals(headers.get("tracestate")),
                "tracestate encode");
        check(!headers.containsKey("baggage"), "baggage not injected");
        Map<String, String> inbound = new LinkedHashMap<>();
        inbound.put("Traceparent",
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00");
        inbound.put("Tracestate", "vendor=value");
        inbound.put("baggage", "tenant=secret");
        OtelLifecycle.SpanContext decoded = propagator.extract(inbound);
        check(decoded != null && !decoded.sampled()
                && decoded.traceId().equals(remote.traceId())
                && !decoded.traceState().isEmpty(), "decode observation");
        check(propagator.extract(Map.of("other", "x")) == null,
                "absent traceparent");
        expectInvalid(() -> propagator.extract(Map.of(
                "traceparent",
                "00-0123456789ABCDEF0123456789ABCDEF-0123456789abcdef-01")));
        expectInvalid(() -> propagator.extract(Map.of(
                "traceparent",
                "00-00000000000000000000000000000000-0123456789abcdef-01")));
        expectInvalid(() -> propagator.extract(Map.of(
                "traceparent",
                "00-0123456789abcdef0123456789abcdef-0000000000000000-01")));
        expectInvalid(() -> propagator.extract(Map.of(
                "traceparent",
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
                "tracestate", "vendor=one,vendor=two")));

        List<OtelSink.HttpRequest> requests =
                Collections.synchronizedList(new ArrayList<>());
        OtelLifecycle.Options options = new OtelLifecycle.Options();
        options.endpoint = "http://otel.test/v1/traces";
        options.metricsEndpoint = "http://otel.test/v1/metrics";
        options.parent = remote;
        options.links = event -> List.of(new OtelLifecycle.SpanLink(remote));
        options.transport = request -> {
            requests.add(request);
            return new OtelSink.HttpResponse(200, "");
        };
        OtelLifecycle observer = new OtelLifecycle(options);
        Instant start = Instant.now();
        observer.observeLifecycle(new LifecycleEvent(
                LifecycleKind.RUN, LifecyclePhase.START, "run-link",
                "run-link", "", "", "", "", start, null, null));
        observer.observeLifecycle(new LifecycleEvent(
                LifecycleKind.RUN, LifecyclePhase.END, "run-link",
                "run-link", "", "", "", "", start.plusMillis(2),
                LifecycleOutcome.COMPLETED, null));
        List<Map<String, Object>> spans = traceSpans(requests);
        check(spans.size() == 1, "single direct span");
        Map<String, Object> span = spans.get(0);
        check(remote.traceId().equals(span.get("traceId")),
                "run inherits incoming trace");
        check(remote.spanId().equals(span.get("parentSpanId")),
                "run inherits incoming parent");
        List<Object> links = Json.asArray(span.get("links"));
        check(links.size() == 1, "span link count");
        Map<String, Object> link = Json.asObject(links.get(0));
        check(remote.traceId().equals(link.get("traceId"))
                && remote.spanId().equals(link.get("spanId")),
                "span link identity");
    }

    private static void modeAndNonBlockingExport() {
        OtelLifecycle.Options invalid = new OtelLifecycle.Options();
        invalid.mode = "legacy";
        try {
            new OtelLifecycle(invalid);
            throw new AssertionError("expected invalid mode");
        } catch (PraxoException error) {
            check(error.getMessage().contains("lifecycle-v1"),
                    "mode error message");
        }
        OtelLifecycle.Options failing = new OtelLifecycle.Options();
        failing.transport = request -> {
            throw new IllegalStateException("collector down");
        };
        OtelLifecycle observer = new OtelLifecycle(failing);
        Instant now = Instant.now();
        observer.observeLifecycle(new LifecycleEvent(
                LifecycleKind.RUN, LifecyclePhase.START, "run-fail"));
        observer.observeLifecycle(new LifecycleEvent(
                LifecycleKind.RUN, LifecyclePhase.END, "run-fail",
                "run-fail", "", "", "", "", now.plusMillis(1),
                LifecycleOutcome.FAILED, null));
    }

    private static void runAgent(OtelLifecycle observer, boolean allow)
            throws Exception {
        AtomicInteger calls = new AtomicInteger();
        Model model = request -> {
            if (calls.incrementAndGet() == 1) {
                return Response.of(Message.assistant("", List.of(
                        new ToolCall("call-1", "echo", Map.of("value", "x")))));
            }
            return Response.of(Message.assistant("done", List.of()));
        };
        Registry tools = new Registry();
        tools.register(new Tool() {
            @Override
            public String name() {
                return "echo";
            }

            @Override
            public String description() {
                return "echo";
            }

            @Override
            public Object invoke(Map<String, Object> args) {
                return "ok";
            }
        });
        AgentOptions options = AgentOptions.legacy(model);
        options.policy = action -> allow
                ? Decision.allow("test") : Decision.deny("blocked");
        options.tools = tools;
        options.lifecycle = observer;
        new Agent(options).run(new Session("session-1"), "go");
    }

    private static List<Map<String, Object>> traceSpans(
            List<OtelSink.HttpRequest> requests) {
        List<Map<String, Object>> spans = new ArrayList<>();
        synchronized (requests) {
            for (OtelSink.HttpRequest request : requests) {
                if (!request.url().endsWith("/v1/traces")) {
                    continue;
                }
                Map<String, Object> payload = Json.object(request.body());
                Map<String, Object> resourceSpan = Json.asObject(
                        Json.asArray(payload.get("resourceSpans")).get(0));
                Map<String, Object> scopeSpan = Json.asObject(
                        Json.asArray(resourceSpan.get("scopeSpans")).get(0));
                for (Object item : Json.asArray(scopeSpan.get("spans"))) {
                    spans.add(Json.asObject(item));
                }
            }
        }
        return spans;
    }

    private static Map<String, Map<String, Object>> metricsByName(
            List<OtelSink.HttpRequest> requests) {
        Map<String, Map<String, Object>> out = new HashMap<>();
        synchronized (requests) {
            for (OtelSink.HttpRequest request : requests) {
                if (!request.url().endsWith("/v1/metrics")) {
                    continue;
                }
                Map<String, Object> payload = Json.object(request.body());
                Map<String, Object> resourceMetric = Json.asObject(
                        Json.asArray(payload.get("resourceMetrics")).get(0));
                Map<String, Object> scopeMetric = Json.asObject(
                        Json.asArray(resourceMetric.get("scopeMetrics")).get(0));
                for (Object item : Json.asArray(scopeMetric.get("metrics"))) {
                    Map<String, Object> metric = Json.asObject(item);
                    out.put((String) metric.get("name"), metric);
                }
            }
        }
        return out;
    }

    private static Map<String, String> metricLabels(
            Map<String, Object> metric) {
        Object container = metric.get("sum") != null
                ? metric.get("sum") : metric.get("histogram");
        Map<String, Object> data = Json.asObject(container);
        Map<String, Object> point = Json.asObject(
                Json.asArray(data.get("dataPoints")).get(0));
        Map<String, String> out = new HashMap<>();
        for (Object item : Json.asArray(point.get("attributes"))) {
            Map<String, Object> entry = Json.asObject(item);
            out.put((String) entry.get("key"),
                    (String) Json.asObject(entry.get("value")).get("stringValue"));
        }
        return out;
    }

    private static Map<String, String> attributes(Map<String, Object> span) {
        Map<String, String> out = new HashMap<>();
        for (Object item : Json.asArray(span.get("attributes"))) {
            Map<String, Object> entry = Json.asObject(item);
            out.put((String) entry.get("key"),
                    (String) Json.asObject(entry.get("value")).get("stringValue"));
        }
        return out;
    }

    private static int statusCode(Map<String, Object> span) {
        Map<String, Object> status = Json.asObject(span.get("status"));
        return Json.intValue(status.get("code"));
    }

    private static Map<String, Object> findSpan(
            List<Map<String, Object>> spans, String name) {
        for (Map<String, Object> span : spans) {
            if (name.equals(span.get("name"))) {
                return span;
            }
        }
        throw new AssertionError("missing span " + name);
    }

    private static void expectInvalid(Runnable action) {
        try {
            action.run();
            throw new AssertionError("expected invalid headers");
        } catch (PraxoException error) {
            check("AGENT_CORRELATION_INVALID".equals(error.code),
                    "invalid header code");
        }
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
