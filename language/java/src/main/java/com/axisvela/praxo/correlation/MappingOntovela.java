package com.axisvela.praxo.correlation;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

final class MappingOntovela {
    private MappingOntovela() {
    }

    static Map<String, Object> mapOntovelaAssertion(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "ONTOVELA StateAssertion must be an object");
        }
        Object rawId = record.get("id");
        if (!(rawId instanceof String)) {
            throw CorrelationException.invalid("ONTOVELA id required");
        }
        String assertionId = MappingSupport.text(record, "id");
        MappingSupport.text(record, "source");
        MappingSupport.Alias stateAlias = MappingSupport.snakeCamel(
                record, "state_kind", "stateKind");
        Object stateRaw = stateAlias.value();
        if (!(stateRaw instanceof String)) {
            throw CorrelationException.invalid(
                    "ONTOVELA stateKind required");
        }
        String stateKind = MappingSupport.text(record, stateAlias.key());
        if (!CorrelationValidation.WORLD_STATE_KINDS.contains(stateKind)) {
            throw CorrelationException.invalid(
                    "ONTOVELA stateKind not in frozen enum");
        }
        MappingSupport.Alias basisAlias = MappingSupport.snakeCamel(
                record, "basis_status", "basisStatus");
        Object basisRaw = basisAlias.value();
        String basisStatus = basisRaw == null ? "ready" : basisRaw.toString();
        if (basisRaw != null && !(basisRaw instanceof String)) {
            throw CorrelationException.invalid(
                    "ONTOVELA basisStatus not in frozen enum");
        }
        if (!CorrelationValidation.WORLD_BASIS_STATUSES.contains(basisStatus)) {
            throw CorrelationException.invalid(
                    "ONTOVELA basisStatus not in frozen enum");
        }
        if ("ready".equals(basisStatus)
                && !CorrelationValidation.REAL_BASIS_ALLOWED_KINDS
                        .contains(stateKind)) {
            throw CorrelationException.invalid(
                    "ONTOVELA ready basis requires observed, reported or derived state");
        }
        if ("observed".equals(stateKind)) {
            MappingSupport.validateObserved(record, "ONTOVELA assertion");
        }
        Map<String, Object> refPayload = new LinkedHashMap<>();
        refPayload.put("id", assertionId);
        Ref assertionRef = CorrelationMapping.mapRef("ontovela", "assertion", refPayload, false);
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("assertionRef", assertionRef.toMap());
        result.put("stateKind", stateKind);
        result.put("basisStatus", basisStatus);
        MappingSupport.Alias evidenceAlias = MappingSupport.snakeCamel(
                record, "evidence_ref", "evidenceRef");
        if (evidenceAlias.value() != null) {
            result.put("evidenceRef", CorrelationJson.decodeRef(
                    evidenceAlias.value(), null, true).toMap());
        }
        String[][] times = {
                {"event_time", "eventTime", "eventTime"},
                {"system_time", "systemTime", "systemTime"},
                {"as_of", "asOf", "asOf"},
                {"as_known", "asKnown", "asKnown"}};
        for (String[] entry : times) {
            MappingSupport.Alias alias = MappingSupport.snakeCamel(
                    record, entry[0], entry[1]);
            if (alias.value() != null) {
                if (!(alias.value() instanceof String)) {
                    throw CorrelationException.invalid(
                            "ONTOVELA " + entry[2] + " must be string");
                }
                result.put(entry[2], alias.value());
            }
        }
        return result;
    }

    static Map<String, Object> mapOntovelaEffect(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "ONTOVELA effect must be an object");
        }
        String effectKey = record.containsKey("effectId")
                ? "effectId" : "effect_id";
        Object rawId = record.containsKey("effectId")
                ? record.get("effectId") : record.get("effect_id");
        if (!(rawId instanceof String)) {
            throw CorrelationException.invalid(
                    "ONTOVELA effectId must be string");
        }
        String effectId = MappingSupport.text(record, effectKey);
        MappingSupport.Alias stateAlias = MappingSupport.snakeCamel(
                record, "state_kind", "stateKind");
        Object stateRaw = stateAlias.value();
        if (!(stateRaw instanceof String)) {
            throw CorrelationException.invalid(
                    "ONTOVELA effect stateKind is required and must be in frozen enum");
        }
        String stateKind = MappingSupport.text(record, stateAlias.key());
        if (!CorrelationValidation.WORLD_STATE_KINDS.contains(stateKind)) {
            throw CorrelationException.invalid(
                    "ONTOVELA effect stateKind is required and must be in frozen enum");
        }
        if ("observed".equals(stateKind)) {
            MappingSupport.validateObserved(record, "ONTOVELA effect");
        }
        MappingSupport.Alias evidenceAlias = MappingSupport.snakeCamel(
                record, "evidence_ref", "evidenceRef");
        if (!(evidenceAlias.value() instanceof Map<?, ?>)) {
            throw CorrelationException.invalid(
                    "ONTOVELA effect requires evidenceRef");
        }
        Map<String, Object> effectPayload = new LinkedHashMap<>();
        effectPayload.put("id", effectId);
        Ref effectRef = CorrelationMapping.mapRef("ontovela", "effect", effectPayload, false);
        Object assertionRaw = MappingSupport.firstTruthy(
                record.get("assertionId"),
                record.get("assertion_id"),
                "effect:" + effectId);
        if (!(assertionRaw instanceof String assertionId)) {
            throw CorrelationException.invalid(
                    "ONTOVELA assertionId must be a string");
        }
        Map<String, Object> assertionPayload = new LinkedHashMap<>();
        assertionPayload.put("id", assertionId);
        Ref assertionRef = CorrelationMapping.mapRef(
                "ontovela", "assertion", assertionPayload, false);
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("effectRef", effectRef.toMap());
        result.put("assertionRef", assertionRef.toMap());
        result.put("stateKind", stateKind);
        result.put("evidenceRef", CorrelationJson.decodeRef(
                record.get(evidenceAlias.key()), null, true).toMap());
        String[][] times = {
                {"event_time", "eventTime", "eventTime"},
                {"system_time", "systemTime", "systemTime"}};
        for (String[] entry : times) {
            MappingSupport.Alias alias = MappingSupport.snakeCamel(
                    record, entry[0], entry[1]);
            if (alias.value() != null) {
                if (!(alias.value() instanceof String)) {
                    throw CorrelationException.invalid(
                            "ONTOVELA " + entry[2] + " must be string");
                }
                result.put(entry[2], alias.value());
            }
        }
        return result;
    }

    static Map<String, Object> mapKelivelaRecord(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "Kelivela record must be an object");
        }
        Object kind = record.get("kind");
        Ref ref;
        if ("sandbox".equals(kind)) {
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", MappingSupport.text(record, "id"));
            ref = CorrelationMapping.mapRef("kelivela", "sandbox", payload, false);
        } else if ("operation".equals(kind)) {
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", MappingSupport.text(record, "id"));
            ref = CorrelationMapping.mapRef("kelivela", "operation", payload, false);
        } else {
            throw CorrelationException.invalid(
                    "unknown Kelivela mapping kind");
        }
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("ref", ref.toMap());
        if (!"operation".equals(kind)) {
            return result;
        }
        Object stateRaw = record.get("state");
        String state = stateRaw instanceof String text ? text : null;
        if (stateRaw != null) {
            if (!(stateRaw instanceof String)
                    || !Set.of("queued", "running", "cancel_requested",
                            "outcome_unknown", "succeeded", "failed",
                            "canceled").contains(state)) {
                throw CorrelationException.invalid(
                        "Kelivela operation state not in frozen enum");
            }
            result.put("state", state);
        }
        Object stopEvidence = MappingSupport.camelFirst(
                record, "stopEvidence", "stop_evidence");
        if (stopEvidence != null) {
            if (!(stopEvidence instanceof String text) || text.isEmpty()) {
                throw CorrelationException.invalid(
                        "Kelivela stopEvidence must be non-empty string");
            }
            result.put("stopEvidence", text);
        }
        Object effect = MappingSupport.camelFirst(
                record, "effectCertainty", "effect_certainty");
        if (effect != null) {
            if (!CorrelationValidation.EFFECT_CERTAINTIES.contains(effect)) {
                throw CorrelationException.invalid(
                        "Kelivela effectCertainty not in frozen enum");
            }
            result.put("effectCertainty", effect);
        }
        if (stateRaw != null || stopEvidence != null || effect != null) {
            if (!result.containsKey("effectCertainty")) {
                String derived;
                Object exitCode = MappingSupport.camelFirst(
                        record, "exitCode", "exit_code");
                boolean zeroExit = exitCode != null
                        && ((exitCode instanceof Number number
                                && number.doubleValue() == 0)
                        || Boolean.FALSE.equals(exitCode));
                if ("queued".equals(state)
                        || ("canceled".equals(state)
                                && "not_started".equals(stopEvidence))) {
                    derived = "not-started";
                } else if ("outcome_unknown".equals(state)) {
                    derived = "unknown";
                } else if ("succeeded".equals(state) && zeroExit) {
                    derived = "committed";
                } else {
                    derived = "unknown";
                }
                result.put("effectCertainty", derived);
            }
            if ("outcome_unknown".equals(state)) {
                if (!"unknown".equals(result.get("effectCertainty"))) {
                    throw CorrelationException.invalid(
                            "Kelivela outcome_unknown requires unknown effect certainty");
                }
                result.put("outcomeUnknown", true);
                result.put("retryAuthorized", false);
            }
            if ("unknown".equals(result.get("effectCertainty"))) {
                result.put("retryAuthorized", false);
            }
        }
        return result;
    }
}
