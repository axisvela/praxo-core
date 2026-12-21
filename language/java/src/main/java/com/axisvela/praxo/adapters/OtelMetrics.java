package com.axisvela.praxo.adapters;

import com.axisvela.praxo.ExecutionMetricLabels;
import com.axisvela.praxo.util.Json;

import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

public final class OtelMetrics {
    private final String endpoint;
    private final String serviceName;
    private final OtelSink.Transport transport;

    public OtelMetrics() {
        this("http://127.0.0.1:4318/v1/metrics", "praxo-core", null);
    }

    public OtelMetrics(String endpoint, OtelSink.Transport transport) {
        this(endpoint, "praxo-core", transport);
    }

    public OtelMetrics(
            String endpoint,
            String serviceName,
            OtelSink.Transport transport) {
        this.endpoint = endpoint == null || endpoint.isEmpty()
                ? "http://127.0.0.1:4318/v1/metrics" : endpoint;
        this.serviceName = serviceName == null || serviceName.isEmpty()
                ? "praxo-core" : serviceName;
        this.transport = transport == null ? OtelSink::post : transport;
    }

    public void recordFailure(Map<String, String> labels) throws Exception {
        Map<String, String> bounded = ExecutionMetricLabels.project(labels);
        OtelSink.HttpRequest request = new OtelSink.HttpRequest(
                "POST",
                endpoint,
                Map.of("content-type", "application/json"),
                Json.stringify(payload(bounded)));
        OtelSink.HttpResponse response = transport.send(request);
        if (response.status() < 200 || response.status() >= 300) {
            String text = response.body() == null ? "" : response.body();
            if (text.length() > 512) {
                text = text.substring(0, 512);
            }
            throw new IllegalStateException(
                    "otel: HTTP " + response.status() + ": " + text.strip());
        }
    }

    private Map<String, Object> payload(Map<String, String> labels) {
        Instant now = Instant.now();
        long nanos = now.getEpochSecond() * 1_000_000_000L + now.getNano();
        String stamp = Long.toUnsignedString(nanos);
        List<Map<String, Object>> attributes = new ArrayList<>();
        attributes.add(attribute("code", labels.get("code")));
        attributes.add(attribute("category", labels.get("category")));
        attributes.add(attribute("operation", labels.get("operation")));

        Map<String, Object> point = new LinkedHashMap<>();
        point.put("attributes", attributes);
        point.put("startTimeUnixNano", stamp);
        point.put("timeUnixNano", stamp);
        point.put("asInt", "1");

        Map<String, Object> sum = new LinkedHashMap<>();
        sum.put("dataPoints", List.of(point));
        sum.put("aggregationTemporality", 2);
        sum.put("isMonotonic", true);

        Map<String, Object> metric = new LinkedHashMap<>();
        metric.put("name", "praxo.execution.failures");
        metric.put("description",
                "Execution failures with bounded classification labels");
        metric.put("unit", "{failure}");
        metric.put("sum", sum);

        Map<String, Object> metricScope = new LinkedHashMap<>();
        metricScope.put("scope", Map.of("name", "praxo-core"));
        metricScope.put("metrics", List.of(metric));

        Map<String, Object> resource = new LinkedHashMap<>();
        resource.put("attributes",
                List.of(attribute("service.name", serviceName)));
        Map<String, Object> resourceMetric = new LinkedHashMap<>();
        resourceMetric.put("resource", resource);
        resourceMetric.put("scopeMetrics", List.of(metricScope));

        Map<String, Object> root = new LinkedHashMap<>();
        root.put("resourceMetrics", List.of(resourceMetric));
        return root;
    }

    private static Map<String, Object> attribute(String key, String value) {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("key", key);
        Map<String, Object> wrapped = new LinkedHashMap<>();
        wrapped.put("stringValue", value);
        out.put("value", wrapped);
        return out;
    }
}
