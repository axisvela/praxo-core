package com.axisvela.praxo.adapters;

import com.axisvela.praxo.event.Event;
import com.axisvela.praxo.util.Json;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

public final class OtelSinkSelfTest {
    private OtelSinkSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        List<OtelSink.HttpRequest> calls = new ArrayList<>();
        OtelSink.Transport capture = request -> {
            calls.add(request);
            return new OtelSink.HttpResponse(200, "");
        };
        OtelSink sink = new OtelSink(
                "http://otel.test/v1/traces",
                "praxo-test",
                capture,
                List.of("name"),
                true);
        sink.emit(event());

        check(calls.size() == 1, "single request");
        OtelSink.HttpRequest request = calls.get(0);
        check(request.method().equals("POST"), "method");
        check(request.url().equals("http://otel.test/v1/traces"), "url");
        check(request.headers().get("content-type").equals("application/json"),
                "content type");
        Map<String, Object> payload = Json.object(request.body());
        List<Object> resourceSpans =
                Json.asArray(payload.get("resourceSpans"));
        Map<String, Object> resourceSpan =
                Json.asObject(resourceSpans.get(0));
        Map<String, Object> resource =
                Json.asObject(resourceSpan.get("resource"));
        List<Object> resourceAttributes =
                Json.asArray(resource.get("attributes"));
        Map<String, Object> service =
                Json.asObject(resourceAttributes.get(0));
        Map<String, Object> serviceValue =
                Json.asObject(service.get("value"));
        check(serviceValue.get("stringValue").equals("praxo-test"),
                "service name");

        Map<String, Object> scopeSpan =
                Json.asObject(Json.asArray(resourceSpan.get("scopeSpans")).get(0));
        Map<String, Object> span =
                Json.asObject(Json.asArray(scopeSpan.get("spans")).get(0));
        check(span.get("name").equals("praxo.tool.call"), "span name");
        check(((String) span.get("traceId")).length() == 32, "trace id");
        check(((String) span.get("spanId")).length() == 16, "span id");
        check(span.get("startTimeUnixNano").equals(span.get("endTimeUnixNano")),
                "timestamps");
        Map<String, String> attributes = new LinkedHashMap<>();
        for (Object item : Json.asArray(span.get("attributes"))) {
            Map<String, Object> entry = Json.asObject(item);
            attributes.put((String) entry.get("key"),
                    (String) Json.asObject(entry.get("value")).get("stringValue"));
        }
        check(attributes.get("praxo.event.type").equals("tool.call"),
                "event type");
        check(attributes.get("praxo.session.id").equals("s1"),
                "session id");
        check(attributes.get("praxo.run.id").equals("run-123"), "run id");
        check(attributes.get("praxo.event.data.name").equals("echo"),
                "allowed data");
        check(!attributes.containsKey("praxo.event.data.secret"),
                "data excluded by default");

        List<OtelSink.HttpRequest> defaultCalls = new ArrayList<>();
        OtelSink defaultSink = new OtelSink(
                "http://otel.test/v1/traces",
                "praxo-test",
                defaultRequest -> {
                    defaultCalls.add(defaultRequest);
                    return new OtelSink.HttpResponse(200, "");
                },
                List.of());
        defaultSink.emit(event());
        Map<String, Object> defaultPayload = Json.object(defaultCalls.get(0).body());
        Map<String, Object> defaultSpan = Json.asObject(Json.asArray(
                Json.asObject(Json.asArray(
                        Json.asObject(Json.asArray(
                                defaultPayload.get("resourceSpans")).get(0))
                                .get("scopeSpans")).get(0))
                        .get("spans")).get(0));
        for (Object item : Json.asArray(defaultSpan.get("attributes"))) {
            String key = (String) Json.asObject(item).get("key");
            check(!key.equals("praxo.session.id") && !key.equals("praxo.run.id"),
                    "correlation ids omitted by default");
        }

        sink.emit(event());
        Map<String, Object> second = Json.object(calls.get(1).body());
        Map<String, Object> secondResourceSpan = Json.asObject(
                Json.asArray(second.get("resourceSpans")).get(0));
        Map<String, Object> secondScopeSpan = Json.asObject(
                Json.asArray(secondResourceSpan.get("scopeSpans")).get(0));
        Map<String, Object> secondSpan = Json.asObject(
                Json.asArray(secondScopeSpan.get("spans")).get(0));
        check(span.get("traceId").equals(secondSpan.get("traceId")),
                "deterministic trace id");
        check(span.get("spanId").equals(secondSpan.get("spanId")),
                "deterministic span id");

        OtelSink failing = new OtelSink(
                "http://otel.test/v1/traces",
                "praxo-test",
                value -> new OtelSink.HttpResponse(503, "down"),
                List.of());
        try {
            failing.emit(event());
            throw new AssertionError("expected non-2xx error");
        } catch (IllegalStateException error) {
            check(error.getMessage().contains("503"), "error status");
        }

