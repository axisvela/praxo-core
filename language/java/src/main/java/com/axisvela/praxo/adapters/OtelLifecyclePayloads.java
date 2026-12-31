package com.axisvela.praxo.adapters;

import com.axisvela.praxo.agent.LifecycleError;
import com.axisvela.praxo.agent.LifecycleEvent;
import com.axisvela.praxo.agent.LifecycleOutcome;

import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

final class OtelLifecyclePayloads {
    private OtelLifecyclePayloads() {
    }

    static String nanos(Instant instant) {
        long value = instant.getEpochSecond() * 1_000_000_000L
                + instant.getNano();
        return Long.toUnsignedString(value);
    }

    static Map<String, Object> attribute(String key, String value) {
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("key", key);
        Map<String, Object> wrapped = new LinkedHashMap<>();
        wrapped.put("stringValue", value == null ? "" : value);
        out.put("value", wrapped);
        return out;
    }

    static void addIfPresent(
            List<Map<String, Object>> attributes, String key, String value) {
        if (value != null && !value.isEmpty()) {
            attributes.add(attribute(key, value));
        }
    }

    static Map<String, Object> tracePayload(
            String serviceName, Map<String, Object> span) {
        Map<String, Object> scope = new LinkedHashMap<>();
        scope.put("name", "praxo-core");
        Map<String, Object> scopeSpan = new LinkedHashMap<>();
        scopeSpan.put("scope", scope);
        scopeSpan.put("spans", List.of(span));
        Map<String, Object> resource = new LinkedHashMap<>();
        resource.put("attributes",
                List.of(attribute("service.name", serviceName)));
        Map<String, Object> resourceSpan = new LinkedHashMap<>();
        resourceSpan.put("resource", resource);
        resourceSpan.put("scopeSpans", List.of(scopeSpan));
        Map<String, Object> root = new LinkedHashMap<>();
        root.put("resourceSpans", List.of(resourceSpan));
        return root;
    }

    static Map<String, Object> metricsPayload(
            String serviceName, List<Map<String, Object>> metrics) {
        Map<String, Object> scope = new LinkedHashMap<>();
        scope.put("name", "praxo-core");
        Map<String, Object> scopeMetric = new LinkedHashMap<>();
        scopeMetric.put("scope", scope);
        scopeMetric.put("metrics", metrics);
        Map<String, Object> resource = new LinkedHashMap<>();
        resource.put("attributes",
                List.of(attribute("service.name", serviceName)));
        Map<String, Object> resourceMetric = new LinkedHashMap<>();
        resourceMetric.put("resource", resource);
        resourceMetric.put("scopeMetrics", List.of(scopeMetric));
        Map<String, Object> root = new LinkedHashMap<>();
        root.put("resourceMetrics", List.of(resourceMetric));
        return root;
    }

    static List<Map<String, Object>> runMetricLabels(LifecycleEvent event) {
        LifecycleOutcome outcome = outcome(event);
        List<Map<String, Object>> labels = new ArrayList<>();
        labels.add(attribute("outcome", outcome.wire()));
        LifecycleError error = event.error();
        if (error != null) {
            addIfPresent(labels, "code", error.code());
            addIfPresent(labels, "category", error.category());
            addIfPresent(labels, "operation", error.operation());
        }
        return labels;
    }

    static Map<String, Object> runMetricsPayload(
            String serviceName,
            Instant startedAt,
            Instant endedAt,
            LifecycleEvent event) {
        List<Map<String, Object>> labels = runMetricLabels(event);
        String endStamp = nanos(endedAt);
        String startStamp = nanos(startedAt);
        double seconds = Math.max(0.0,
                Duration.between(startedAt, endedAt).toNanos()
                        / 1_000_000_000.0);

        Map<String, Object> runPoint = new LinkedHashMap<>();
        runPoint.put("attributes", labels);
        runPoint.put("startTimeUnixNano", endStamp);
        runPoint.put("timeUnixNano", endStamp);
        runPoint.put("asInt", "1");
        Map<String, Object> runSum = new LinkedHashMap<>();
        runSum.put("dataPoints", List.of(runPoint));
        runSum.put("aggregationTemporality", 2);
        runSum.put("isMonotonic", true);
        Map<String, Object> runsMetric = new LinkedHashMap<>();
        runsMetric.put("name", "praxo.execution.runs");
        runsMetric.put("description",
                "Execution runs with bounded lifecycle outcome labels");
        runsMetric.put("unit", "{run}");
        runsMetric.put("sum", runSum);

        Map<String, Object> durationPoint = new LinkedHashMap<>();
        durationPoint.put("attributes", labels);
        durationPoint.put("startTimeUnixNano", startStamp);
        durationPoint.put("timeUnixNano", endStamp);
        durationPoint.put("count", "1");
        durationPoint.put("sum", seconds);
        durationPoint.put("min", seconds);
        durationPoint.put("max", seconds);
        durationPoint.put("bucketCounts", List.of("1"));
        durationPoint.put("explicitBounds", List.of());
        Map<String, Object> durationHistogram = new LinkedHashMap<>();
        durationHistogram.put("dataPoints", List.of(durationPoint));
        durationHistogram.put("aggregationTemporality", 2);
        Map<String, Object> durationMetric = new LinkedHashMap<>();
        durationMetric.put("name", "praxo.execution.run.duration");
        durationMetric.put("description",
                "Execution run duration with bounded lifecycle outcome labels");
        durationMetric.put("unit", "s");
        durationMetric.put("histogram", durationHistogram);

        return metricsPayload(
                serviceName, List.of(runsMetric, durationMetric));
    }

    static Map<String, Object> attemptMetricPayload(
            String serviceName, LifecycleEvent event) {
        LifecycleOutcome outcome = outcome(event);
        List<Map<String, Object>> labels = new ArrayList<>();
        labels.add(attribute("kind", event.kind().wire()));
        labels.add(attribute("outcome", outcome.wire()));
        Instant now = event.at() == null ? Instant.now() : event.at();
        String stamp = nanos(now);
        Map<String, Object> point = new LinkedHashMap<>();
        point.put("attributes", labels);
        point.put("startTimeUnixNano", stamp);
        point.put("timeUnixNano", stamp);
        point.put("asInt", "1");
        Map<String, Object> sum = new LinkedHashMap<>();
        sum.put("dataPoints", List.of(point));
        sum.put("aggregationTemporality", 2);
        sum.put("isMonotonic", true);
        Map<String, Object> metric = new LinkedHashMap<>();
        metric.put("name", "praxo.execution.attempts");
        metric.put("description",
                "Execution model and tool attempts with bounded labels");
        metric.put("unit", "{attempt}");
        metric.put("sum", sum);
        return metricsPayload(serviceName, List.of(metric));
    }

    static LifecycleOutcome outcome(LifecycleEvent event) {
        return event.outcome() == null
                ? LifecycleOutcome.UNKNOWN : event.outcome();
    }
}
