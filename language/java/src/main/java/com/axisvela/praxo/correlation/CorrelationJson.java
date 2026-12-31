package com.axisvela.praxo.correlation;

import com.axisvela.praxo.util.Json;

import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

public final class CorrelationJson {
    private static final Set<String> REF_KEYS = Set.of(
            "source", "type", "id", "version", "verified");
    private static final Set<String> ENVELOPE_KEYS = Set.of(
            "kind", "version", "runId", "rootRunId", "sessionId",
            "correlationRef", "sessionRef", "processRef", "checkpointRef",
            "domainRefs", "causalLinks");

    private CorrelationJson() {
    }

    public static String canonicalJson(Object value) {
        StringBuilder out = new StringBuilder();
        writeCanonical(out, value);
        return out.toString();
    }

    private static void writeCanonical(StringBuilder out, Object value) {
        if (value instanceof Map<?, ?> map) {
            List<String> keys = new ArrayList<>();
            for (Object key : map.keySet()) {
                keys.add(String.valueOf(key));
            }
            Collections.sort(keys);
            out.append('{');
            boolean first = true;
            for (String key : keys) {
                if (!first) {
                    out.append(',');
                }
                first = false;
                out.append(Json.stringify(key)).append(':');
                writeCanonical(out, map.get(key));
            }
            out.append('}');
            return;
        }
        if (value instanceof List<?> list) {
            out.append('[');
            boolean first = true;
            for (Object item : list) {
                if (!first) {
                    out.append(',');
                }
                first = false;
                writeCanonical(out, item);
            }
            out.append(']');
            return;
        }
        out.append(Json.stringify(value));
    }

    static Map<String, Object> asObject(Object value, String message) {
        if (!(value instanceof Map<?, ?> map)) {
            throw CorrelationException.invalid(message);
        }
        Map<String, Object> out = new LinkedHashMap<>();
        for (Map.Entry<?, ?> entry : map.entrySet()) {
            if (!(entry.getKey() instanceof String key)) {
                throw CorrelationException.invalid(message);
            }
            out.put(key, entry.getValue());
        }
        return out;
    }

    static List<Object> asArray(Object value, String message) {
        if (!(value instanceof List<?> list)) {
            throw CorrelationException.invalid(message);
        }
        List<Object> out = new ArrayList<>();
        for (Object item : list) {
            out.add(item);
        }
        return out;
    }

    public static Ref decodeRef(Object value, List<String> allowedTypes, boolean untrusted) {
        Map<String, Object> map = asObject(value, "ref must be an object");
        for (String key : map.keySet()) {
            if (!REF_KEYS.contains(key)) {
                throw CorrelationException.invalid("ref contains unknown fields");
            }
        }
        Object source = map.get("source");
        Object type = map.get("type");
        Object id = map.get("id");
        Ref ref = new Ref(
                source instanceof String text ? text : "",
                type instanceof String text ? text : "",
                id instanceof String text ? text : "",
                "", false);
        if (map.containsKey("version")) {
            Object version = map.get("version");
            if (!(version instanceof String text) || text.isEmpty()) {
                throw CorrelationException.invalid("ref version invalid");
            }
            ref.version = text;
        }
        if (map.containsKey("verified")) {
            Object verified = map.get("verified");
            if (!(verified instanceof Boolean flag)) {
                throw CorrelationException.invalid(
                        "ref verified must be a boolean");
            }
            ref.verified = flag;
        }
        return CorrelationValidation.validateRef(ref, allowedTypes, untrusted);
    }

    public static CausalLink decodeCausalLink(Object value, boolean untrusted) {
        Map<String, Object> map = asObject(value,
                "causal link must have exactly type and target");
        if (map.size() != 2 || !map.containsKey("type")
                || !map.containsKey("target")) {
            throw CorrelationException.invalid(
                    "causal link must have exactly type and target");
        }
        Object type = map.get("type");
        String linkType = type instanceof String text ? text : "";
        Ref target = decodeRef(map.get("target"), null, untrusted);
        return CorrelationValidation.validateLink(
                new CausalLink(linkType, target), untrusted);
    }