        List<OtelSink.HttpRequest> metricCalls = new ArrayList<>();
        OtelMetrics metrics = new OtelMetrics(
                "http://otel.test/v1/metrics",
                "praxo-test",
                value -> {
                    metricCalls.add(value);
                    return new OtelSink.HttpResponse(200, "");
                });
        metrics.recordFailure(Map.of(
                "code", "AGENT_MAX_STEPS",
                "category", "resource",
                "operation", "run.execute"));
        check(metricCalls.size() == 1, "metrics single request");
        OtelSink.HttpRequest metricRequest = metricCalls.get(0);
        check(metricRequest.url().equals("http://otel.test/v1/metrics"),
                "metrics url");
        Map<String, Object> metricPayload = Json.object(metricRequest.body());
        Map<String, Object> resourceMetric = Json.asObject(
                Json.asArray(metricPayload.get("resourceMetrics")).get(0));
        Map<String, Object> metricResource = Json.asObject(
                resourceMetric.get("resource"));
        check(Json.asObject(Json.asArray(
                metricResource.get("attributes")).get(0))
                .get("key").equals("service.name"), "metrics service key");
        Map<String, Object> metricScope = Json.asObject(
                Json.asArray(resourceMetric.get("scopeMetrics")).get(0));
        Map<String, Object> metric = Json.asObject(
                Json.asArray(metricScope.get("metrics")).get(0));
        check(metric.get("name").equals("praxo.execution.failures"),
                "metric name");
        Map<String, Object> sum = Json.asObject(metric.get("sum"));
        Map<String, Object> point = Json.asObject(
                Json.asArray(sum.get("dataPoints")).get(0));
        Map<String, String> metricAttributes = new LinkedHashMap<>();
        for (Object item : Json.asArray(point.get("attributes"))) {
            Map<String, Object> entry = Json.asObject(item);
            metricAttributes.put((String) entry.get("key"),
                    (String) Json.asObject(entry.get("value"))
                            .get("stringValue"));
        }
        check(metricAttributes.equals(Map.of(
                "code", "AGENT_MAX_STEPS",
                "category", "resource",
                "operation", "run.execute")), "bounded metric labels");
        check("1".equals(point.get("asInt")), "metric increment");
        check(Boolean.TRUE.equals(sum.get("isMonotonic")), "metric monotonic");

        List<OtelSink.HttpRequest> rejectedCalls = new ArrayList<>();
        OtelMetrics rejectingMetrics = new OtelMetrics(
                "http://otel.test/v1/metrics",
                "praxo-test",
                value -> {
                    rejectedCalls.add(value);
                    return new OtelSink.HttpResponse(200, "");
                });
        try {
            rejectingMetrics.recordFailure(Map.of(
                    "code", "AGENT_MAX_STEPS",
                    "category", "resource",
                    "operation", "run.execute",
                    "run_id", "run-123"));
            throw new AssertionError("expected unbounded metric label rejection");
        } catch (com.axisvela.praxo.PraxoException error) {
            check("AGENT_INVALID_OPTIONS".equals(error.code),
                    "unbounded metric rejection code");
        }
        check(rejectedCalls.isEmpty(), "no metric request after rejection");

        OtelMetrics failingMetrics = new OtelMetrics(
                "http://otel.test/v1/metrics",
                "praxo-test",
                value -> new OtelSink.HttpResponse(503, "down"));
        try {
            failingMetrics.recordFailure(Map.of(
                    "code", "AGENT_MAX_STEPS",
                    "category", "resource",
                    "operation", "run.execute"));
            throw new AssertionError("expected metrics non-2xx error");
        } catch (IllegalStateException error) {
            check(error.getMessage().contains("503"), "metrics error status");
        }
        testDefaultTransportsRefuseRedirects();
        System.out.println("otel sink ok");
    }

    private static void testDefaultTransportsRefuseRedirects() throws Exception {
        AtomicBoolean targetHit = new AtomicBoolean();
        HttpServer server = HttpServer.create(
                new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/v1/traces", exchange -> redirect(exchange));
        server.createContext("/v1/metrics", exchange -> redirect(exchange));
        server.createContext("/target", exchange -> {
            exchange.getRequestBody().readAllBytes();
            targetHit.set(true);
            respond(exchange, 200, "");
        });
        server.start();
        try {
            String base = "http://127.0.0.1:" + server.getAddress().getPort();
            OtelSink sink = new OtelSink(base + "/v1/traces", null);
            try {
                sink.emit(event());
                throw new AssertionError("expected redirect refusal");
            } catch (IllegalStateException error) {
                check(error.getMessage().contains("302"), "otel redirect status");
            }
            OtelMetrics metrics = new OtelMetrics(base + "/v1/metrics", null);
            try {
                metrics.recordFailure(Map.of(
                        "code", "AGENT_MAX_STEPS",
                        "category", "resource",
                        "operation", "run.execute"));
                throw new AssertionError("expected metrics redirect refusal");
            } catch (IllegalStateException error) {
                check(error.getMessage().contains("302"),
                        "otel metrics redirect status");
            }
            check(!targetHit.get(), "otel redirect target not followed");
        } finally {
            server.stop(0);
        }
    }

    private static void redirect(HttpExchange exchange) throws IOException {
        exchange.getRequestBody().readAllBytes();
        exchange.getResponseHeaders().add("Location", "/target");
        respond(exchange, 302, "");
    }

    private static void respond(
            HttpExchange exchange, int status, String body) throws IOException {
        byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
        exchange.sendResponseHeaders(status, bytes.length);
        try (OutputStream output = exchange.getResponseBody()) {
            output.write(bytes);
        }
    }

    private static Event event() {
        Map<String, Object> data = new LinkedHashMap<>();
        data.put("name", "echo");
        data.put("secret", "hidden");
        return new Event(
                "tool.call", "s1", "run-123", data, "2026-11-10T07:00:00Z");
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
