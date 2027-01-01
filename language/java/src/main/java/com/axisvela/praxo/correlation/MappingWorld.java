package com.axisvela.praxo.correlation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

final class MappingWorld {
    private MappingWorld() {
    }

    static Map<String, Object> mapRheovelaRecord(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "RHEOVELA record must be an object");
        }
        Object kind = record.get("kind");
        Map<String, Object> result = new LinkedHashMap<>();
        if ("process".equals(kind) || "workItem".equals(kind)
                || "work_item".equals(kind)) {
            Object identifier = MappingSupport.firstTruthy(
                    record.get("stream_id"), record.get("work_item_id"),
                    record.get("id"));
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", identifier);
            Ref ref = CorrelationMapping.mapRef("rheovela", "process", payload, false);
            if (record.containsKey("wal_time")) {
                throw CorrelationException.invalid(
                        "RHEOVELA wall_time typo");
            }
            Object lamport = MappingSupport.camelFirst(
                    record, "lamport", "lamport_clock");
            if (lamport != null) {
                if (!(lamport instanceof Integer || lamport instanceof Long)
                        || ((Number) lamport).longValue() < 0) {
                    throw CorrelationException.invalid(
                            "RHEOVELA lamport must be a non-negative integer");
                }
            }
            if (record.get("lamport") != null
                    && record.get("lamport_clock") != null
                    && record.get("lamport") instanceof Number left
                    && record.get("lamport_clock") instanceof Number right
                    && left.longValue() != right.longValue()) {
                throw CorrelationException.invalid(
                        "RHEOVELA conflicting lamport fields");
            }
            if (record.get("lease") != null) {
                Map<String, Object> lease = MappingSupport.obj(
                        record.get("lease"), "RHEOVELA lease");
                for (String key : List.of("token", "fencingToken",
                        "fencing_token")) {
                    if (lease.containsKey(key)
                            && !(lease.get(key) instanceof String)) {
                        throw CorrelationException.invalid(
                                "RHEOVELA " + key + " must be string");
                    }
                }
                if (lease.get("fencingToken") != null
                        && lease.get("fencing_token") != null
                        && !java.util.Objects.equals(
                                lease.get("fencingToken"),
                                lease.get("fencing_token"))) {
                    throw CorrelationException.invalid(
                            "RHEOVELA conflicting fencing token fields");
                }
            }
            result.put("ref", ref.toMap());
            result.put("orderingAuthority", "rheovela");
            if (!"process".equals(kind)) {
                String workItemId = record.containsKey("work_item_id")
                        ? MappingSupport.text(record, "work_item_id",
                                "RHEOVELA work_item_id")
                        : MappingSupport.text(record, "id", "RHEOVELA id");
                result.put("workItemId", workItemId);
            }
            return result;
        }
        if ("event".equals(kind)) {
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", MappingSupport.text(record, "id"));
            Ref ref = CorrelationMapping.mapRef("rheovela", "event", payload, false);
            result.put("ref", ref.toMap());
            result.put("orderingAuthority", "rheovela");
            if (record.containsKey("stream_id")) {
                result.put("streamId", MappingSupport.text(
                        record, "stream_id", "RHEOVELA stream_id"));
            }
            if (record.containsKey("lamport_clock")
                    || record.containsKey("lamport")) {
                Object lamport = MappingSupport.camelFirst(
                        record, "lamport_clock", "lamport");
                if (!(lamport instanceof Integer || lamport instanceof Long)
                        || ((Number) lamport).longValue() < 0) {
                    throw CorrelationException.invalid(
                            "RHEOVELA lamport_clock must be a non-negative integer");
                }
                result.put("lamportClock",
                        ((Number) lamport).longValue());
            }
            if (record.containsKey("wall_time")) {
                result.put("wallTime", MappingSupport.text(
                        record, "wall_time", "RHEOVELA wall_time"));
            }
            return result;
        }
        throw CorrelationException.invalid("unknown RHEOVELA mapping kind");
    }

    static Map<String, Object> mapAegivelaRecord(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "AEGIVELA record must be an object");
        }
        String kind = MappingSupport.text(record, "kind");
        if (!Set.of("policyEvaluation", "policyDecision", "approval", "grant",
                "evidence").contains(kind)) {
            throw CorrelationException.invalid(
                    "unknown AEGIVELA mapping kind");
        }
        for (String[] pair : List.of(
                new String[]{"trace_id", "traceId"},
                new String[]{"evaluation_id", "evaluationId"})) {
            if (record.containsKey(pair[0]) && record.containsKey(pair[1])
                    && !java.util.Objects.equals(
                            record.get(pair[0]), record.get(pair[1]))) {
                throw CorrelationException.invalid(
                        "conflicting AEGIVELA " + pair[0] + "/" + pair[1]);
            }
        }
        if (record.containsKey("trace_id")) {
            MappingSupport.text(record, "trace_id", "AEGIVELA trace_id");
        }
        if (record.containsKey("traceId")) {
            MappingSupport.text(record, "traceId", "AEGIVELA traceId");
        }
        Object identifier = "policyEvaluation".equals(kind)
                ? MappingSupport.firstTruthy(
                        record.get("evaluationId"),
                        record.get("evaluation_id"),
                        record.get("id"))
                : MappingSupport.firstTruthy(
                        record.get("decisionId"), record.get("id"));
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("id", identifier);
        if (record.containsKey("version")) {
            payload.put("version", record.get("version"));
        }
        Ref ref = CorrelationMapping.mapRef("aegivela", kind, payload, false);
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("ref", ref.toMap());
        Object evaluationId = MappingSupport.firstTruthy(
                record.get("policyEvaluationId"),
                record.get("evaluationId"),
                record.get("evaluation_id"));
        if ("policyDecision".equals(kind) && evaluationId != null) {
            Map<String, Object> evalPayload = new LinkedHashMap<>();
            evalPayload.put("id", evaluationId);
            result.put("evaluationRef", CorrelationMapping.mapRef(
                    "aegivela", "policyEvaluation", evalPayload, false).toMap());
        }
        return result;
    }

    static Map<String, Object> mapHarmovelaEnvelope(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "Harmovela envelope must be an object");
        }
        String envelopeId = MappingSupport.text(record, "id");
        MappingSupport.text(record, "source");
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("id", envelopeId);
        Ref eventRef = CorrelationMapping.mapRef("harmovela", "event", payload, false);
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("eventRef", eventRef.toMap());
        List<Object> causalLinks = new ArrayList<>();
        result.put("causalLinks", causalLinks);
        if (record.containsKey("correlation_id")) {
            result.put("correlationRef", MappingSupport.refMap(
                    "harmovela", "correlation",
                    MappingSupport.text(record, "correlation_id"), false));
        }
        if (record.containsKey("causation_id")) {
            causalLinks.add(MappingSupport.map(
                    "type", "triggered-by",
                    "target", MappingSupport.refMap(
                            "harmovela", "event",
                            MappingSupport.text(record, "causation_id"), false)));
        }
        for (String key : List.of("target", "topic", "session_id",
                "conversation_id", "task_id", "parent_task_id")) {
            if (record.containsKey(key)) {
                result.put(key, MappingSupport.text(
                        record, key, "Harmovela " + key));
            }
        }
        if (record.containsKey("delivery")) {
            Map<String, Object> delivery = MappingSupport.obj(
                    record.get("delivery"), "Harmovela delivery");
            if (delivery.containsKey("mode")
                    && !Set.of("best_effort", "at_least_once", "replayable")
                            .contains(delivery.get("mode"))) {
                throw CorrelationException.invalid(
                        "Harmovela delivery.mode not in frozen enum");
            }
            if (delivery.containsKey("sequence")) {
                Object sequence = delivery.get("sequence");
                if (!(sequence instanceof Integer || sequence instanceof Long)
                        || ((Number) sequence).longValue() < 0) {
                    throw CorrelationException.invalid(
                            "Harmovela delivery.sequence must be non-negative integer");
                }
            }
            if (delivery.containsKey("cursor")) {
                MappingSupport.text(delivery, "cursor",
                        "Harmovela delivery.cursor");
            }
            if (delivery.containsKey("ack")) {
                MappingSupport.bool(delivery, "ack");
            }
        }
        if (record.containsKey("source_trust")) {
            Object sourceTrust = record.get("source_trust");
            if (!Set.of("verified", "attested", "unverified", "signed")
                    .contains(sourceTrust)) {
                throw CorrelationException.invalid(
                        "Harmovela source_trust not in frozen enum");
            }
            result.put("sourceTrust", sourceTrust);
        }
        if (record.containsKey("evidence_chain")) {
            Object raw = record.get("evidence_chain");
            if (!(raw instanceof List<?> chain)) {
                throw CorrelationException.invalid(
                        "Harmovela evidence_chain must be array");
            }
            List<Object> normalized = new ArrayList<>();
            for (Object item : chain) {
                Map<String, Object> entry = MappingSupport.obj(
                        item, "Harmovela evidence_chain item");
                normalized.add(MappingSupport.map(
                        "source", MappingSupport.text(
                                entry, "source", "Harmovela evidence source"),
                        "id", MappingSupport.text(
                                entry, "id", "Harmovela evidence id")));
            }
            result.put("evidenceChain", normalized);
        }
        return result;
    }

}
