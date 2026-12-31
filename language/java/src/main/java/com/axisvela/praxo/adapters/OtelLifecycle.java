package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.agent.LifecycleError;
import com.axisvela.praxo.agent.LifecycleEvent;
import com.axisvela.praxo.agent.LifecycleKind;
import com.axisvela.praxo.agent.LifecycleObserver;
import com.axisvela.praxo.agent.LifecycleOutcome;
import com.axisvela.praxo.agent.LifecyclePhase;
import com.axisvela.praxo.util.Json;

import java.security.SecureRandom;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Function;

public final class OtelLifecycle implements LifecycleObserver {
    public static final String MODE = "lifecycle-v1";
    public static final String LIFECYCLE_V1 = MODE;
    private static final String DEFAULT_ENDPOINT =
            "http://127.0.0.1:4318/v1/traces";
    private static final String DEFAULT_METRICS_ENDPOINT =
            "http://127.0.0.1:4318/v1/metrics";
    private static final SecureRandom RANDOM = new SecureRandom();

    public record SpanContext(
            String traceId,
            String spanId,
            String flags,
            String traceState) {
        public SpanContext(String traceId, String spanId) {
            this(traceId, spanId, "01", "");
        }

        public boolean sampled() {
            String value = flags == null || flags.isEmpty() ? "00" : flags;
            char last = value.charAt(value.length() - 1);
            int digit = last >= '0' && last <= '9'
                    ? last - '0' : last - 'a' + 10;
            return (digit & 1) == 1;
        }
    }

    public record SpanLink(SpanContext context) {
        public SpanLink(String traceId, String spanId) {
            this(new SpanContext(traceId, spanId));
        }
    }

    public static final class Options {
        public String mode = MODE;
        public String endpoint = DEFAULT_ENDPOINT;
        public String metricsEndpoint = DEFAULT_METRICS_ENDPOINT;
        public String serviceName = "praxo-core";
        public OtelSink.Transport transport;
        public boolean includeCorrelationIds;
        public boolean emitMetrics = true;
        public SpanContext parent;
        public Function<LifecycleEvent, List<SpanLink>> links;
    }

    private record SpanKey(
            LifecycleKind kind,
            String runId,
            String actionId,
            String attemptId) {
    }

    private record ActiveSpan(
            String traceId,
            String spanId,
            String parentSpanId,
            Instant startedAt,
            LifecycleEvent startEvent,
            List<SpanLink> links) {
    }

    private final String endpoint;
    private final String metricsEndpoint;
    private final String serviceName;
    private final OtelSink.Transport transport;
    private final boolean includeCorrelationIds;
    private final boolean emitMetrics;
    private final SpanContext parent;
    private final Function<LifecycleEvent, List<SpanLink>> links;
    private final Map<SpanKey, ActiveSpan> active = new HashMap<>();

    public OtelLifecycle() {
        this(new Options());
    }

    public OtelLifecycle(OtelSink.Transport transport) {
        this(optionsWithTransport(transport));
    }

    public OtelLifecycle(String endpoint, OtelSink.Transport transport) {
        this(options(endpoint, deriveMetricsEndpoint(endpoint), "praxo-core",
                transport));
    }

    public OtelLifecycle(
            String endpoint,
            String metricsEndpoint,
            OtelSink.Transport transport) {
        this(options(endpoint, metricsEndpoint, "praxo-core", transport));
    }

    public OtelLifecycle(
            String endpoint,
            String metricsEndpoint,
            String serviceName,
            OtelSink.Transport transport) {
        this(options(endpoint, metricsEndpoint, serviceName, transport));
    }

