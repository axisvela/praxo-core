package com.axisvela.praxo.correlation;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

public final class CorrelationVectorRunner {
    private CorrelationVectorRunner() {
    }

    public static Path contractDirectory() {
        Path current = Path.of("").toAbsolutePath();
        while (current != null) {
            Path candidate = current.resolve("spec").resolve("contract-0.5.0");
            if (Files.isDirectory(candidate)) {
                return candidate;
            }
            current = current.getParent();
        }
        throw new IllegalStateException("spec/contract-0.5.0 not found");
    }

    public static int runAll(Path directory) throws Exception {
        int total = 0;
        for (String name : List.of("correlation.json", "propagation.json", "mapping.json")) {
            Map<String, Object> fixture = Json.object(
                    Files.readString(directory.resolve(name), StandardCharsets.UTF_8));
            check("0.5.0".equals(fixture.get("specVersion")), name + ": specVersion");
            List<Object> cases = CorrelationJson.asArray(fixture.get("cases"),
                    name + ": cases must not be empty");
            for (Object raw : cases) {
                Map<String, Object> item = Json.asObject(raw);
                String id = Json.string(item.get("id"));
                Map<String, Object> expected = Json.asObject(item.get("expect"));
                Map<String, Object> actual = executeCase(item);
                if (!deepEquals(normalize(actual), normalize(expected))) {
                    throw new AssertionError(name + "/" + id
                            + " expected " + expected + " got " + actual);
                }
                total++;
            }
        }
        return total;
    }

    public static Map<String, Object> executeCase(Map<String, Object> item) {
        String op = stringOrNull(item.get("op"));
        Object input = item.get("input");
        try {
            Object result = executeOp(op, input);
            Map<String, Object> out = new LinkedHashMap<>();
            out.put("ok", true);
            out.put("result", result);
            return out;
        } catch (PraxoException error) {
            Map<String, Object> out = new LinkedHashMap<>();
            out.put("ok", false);
            out.put("code", error.code);
            return out;
        }
    }

