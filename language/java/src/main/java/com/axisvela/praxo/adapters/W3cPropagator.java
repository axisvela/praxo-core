package com.axisvela.praxo.adapters;

import com.axisvela.praxo.PraxoException;

import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

public final class W3cPropagator {
    private static final Pattern TRACE_PARENT = Pattern.compile(
            "^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$");
    private static final Pattern FLAGS = Pattern.compile("^[0-9a-f]{2}$");
    private static final Pattern TRACE_STATE_KEY = Pattern.compile(
            "^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$");
    private static final int MAX_TRACE_STATE_BYTES = 512;
    private static final int MAX_TRACE_STATE_MEMBERS = 32;

    public Map<String, String> inject(OtelLifecycle.SpanContext context) {
        if (context == null) {
            throw invalid("span context is required");
        }
        String traceParent = formatTraceParent(
                context.traceId(), context.spanId(), context.flags());
        Map<String, String> headers = new LinkedHashMap<>();
        headers.put("traceparent", traceParent);
        if (context.traceState() != null && !context.traceState().isEmpty()) {
            headers.put("tracestate", formatTraceState(context.traceState()));
        }
        return headers;
    }

    public OtelLifecycle.SpanContext extract(Map<String, String> headers) {
        if (headers == null) {
            throw invalid("headers must be an object");
        }
        Map<String, String> lowered = new HashMap<>();
        for (Map.Entry<String, String> entry : headers.entrySet()) {
            String key = entry.getKey();
            String value = entry.getValue();
            if (key == null) {
                continue;
            }
            if (value != null && hasControl(value)) {
                throw invalid("header value contains control characters");
            }
            lowered.put(key.toLowerCase(Locale.ROOT), value == null ? "" : value);
        }
        if (!lowered.containsKey("traceparent")) {
            return null;
        }
        String[] parsed = parseTraceParent(lowered.get("traceparent"));
        String traceState = "";
        String rawState = lowered.get("tracestate");
        if (rawState != null && !rawState.isEmpty()) {
            traceState = formatTraceState(rawState);
        }
        return new OtelLifecycle.SpanContext(
                parsed[0], parsed[1], parsed[2], traceState);
    }

    private static String[] parseTraceParent(String value) {
        if (value == null || value.length() > 55) {
            throw invalid("traceparent must be strict lowercase version 00");
        }
        var matcher = TRACE_PARENT.matcher(value);
        if (!matcher.matches()) {
            throw invalid("traceparent must be strict lowercase version 00");
        }
        String traceId = matcher.group(1);
        String spanId = matcher.group(2);
        String flags = matcher.group(3);
        if (zeroHex(traceId) || zeroHex(spanId)) {
            throw invalid("traceparent identifiers must not be all zero");
        }
        return new String[]{traceId, spanId, flags};
    }

    private static String formatTraceParent(
            String traceId, String spanId, String flags) {
        if (!isLowerHex(traceId, 32) || zeroHex(traceId)) {
            throw invalid("trace-id must be 32 lowercase non-zero hex characters");
        }
        if (!isLowerHex(spanId, 16) || zeroHex(spanId)) {
            throw invalid("span-id must be 16 lowercase non-zero hex characters");
        }
        String normalizedFlags = flags == null || flags.isEmpty() ? "01" : flags;
        if (!FLAGS.matcher(normalizedFlags).matches()) {
            throw invalid("trace flags must be 2 lowercase hex characters");
        }
        String value = "00-" + traceId + "-" + spanId + "-" + normalizedFlags;
        parseTraceParent(value);
        return value;
    }

    private static String formatTraceState(String value) {
        if (value == null || value.trim().isEmpty()) {
            throw invalid("tracestate must not be empty when present");
        }
        if (hasControl(value)) {
            throw invalid("tracestate contains control characters");
        }
        if (value.getBytes(StandardCharsets.UTF_8).length
                > MAX_TRACE_STATE_BYTES) {
            throw invalid("tracestate exceeds byte limit");
        }
        String[] parts = value.split(",", -1);
        if (parts.length > MAX_TRACE_STATE_MEMBERS) {
            throw invalid("tracestate exceeds member limit");
        }
        Set<String> seen = new HashSet<>();
        StringBuilder normalized = new StringBuilder();
        for (String part : parts) {
            String text = part.trim();
            int equals = text.indexOf('=');
            if (equals < 0) {
                throw invalid("tracestate member missing '='");
            }
            String key = text.substring(0, equals);
            String memberValue = text.substring(equals + 1);
            if (!TRACE_STATE_KEY.matcher(key).matches()) {
                throw invalid("tracestate key invalid");
            }
            if (!seen.add(key)) {
                throw invalid("duplicate tracestate key");
            }
            if (!validTraceStateValue(memberValue)) {
                throw invalid("tracestate value invalid");
            }
            if (normalized.length() > 0) {
                normalized.append(',');
            }
            normalized.append(key).append('=').append(memberValue);
        }
        return normalized.toString();
    }

    private static boolean validTraceStateValue(String value) {
        if (value.isEmpty() || value.startsWith(" ") || value.endsWith(" ")) {
            return false;
        }
        for (int index = 0; index < value.length(); index++) {
            char character = value.charAt(index);
            boolean allowed = (character >= 0x20 && character <= 0x2b)
                    || (character >= 0x2d && character <= 0x3c)
                    || (character >= 0x3e && character <= 0x7e);
            if (!allowed) {
                return false;
            }
        }
        return true;
    }

    private static boolean isLowerHex(String value, int length) {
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

    private static boolean hasControl(String value) {
        for (int index = 0; index < value.length(); index++) {
            char character = value.charAt(index);
            if (character < 32 || character == 127) {
                return true;
            }
        }
        return false;
    }

    private static PraxoException invalid(String detail) {
        return new PraxoException(
                "AGENT_CORRELATION_INVALID", "correlation: " + detail);
    }
}