    public OtelLifecycle(Options options) {
        if (options == null) {
            throw new IllegalArgumentException("otel: lifecycle options required");
        }
        String mode = options.mode == null || options.mode.isEmpty()
                ? MODE : options.mode;
        if (!MODE.equals(mode)) {
            throw new PraxoException(
                    "AGENT_INVALID_OPTIONS",
                    "otel: lifecycle mode must be lifecycle-v1");
        }
        endpoint = options.endpoint == null || options.endpoint.isEmpty()
                ? DEFAULT_ENDPOINT : options.endpoint;
        metricsEndpoint = options.metricsEndpoint == null
                || options.metricsEndpoint.isEmpty()
                ? deriveMetricsEndpoint(endpoint) : options.metricsEndpoint;
        serviceName = options.serviceName == null
                || options.serviceName.isEmpty()
                ? "praxo-core" : options.serviceName;
        transport = options.transport == null
                ? OtelSink::post : options.transport;
        includeCorrelationIds = options.includeCorrelationIds;
        emitMetrics = options.emitMetrics;
        parent = options.parent;
        links = options.links;
    }

    @Override
    public void observeLifecycle(LifecycleEvent event) {
        if (event == null || event.kind() == null || event.phase() == null) {
            return;
        }
        if (event.phase() == LifecyclePhase.START) {
            start(event);
        } else if (event.phase() == LifecyclePhase.END) {
            end(event);
        }
    }

    private static Options optionsWithTransport(OtelSink.Transport transport) {
        Options options = new Options();
        options.transport = transport;
        return options;
    }

    private static Options options(
            String endpoint,
            String metricsEndpoint,
            String serviceName,
            OtelSink.Transport transport) {
        Options options = new Options();
        options.endpoint = endpoint;
        options.metricsEndpoint = metricsEndpoint;
        options.serviceName = serviceName;
        options.transport = transport;
        return options;
    }

    private static String deriveMetricsEndpoint(String endpoint) {
        if (endpoint != null && endpoint.endsWith("/v1/traces")) {
            return endpoint.substring(0, endpoint.length() - "/v1/traces".length())
                    + "/v1/metrics";
        }
        return DEFAULT_METRICS_ENDPOINT;
    }

    private void start(LifecycleEvent event) {
        SpanKey key = spanKey(event);
        Instant startedAt = event.at() == null ? Instant.now() : event.at();
        SpanContext parentContext = parentFor(key, event);
        boolean validParent = validContext(parentContext);
        String traceId = validParent
                ? parentContext.traceId() : randomHex(16);
        String spanId = randomHex(8);
        String parentSpanId = validParent ? parentContext.spanId() : "";
        List<SpanLink> spanLinks = List.of();
        if (links != null) {
            try {
                List<SpanLink> computed = links.apply(event);
                if (computed != null) {
                    spanLinks = List.copyOf(computed);
                }
            } catch (RuntimeException ignored) {
                spanLinks = List.of();
            }
        }
        ActiveSpan activeSpan = new ActiveSpan(
                traceId, spanId, parentSpanId, startedAt, event, spanLinks);
        synchronized (active) {
            active.put(key, activeSpan);
        }
    }

    private void end(LifecycleEvent event) {
        SpanKey key = spanKey(event);
        ActiveSpan span;
        synchronized (active) {
            span = active.remove(key);
        }
        if (span == null) {
            return;
        }
        Instant endedAt = event.at() == null ? Instant.now() : event.at();
        if (endedAt.isBefore(span.startedAt())) {
            endedAt = span.startedAt();
        }
        send(endpoint, spanPayload(span, event, endedAt));
        if (!emitMetrics) {
            return;
        }
        if (event.kind() == LifecycleKind.RUN) {
            send(metricsEndpoint, OtelLifecyclePayloads.runMetricsPayload(
                    serviceName, span.startedAt(), endedAt, event));
        } else if (event.kind() == LifecycleKind.MODEL_ATTEMPT
                || event.kind() == LifecycleKind.TOOL_ATTEMPT) {
            send(metricsEndpoint,
                    OtelLifecyclePayloads.attemptMetricPayload(serviceName, event));
        }
    }