    public static Snapshot decodeSnapshot(Object value, boolean untrusted) {
        Map<String, Object> map = asObject(value, "snapshot must be an object");
        for (String key : map.keySet()) {
            if (!CorrelationValidation.SNAPSHOT_FIELDS.contains(key)) {
                throw CorrelationException.invalid(
                        "snapshot contains unknown fields");
            }
        }
        Snapshot snapshot = new Snapshot();
        snapshot.runId = stringField(map, "runId");
        snapshot.rootRunId = stringField(map, "rootRunId");
        snapshot.parentRunId = stringField(map, "parentRunId");
        snapshot.actionId = stringField(map, "actionId");
        snapshot.attemptId = stringField(map, "attemptId");
        snapshot.sessionId = stringField(map, "sessionId");
        snapshot.scopeRef = refField(map, "scopeRef", List.of("scope"), untrusted);
        snapshot.correlationRef = refField(
                map, "correlationRef", List.of("correlation"), untrusted);
        snapshot.sessionRef = refField(
                map, "sessionRef", List.of("session"), untrusted);
        snapshot.processRef = refField(
                map, "processRef", List.of("process"), untrusted);
        snapshot.checkpointRef = refField(
                map, "checkpointRef", List.of("checkpoint"), untrusted);
        if (map.containsKey("domainRefs")) {
            List<Object> items = asArray(map.get("domainRefs"),
                    "domainRefs exceeds limit");
            for (Object item : items) {
                snapshot.domainRefs.add(decodeRef(item, null, untrusted));
            }
        }
        if (map.containsKey("causalLinks")) {
            List<Object> items = asArray(map.get("causalLinks"),
                    "causalLinks exceeds limit");
            for (Object item : items) {
                snapshot.causalLinks.add(decodeCausalLink(item, untrusted));
            }
        }
        return CorrelationValidation.validateSnapshot(snapshot, untrusted);
    }

    private static String stringField(Map<String, Object> map, String key) {
        if (!map.containsKey(key)) {
            return "";
        }
        Object value = map.get(key);
        if (!(value instanceof String text) || text.isEmpty()) {
            throw CorrelationException.invalid(key + " invalid");
        }
        return text;
    }

    private static Ref refField(
            Map<String, Object> map,
            String key,
            List<String> allowed,
            boolean untrusted) {
        if (!map.containsKey(key)) {
            return null;
        }
        if (map.get(key) == null) {
            throw CorrelationException.invalid(
                    key + " must be omitted when absent, not null");
        }
        return decodeRef(map.get(key), allowed, untrusted);
    }

    public static HostContext decodeHostContext(Object value) {
        HostContext host = new HostContext();
        if (value == null) {
            return host;
        }
        Map<String, Object> map = asObject(value, "host context must be an object");
        for (String key : map.keySet()) {
            if (!Set.of("scopeRef", "correlationRef", "sessionRef", "processRef")
                    .contains(key)) {
                throw CorrelationException.invalid(
                        "host context contains non-host keys");
            }
        }
        host.scopeRef = refField(map, "scopeRef", List.of("scope"), false);
        host.correlationRef = refField(
                map, "correlationRef", List.of("correlation"), false);
        host.sessionRef = refField(map, "sessionRef", List.of("session"), false);
        host.processRef = refField(map, "processRef", List.of("process"), false);
        return host;
    }

    public static Envelope envelopeFromValue(Object value) {
        Map<String, Object> map = asObject(value, "envelope must be an object");
        for (String key : map.keySet()) {
            if (!ENVELOPE_KEYS.contains(key)) {
                throw CorrelationException.invalid(
                        "envelope contains unknown fields");
            }
        }
        if (CorrelationValidation.byteLen(map) > 4096) {
            throw CorrelationException.invalid("envelope exceeds byte budget");
        }
        Envelope envelope = new Envelope();
        envelope.kind = envelopeString(map, "kind");
        envelope.version = envelopeString(map, "version");
        envelope.runId = envelopeString(map, "runId");
        envelope.rootRunId = envelopeString(map, "rootRunId");
        if (map.containsKey("sessionId")) {
            envelope.sessionId = envelopeString(map, "sessionId");
            if (envelope.sessionId.isEmpty()) {
                throw CorrelationException.invalid("sessionId invalid");
            }
        }
        envelope.correlationRef = envelopeRef(
                map, "correlationRef", List.of("correlation"));
        envelope.sessionRef = envelopeRef(map, "sessionRef", List.of("session"));
        envelope.processRef = envelopeRef(map, "processRef", List.of("process"));
        envelope.checkpointRef = envelopeRef(
                map, "checkpointRef", List.of("checkpoint"));
        if (map.containsKey("domainRefs")) {
            List<Object> items = asArray(map.get("domainRefs"),
                    "domainRefs must be an array");
            if (items.size() > 8) {
                throw CorrelationException.invalid(
                        "envelope domainRefs exceeds propagation limit");
            }
            for (Object item : items) {
                envelope.domainRefs.add(decodeRef(item, null, true));
            }
        }
        if (map.containsKey("causalLinks")) {
            List<Object> items = asArray(map.get("causalLinks"),
                    "causalLinks must be an array");
            if (items.size() > 8) {
                throw CorrelationException.invalid(
                        "envelope causalLinks exceeds propagation limit");
            }
            for (Object item : items) {
                envelope.causalLinks.add(decodeCausalLink(item, true));
            }
        }
        return envelope;
    }

    private static String envelopeString(Map<String, Object> map, String key) {
        if (!map.containsKey(key)) {
            return "";
        }
        Object value = map.get(key);
        if (!(value instanceof String text)) {
            throw CorrelationException.invalid("json field must be a string");
        }
        return text;
    }

    private static Ref envelopeRef(
            Map<String, Object> map, String key, List<String> allowed) {
        if (!map.containsKey(key)) {
            return null;
        }
        return decodeRef(map.get(key), allowed, true);
    }
}