    private static Object executeOp(String op, Object input) {
        if ("validate_traceparent".equals(op)) {
            if (!(input instanceof String text)) {
                throw CorrelationException.invalid("traceparent invalid");
            }
            return Correlation.parseTraceParent(text).toMap();
        }
        if ("validate_tracestate".equals(op)) {
            if (input != null && !(input instanceof String)) {
                throw CorrelationException.invalid("tracestate must be a string");
            }
            List<Object> out = new ArrayList<>();
            for (TraceStateMember member : Correlation.validateTraceState((String) input)) {
                out.add(member.toMap());
            }
            return out;
        }
        Map<String, Object> data = input == null
                ? new LinkedHashMap<>() : Json.asObject(input);
        switch (op) {
            case "validate":
                return Correlation.decodeSnapshot(
                        data.get("snapshot"), bool(data, "untrusted", false)).toMap();
            case "start_run": {
                Snapshot parent = data.get("parent") == null ? null
                        : Correlation.decodeSnapshot(data.get("parent"), false);
                String sessionId = data.containsKey("session_id")
                        ? stringOrNull(data.get("session_id")) : null;
                if (data.containsKey("session_id")
                        && data.get("session_id") != null
                        && !(data.get("session_id") instanceof String)) {
                    throw CorrelationException.invalid("sessionId invalid");
                }
                return Correlation.startRun(parent,
                        stringOrNull(data.get("run_id")), sessionId,
                        Correlation.decodeHostContext(data.get("host"))).toMap();
            }
            case "start_action":
                return Correlation.startAction(
                        Correlation.decodeSnapshot(data.get("snapshot"), false),
                        stringOrNull(data.get("action_id"))).toMap();
            case "start_attempt":
                return Correlation.startAttempt(
                        Correlation.decodeSnapshot(data.get("snapshot"), false),
                        stringOrNull(data.get("attempt_id"))).toMap();
            case "authorize_retry":
                return Correlation.authorizeRetry(retryInput(data)).toMap();
            case "resume_run": {
                Snapshot previous = Correlation.decodeSnapshot(
                        data.get("previous"), false);
                Ref checkpoint = data.get("checkpoint_ref") == null ? null
                        : CorrelationJson.decodeRef(
                                data.get("checkpoint_ref"), List.of("checkpoint"), false);
                Ref hostScope = data.get("host_scope_ref") == null ? null
                        : CorrelationJson.decodeRef(
                                data.get("host_scope_ref"), List.of("scope"), false);
                String relation = data.containsKey("relation")
                        ? stringOrNull(data.get("relation")) : "resume-of";
                if (data.containsKey("relation")
                        && data.get("relation") != null
                        && !(data.get("relation") instanceof String)) {
                    throw CorrelationException.invalid("resume relation invalid");
                }
                return Correlation.resumeRun(previous,
                        stringOrNull(data.get("new_run_id")), checkpoint,
                        relation, hostScope).toMap();
            }
            case "add_causal_link": {
                boolean untrusted = bool(data, "untrusted", false);
                Snapshot snapshot = Correlation.decodeSnapshot(
                        data.get("snapshot"), false);
                CausalLink link = Correlation.decodeCausalLink(
                        data.get("link"), untrusted);
                return Correlation.addCausalLink(snapshot, link, untrusted).toMap();
            }
            case "add_domain_ref": {
                boolean untrusted = bool(data, "untrusted", false);
                Snapshot snapshot = Correlation.decodeSnapshot(
                        data.get("snapshot"), false);
                Ref ref = CorrelationJson.decodeRef(
                        data.get("ref"), null, untrusted);
                return Correlation.addDomainRef(snapshot, ref, untrusted).toMap();
            }
            case "resolve_context": {
                boolean untrusted = bool(data, "untrusted_explicit", false);
                Snapshot explicit = data.get("explicit") == null ? null
                        : Correlation.decodeSnapshot(data.get("explicit"), untrusted);
                Snapshot ambient = data.get("ambient") == null ? null
                        : Correlation.decodeSnapshot(data.get("ambient"), false);
                return Correlation.resolveContext(
                        explicit, ambient, untrusted).toMap();
            }
            case "project":
                return Correlation.project(
                        Correlation.decodeSnapshot(data.get("snapshot"), false),
                        new ProjectionOptions(
                                bool(data, "include_scope_ref", false),
                                bool(data, "include_domain_refs", false))).toMap();
            case "encode_observation":
                return encodeObservation(data);
            case "decode_observation":
                return decodeObservation(data).toMap();
            case "encode_envelope":
                return Correlation.encodeEnvelope(
                        Correlation.decodeSnapshot(data.get("snapshot"), false)).toMap();
            case "decode_envelope":
                return Correlation.decodeEnvelope((Object) input).toMap();
            case "encode_worker":
                return Correlation.encodeWorker(
                        Correlation.decodeSnapshot(data.get("snapshot"), false));
            case "decode_worker":
                if (!(data.get("payload") instanceof String payload)) {
                    throw CorrelationException.invalid(
                            "worker payload must be a JSON string");
                }
                return Correlation.decodeWorker(payload).toMap();
            case "encode_mcp_meta":
                return Correlation.encodeMcpMeta(
                        Correlation.decodeSnapshot(data.get("snapshot"), false));
            case "decode_mcp_meta": {
                Map<String, Object> meta = data;
                return Correlation.decodeMcpMeta(meta).toMap();
            }
            case "adopt_worker_context": {
                if (!(data.get("payload") instanceof String payload)) {
                    throw CorrelationException.invalid(
                            "worker payload must be a JSON string");
                }
                return Correlation.adoptWorker(payload,
                        stringOrNull(data.get("local_run_id")),
                        optionalString(data, "session_id"),
                        optionalScope(data.get("host_scope_ref"))).toMap();
            }
            case "adopt_mcp_context": {
                if (!(data.get("meta") instanceof Map<?, ?>)) {
                    throw CorrelationException.invalid(
                            "MCP _meta must be an object");
                }
                Map<String, Object> meta = Json.asObject(data.get("meta"));
                return Correlation.adoptMcpMeta(meta,
                        stringOrNull(data.get("local_run_id")),
                        optionalString(data, "session_id"),
                        optionalScope(data.get("host_scope_ref"))).toMap();
            }
            default:
                return executeMapping(op, data);
        }
    }

    private static Map<String, String> encodeObservation(Map<String, Object> data) {
        Object traceParent = data.get("traceparent");
        String traceState = optionalString(data, "tracestate");
        if (traceParent != null) {
            if (!(traceParent instanceof String text)) {
                throw CorrelationException.invalid("traceparent invalid");
            }
            if ((data.containsKey("trace_id") && data.get("trace_id") != null)
                    || (data.containsKey("span_id") && data.get("span_id") != null)) {
                throw CorrelationException.invalid(
                        "provide traceparent or trace_id/span_id, not both");
            }
            return Correlation.encodeObservationFromTraceParent(text, traceState);
        }
        String flags;
        if (data.containsKey("flags")) {
            if (!(data.get("flags") instanceof String text)) {
                throw CorrelationException.invalid("trace flags invalid");
            }
            flags = text;
        } else {
            flags = "01";
        }
        return Correlation.encodeObservation(
                optionalString(data, "trace_id"),
                optionalString(data, "span_id"),
                flags, traceState);
    }

    private static Observation decodeObservation(Map<String, Object> data) {
        Map<String, String> headers = new LinkedHashMap<>();
        for (Map.Entry<String, Object> entry : data.entrySet()) {
            if (!(entry.getValue() instanceof String value)) {
                throw CorrelationException.invalid(
                        "header names and values must be strings");
            }
            headers.put(entry.getKey(), value);
        }
        return Correlation.decodeObservation(headers);
    }