    private SpanContext parentFor(SpanKey key, LifecycleEvent event) {
        if (event.kind() == LifecycleKind.RUN) {
            return parent;
        }
        List<SpanKey> candidates = new ArrayList<>();
        switch (event.kind()) {
            case MODEL_ATTEMPT -> candidates.add(new SpanKey(
                    LifecycleKind.MODEL_ACTION, key.runId(), key.actionId(), ""));
            case TOOL_ATTEMPT -> candidates.add(new SpanKey(
                    LifecycleKind.TOOL_ACTION, key.runId(), key.actionId(), ""));
            case POLICY -> {
                candidates.add(new SpanKey(
                        LifecycleKind.MODEL_ACTION, key.runId(), key.actionId(), ""));
                candidates.add(new SpanKey(
                        LifecycleKind.TOOL_ACTION, key.runId(), key.actionId(), ""));
                candidates.add(new SpanKey(
                        LifecycleKind.RUN, key.runId(), "", ""));
            }
            case MODEL_ACTION, TOOL_ACTION -> candidates.add(new SpanKey(
                    LifecycleKind.RUN, key.runId(), "", ""));
            default -> {
            }
        }
        synchronized (active) {
            for (SpanKey candidate : candidates) {
                ActiveSpan span = active.get(candidate);
                if (span != null) {
                    return new SpanContext(span.traceId(), span.spanId());
                }
            }
        }
        return null;
    }

    private Map<String, Object> spanPayload(
            ActiveSpan span, LifecycleEvent event, Instant endedAt) {
        LifecycleEvent startEvent = span.startEvent();
        List<Map<String, Object>> attributes = lifecycleAttributes(
                startEvent, event);
        Map<String, Object> spanJson = new LinkedHashMap<>();
        spanJson.put("traceId", span.traceId());
        spanJson.put("spanId", span.spanId());
        if (!span.parentSpanId().isEmpty()) {
            spanJson.put("parentSpanId", span.parentSpanId());
        }
        spanJson.put("name", spanName(event.kind()));
        spanJson.put("kind", 1);
        spanJson.put("startTimeUnixNano",
                OtelLifecyclePayloads.nanos(span.startedAt()));
        spanJson.put("endTimeUnixNano",
                OtelLifecyclePayloads.nanos(endedAt));
        spanJson.put("attributes", attributes);
        List<Map<String, Object>> linkList = linksPayload(span.links());
        if (!linkList.isEmpty()) {
            spanJson.put("links", linkList);
        }
        Map<String, Object> status = new LinkedHashMap<>();
        LifecycleOutcome outcome = OtelLifecyclePayloads.outcome(event);
        switch (outcome) {
            case COMPLETED -> status.put("code", 1);
            case FAILED, TIMEOUT, CANCELLED -> {
                status.put("code", 2);
                status.put("message", boundedErrorCode(event));
            }
            default -> status.put("code", 0);
        }
        spanJson.put("status", status);
        return OtelLifecyclePayloads.tracePayload(serviceName, spanJson);
    }

    private List<Map<String, Object>> lifecycleAttributes(
            LifecycleEvent startEvent, LifecycleEvent endEvent) {
        List<Map<String, Object>> attributes = new ArrayList<>();
        attributes.add(OtelLifecyclePayloads.attribute(
                "praxo.lifecycle.kind", endEvent.kind().wire()));
        attributes.add(OtelLifecyclePayloads.attribute(
                "praxo.lifecycle.mode", MODE));
        if (includeCorrelationIds) {
            OtelLifecyclePayloads.addIfPresent(attributes, "praxo.session.id",
                    endEvent.sessionId());
            OtelLifecyclePayloads.addIfPresent(attributes, "praxo.run.id",
                    endEvent.runId());
            OtelLifecyclePayloads.addIfPresent(attributes, "praxo.root_run.id",
                    endEvent.rootRunId());
            OtelLifecyclePayloads.addIfPresent(attributes, "praxo.parent_run.id",
                    endEvent.parentRunId());
            OtelLifecyclePayloads.addIfPresent(attributes, "praxo.action.id",
                    endEvent.actionId());
            OtelLifecyclePayloads.addIfPresent(attributes, "praxo.attempt.id",
                    endEvent.attemptId());
        }
        LifecycleOutcome outcome = OtelLifecyclePayloads.outcome(endEvent);
        attributes.add(OtelLifecyclePayloads.attribute(
                "praxo.outcome", outcome.wire()));
        LifecycleError error = endEvent.error();
        if (error != null) {
            OtelLifecyclePayloads.addIfPresent(
                    attributes, "praxo.error.code", error.code());
            OtelLifecyclePayloads.addIfPresent(
                    attributes, "praxo.error.category", error.category());
            OtelLifecyclePayloads.addIfPresent(
                    attributes, "praxo.error.operation", error.operation());
        }
        return attributes;
    }