    private static Object executeMapping(String op, Map<String, Object> data) {
        if ("map_ref".equals(op)) {
            return CorrelationMapping.mapRef(
                    stringOrNull(data.get("product")),
                    stringOrNull(data.get("kind")),
                    record(data.get("record")),
                    bool(data, "trusted", false)).toMap();
        }
        if ("map_nomivela_evidence".equals(op)) {
            return CorrelationMapping.mapNomivelaEvidence(
                    record(data.get("record"))).toMap();
        }
        if ("map_eidovela_context".equals(op)) {
            return CorrelationMapping.mapEidovelaContext(
                    record(data.get("record")), stringOrNull(data.get("profile")));
        }
        if ("map_symbivela_record".equals(op)) {
            return CorrelationMapping.mapSymbivelaRecord(record(data.get("record")));
        }
        if ("map_rheovela_record".equals(op)) {
            return CorrelationMapping.mapRheovelaRecord(record(data.get("record")));
        }
        if ("map_aegivela_record".equals(op)) {
            return CorrelationMapping.mapAegivelaRecord(record(data.get("record")));
        }
        if ("map_harmovela_envelope".equals(op)) {
            return CorrelationMapping.mapHarmovelaEnvelope(record(data.get("record")));
        }
        if ("map_ontovela_assertion".equals(op)) {
            return CorrelationMapping.mapOntovelaAssertion(record(data.get("record")));
        }
        if ("map_ontovela_effect".equals(op)) {
            return CorrelationMapping.mapOntovelaEffect(record(data.get("record")));
        }
        if ("map_kelivela_record".equals(op)) {
            return CorrelationMapping.mapKelivelaRecord(record(data.get("record")));
        }
        throw new IllegalArgumentException("unknown vector op: " + op);
    }

    private static RetryInput retryInput(Map<String, Object> data) {
        RetryInput input = new RetryInput();
        Object certainty = data.get("effectCertainty");
        if (!(certainty instanceof String text)) {
            throw CorrelationException.invalid("unknown effectCertainty");
        }
        input.effectCertainty = text;
        for (String key : List.of("idempotent", "hasIdempotencyKey",
                "reconciled", "effectConfirmedAbsent")) {
            if (data.containsKey(key)
                    && !(data.get(key) instanceof Boolean)) {
                throw CorrelationException.invalid(key + " must be boolean");
            }
        }
        input.idempotent = bool(data, "idempotent", false);
        input.hasIdempotencyKey = bool(data, "hasIdempotencyKey", false);
        input.reconciled = bool(data, "reconciled", false);
        input.effectConfirmedAbsent = bool(data, "effectConfirmedAbsent", false);
        return input;
    }

    private static Ref optionalScope(Object value) {
        return value == null ? null : CorrelationJson.decodeRef(
                value, List.of("scope"), false);
    }

    private static String optionalString(Map<String, Object> data, String key) {
        if (!data.containsKey(key) || data.get(key) == null) {
            return null;
        }
        if (!(data.get(key) instanceof String text)) {
            throw CorrelationException.invalid(key + " must be a string");
        }
        return text;
    }

    private static boolean bool(
            Map<String, Object> data, String key, boolean fallback) {
        if (!data.containsKey(key)) {
            return fallback;
        }
        if (!(data.get(key) instanceof Boolean flag)) {
            throw CorrelationException.invalid(key + " must be boolean");
        }
        return flag;
    }

    private static Map<String, Object> record(Object value) {
        if (!(value instanceof Map<?, ?>)) {
            throw CorrelationException.invalid("product record must be an object");
        }
        return Json.asObject(value);
    }

    private static String stringOrNull(Object value) {
        return value instanceof String text ? text : null;
    }

    static Object normalize(Object value) {
        if (value instanceof Map<?, ?> map) {
            Map<String, Object> out = new LinkedHashMap<>();
            for (Map.Entry<?, ?> entry : map.entrySet()) {
                String key = String.valueOf(entry.getKey());
                Object item = normalize(entry.getValue());
                if ("verified".equals(key) && Boolean.FALSE.equals(item)) {
                    continue;
                }
                if ("rawTenantClaim".equals(key) && "".equals(item)) {
                    continue;
                }
                out.put(key, item);
            }
            return out;
        }
        if (value instanceof List<?> list) {
            List<Object> out = new ArrayList<>();
            for (Object item : list) {
                out.add(normalize(item));
            }
            return out;
        }
        return value;
    }

    static boolean deepEquals(Object left, Object right) {
        if (left == null || right == null) {
            return left == right;
        }
        if (left instanceof Number a && right instanceof Number b) {
            return Double.compare(a.doubleValue(), b.doubleValue()) == 0;
        }
        if (left instanceof Map<?, ?> a && right instanceof Map<?, ?> b) {
            if (!a.keySet().equals(b.keySet())) {
                return false;
            }
            for (Object key : a.keySet()) {
                if (!deepEquals(a.get(key), b.get(key))) {
                    return false;
                }
            }
            return true;
        }
        if (left instanceof List<?> a && right instanceof List<?> b) {
            if (a.size() != b.size()) {
                return false;
            }
            for (int index = 0; index < a.size(); index++) {
                if (!deepEquals(a.get(index), b.get(index))) {
                    return false;
                }
            }
            return true;
        }
        return Objects.equals(left, right);
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