    private List<Map<String, Object>> linksPayload(List<SpanLink> spanLinks) {
        List<Map<String, Object>> out = new ArrayList<>();
        for (SpanLink link : spanLinks) {
            if (link == null || !validContext(link.context())) {
                continue;
            }
            SpanContext context = link.context();
            Map<String, Object> item = new LinkedHashMap<>();
            item.put("traceId", context.traceId());
            item.put("spanId", context.spanId());
            if (context.traceState() != null
                    && !context.traceState().isEmpty()) {
                item.put("traceState", context.traceState());
            }
            out.add(item);
        }
        return out;
    }

    private void send(String url, Map<String, Object> payload) {
        try {
            OtelSink.HttpRequest request = new OtelSink.HttpRequest(
                    "POST",
                    url,
                    Map.of("content-type", "application/json"),
                    Json.stringify(payload));
            transport.send(request);
        } catch (Exception ignored) {
            // Lifecycle telemetry export is non-blocking.
        }
    }

    private static SpanKey spanKey(LifecycleEvent event) {
        String runId = safe(event.runId());
        String actionId = safe(event.actionId());
        String attemptId = safe(event.attemptId());
        if (event.kind() == LifecycleKind.RUN) {
            actionId = "";
            attemptId = "";
        }
        if (event.kind() == LifecycleKind.MODEL_ACTION
                || event.kind() == LifecycleKind.TOOL_ACTION) {
            attemptId = "";
        }
        return new SpanKey(event.kind(), runId, actionId, attemptId);
    }

    private static boolean validContext(SpanContext context) {
        if (context == null) {
            return false;
        }
        return lowerHex(context.traceId(), 32)
                && lowerHex(context.spanId(), 16)
                && !zeroHex(context.traceId())
                && !zeroHex(context.spanId());
    }

    private static boolean lowerHex(String value, int length) {
        if (value == null || value.length() != length) {
            return false;
        }
        for (int index = 0; index < value.length(); index++) {
            char character = value.charAt(index);
            if (!((character >= '0' && character <= '9')
                    || (character >= 'a' && character <= 'f'))) {
                return false;
            }
        }
        return true;
    }

    private static boolean zeroHex(String value) {
        for (int index = 0; index < value.length(); index++) {
            if (value.charAt(index) != '0') {
                return false;
            }
        }
        return true;
    }

    private static String spanName(LifecycleKind kind) {
        return switch (kind) {
            case RUN -> "agent.run";
            case POLICY -> "policy.evaluate";
            case MODEL_ACTION -> "model.generate";
            case MODEL_ATTEMPT -> "model.attempt";
            case TOOL_ACTION -> "tool.invoke";
            case TOOL_ATTEMPT -> "tool.attempt";
        };
    }

    private static String boundedErrorCode(LifecycleEvent event) {
        if (event.outcome() == LifecycleOutcome.CANCELLED) {
            return "AGENT_CANCELLED";
        }
        if (event.error() != null && event.error().code() != null
                && !event.error().code().isEmpty()) {
            return event.error().code();
        }
        if (event.outcome() == LifecycleOutcome.TIMEOUT) {
            return "AGENT_DEADLINE_EXCEEDED";
        }
        return "EXECUTION_FAILED";
    }

    private static String randomHex(int bytes) {
        byte[] data = new byte[bytes];
        do {
            RANDOM.nextBytes(data);
        } while (allZero(data));
        StringBuilder out = new StringBuilder(bytes * 2);
        for (byte current : data) {
            out.append(Character.forDigit((current >> 4) & 0xf, 16));
            out.append(Character.forDigit(current & 0xf, 16));
        }
        return out.toString();
    }

    private static boolean allZero(byte[] data) {
        for (byte current : data) {
            if (current != 0) {
                return false;
            }
        }
        return true;
    }

    private static String safe(String value) {
        return value == null ? "" : value;
    }
}
