package com.axisvela.praxo.correlation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

public final class CorrelationMapping {
    private CorrelationMapping() {
    }

    public static Ref mapRef(
            String product,
            String kind,
            Map<String, Object> record,
            boolean trusted) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "product record must be an object");
        }
        String id = MappingSupport.text(record, "id");
        String version = record.containsKey("version")
                ? MappingSupport.text(record, "version") : "";
        boolean verified = false;
        if (record.containsKey("verified")) {
            verified = MappingSupport.bool(record, "verified");
        }
        return mapRefFields(product, kind, id, version,
                trusted && verified, trusted);
    }

    public static Ref mapRef(
            String product,
            String kind,
            String id,
            String version,
            boolean verified,
            boolean trusted) {
        String safeVersion = version == null ? "" : version;
        if (!safeVersion.isEmpty() && !safeVersion.equals(safeVersion.strip())) {
            throw CorrelationException.invalid("ref version invalid");
        }
        return mapRefFields(product, kind, id, safeVersion,
                trusted && verified, trusted);
    }

    private static Ref mapRefFields(
            String product,
            String kind,
            String id,
            String version,
            boolean verified,
            boolean trusted) {
        Map<String, String> mapping = MappingSupport.PRODUCT_TYPES.get(product);
        if (mapping == null) {
            throw CorrelationException.invalid("unknown product: " + product);
        }
        String coreType = mapping.get(kind);
        if (coreType == null) {
            throw CorrelationException.invalid(
                    "unknown " + product + " mapping kind: " + kind);
        }
        Ref ref = new Ref(product, coreType, id, version, verified);
        return CorrelationValidation.validateRef(
                ref, List.of(coreType), !trusted);
    }

    public static Ref mapNomivelaEvidence(Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "NOMIVELA evidence must be an object");
        }
        String source = MappingSupport.text(
                record, "source", "evidence source");
        String correlationId = MappingSupport.text(
                record, "correlationId", "evidence correlationId");
        Object rawId = record.get("id");
        Object evidenceId = MappingSupport.truthy(rawId)
                ? rawId : source + ":" + correlationId;
        if (!(evidenceId instanceof String id)) {
            throw CorrelationException.invalid(
                    "NOMIVELA evidence id must be a string");
        }
        Map<String, Object> payload = new LinkedHashMap<>();
        payload.put("id", id);
        if (record.containsKey("version")) {
            payload.put("version", record.get("version"));
        }
        return mapRef("nomivela", "evidence", payload, false);
    }

    public static Ref mapNomivelaEvidence(
            String source, String correlationId, String id, String version) {
        Map<String, Object> record = new LinkedHashMap<>();
        if (source != null) {
            record.put("source", source);
        }
        if (correlationId != null) {
            record.put("correlationId", correlationId);
        }
        if (id != null) {
            record.put("id", id);
        }
        if (version != null) {
            record.put("version", version);
        }
        return mapNomivelaEvidence(record);
    }

    public static Map<String, Object> mapEidovelaContext(
            Map<String, Object> record, String profile) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "EIDOVELA verified context must be an object");
        }
        if (!"v2".equals(profile) && !"v3".equals(profile)) {
            throw CorrelationException.invalid(
                    "EIDOVELA profile must be v2 or v3");
        }
        String issuer = MappingSupport.text(
                record, "issuer", "EIDOVELA issuer");
        Object identityRaw = record.containsKey("identityType")
                ? record.get("identityType") : "";
        if (!(identityRaw instanceof String identityType)
                || !Set.of("interactive", "autonomous", "digitalEmployee", "")
                        .contains(identityType)) {
            throw CorrelationException.invalid(
                    "EIDOVELA identityType not in frozen enum");
        }
        Object subject = record.get("subjectRef");
        String subjectId = null;
        if (subject instanceof Map<?, ?> subjectMap) {
            @SuppressWarnings("unchecked")
            Map<String, Object> nested = (Map<String, Object>) subjectMap;
            subjectId = MappingSupport.text(
                    nested, "id", "EIDOVELA subjectRef.id");
        } else if (subject instanceof String text) {
            subjectId = MappingSupport.text(
                    record, "subjectRef", "EIDOVELA subjectRef");
        } else if (subject != null) {
            throw CorrelationException.invalid(
                    "EIDOVELA subjectRef must be a string or object");
        }
        String namespace = null;
        if ("v3".equals(profile)) {
            if (record.containsKey("tenant_id")) {
                throw CorrelationException.invalid(
                        "EIDOVELA v3 uses namespace, not legacy tenant_id");
            }
            namespace = MappingSupport.text(
                    record, "namespace", "EIDOVELA v3 namespace");
        }
        if (subjectId == null) {
            if (!"v3".equals(profile) || !"autonomous".equals(identityType)
                    || !(record.get("agentId") instanceof String)) {
                throw CorrelationException.invalid(
                        "EIDOVELA verified context requires subjectRef unless autonomous v3");
            }
        }
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("profile", profile);
        result.put("issuer", issuer);
        if (subjectId != null) {
            String composite = issuer + ":"
                    + (namespace == null || namespace.isEmpty() ? "-" : namespace)
                    + ":" + subjectId;
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", composite);
            payload.put("version", profile);
            payload.put("verified", record.containsKey("verified")
                    ? MappingSupport.bool(record, "verified") : false);
            Ref principalRef = mapRef(
                    "eidovela", "verifiedContext", payload, false);
            result.put("principalRef", principalRef.toMap());
        }
        result.put("namespace", namespace);
        for (String key : List.of("agentRef", "agentId", "registryClass",
                "authorityRootRef", "sponsorRef")) {
            if (record.containsKey(key)) {
                result.put(key, MappingSupport.text(
                        record, key, "EIDOVELA " + key));
            }
        }
        if (record.containsKey("agentClass")) {
            String agentClass = MappingSupport.text(
                    record, "agentClass", "EIDOVELA agentClass");
            if (!Set.of("twin", "service", "ephemeral").contains(agentClass)) {
                throw CorrelationException.invalid(
                        "EIDOVELA agentClass not in frozen enum");
            }
            result.put("agentClass", agentClass);
        }
        if (record.containsKey("identityType")) {
            result.put("identityType", identityType);
            if ("autonomous".equals(identityType)
                    && record.containsKey("subjectRef")) {
                throw CorrelationException.invalid(
                        "EIDOVELA autonomous identity must not carry subjectRef");
            }
        }
        if (record.containsKey("agentState")) {
            String state = MappingSupport.text(
                    record, "agentState", "EIDOVELA agentState");
            if (!Set.of("draft", "registered", "approved", "active",
                    "suspended", "retired").contains(state)) {
                throw CorrelationException.invalid(
                        "EIDOVELA agentState not in frozen enum");
            }
            result.put("agentState", state);
        }
        if (record.containsKey("identityState")) {
            String state = MappingSupport.text(
                    record, "identityState", "EIDOVELA identityState");
            if (!Set.of("allocated", "bound", "active", "suspended", "revoked")
                    .contains(state)) {
                throw CorrelationException.invalid(
                        "EIDOVELA identityState not in frozen enum");
            }
            result.put("identityState", state);
        }
        for (String key : List.of("agentEpoch", "identityEpoch")) {
            if (record.containsKey(key)) {
                result.put(key, MappingSupport.intValue(
                        record, key, "EIDOVELA instance " + key));
            }
        }
        if (record.containsKey("tokenable")) {
            result.put("tokenable", MappingSupport.bool(record, "tokenable"));
        }
        if (record.containsKey("instance")) {
            result.put("instance", eidovelaInstance(record.get("instance")));
        }
        if ("v2".equals(profile) && record.containsKey("tenant_id")) {
            Object raw = record.get("tenant_id");
            if (!(raw instanceof String text) || text.strip().isEmpty()) {
                throw CorrelationException.invalid(
                        "EIDOVELA raw tenant_id invalid");
            }
            result.put("rawTenantClaim", text);
        }
        return result;
    }

    private static Map<String, Object> eidovelaInstance(Object value) {
        Map<String, Object> instance = MappingSupport.obj(
                value, "EIDOVELA instance");
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("instanceId", MappingSupport.text(
                instance, "instanceId", "EIDOVELA instance instanceId"));
        result.put("agentId", MappingSupport.text(
                instance, "agentId", "EIDOVELA instance agentId"));
        String state = MappingSupport.text(
                instance, "state", "EIDOVELA instance state");
        if (!Set.of("pending", "active", "quarantined", "terminated", "expired")
                .contains(state)) {
            throw CorrelationException.invalid(
                    "EIDOVELA instance state not in frozen enum");
        }
        result.put("state", state);
        result.put("generation", MappingSupport.intValue(
                instance, "generation", "EIDOVELA instance generation"));
        result.put("tokenable", MappingSupport.bool(instance, "tokenable"));
        for (String key : List.of("namespace", "workloadRegistrationId",
                "workloadId", "artifactDigest", "attestationRef",
                "leaseExpiresAt")) {
            if (instance.containsKey(key)) {
                result.put(key, MappingSupport.text(
                        instance, key, "EIDOVELA instance " + key));
            }
        }
        return result;
    }

    public static Map<String, Object> mapSymbivelaRecord(
            Map<String, Object> record) {
        if (record == null) {
            throw CorrelationException.invalid(
                    "SYMBIVELA record must be an object");
        }
        String kind = record.get("kind") instanceof String text ? text : "";
        Object sourceSystem = record.get("source_system");
        if (sourceSystem != null && !"aegivela".equals(sourceSystem)
                && !"symbivela".equals(sourceSystem)) {
            throw CorrelationException.invalid(
                    "unknown SYMBIVELA source_system");
        }
        if ("approval".equals(kind)) {
            String source = sourceSystem instanceof String text
                    ? text : "symbivela";
            Object identifier = MappingSupport.firstTruthy(
                    record.get("approval_id"), record.get("id"));
            if ("aegivela".equals(source)) {
                identifier = MappingSupport.firstTruthy(
                        record.get("source_ref"), identifier);
            } else if (record.get("source_ref") != null) {
                identifier = MappingSupport.text(
                        record, "source_ref", "SYMBIVELA source_ref");
            }
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", identifier);
            if (record.containsKey("version")) {
                payload.put("version", record.get("version"));
            }
            return mapRef(source, "approval", payload, false).toMap();
        }
        if ("humanDecision".equals(kind)) {
            Object identifier = MappingSupport.firstTruthy(
                    record.get("decision_id"), record.get("id"));
            Map<String, Object> payload = new LinkedHashMap<>();
            payload.put("id", identifier);
            if (record.containsKey("version")) {
                payload.put("version", record.get("version"));
            }
            Ref ref = mapRef("symbivela", "humanDecision", payload, false);
            if (record.containsKey("context_digest")) {
                Map<String, Object> wrapped = new LinkedHashMap<>();
                wrapped.put("ref", ref.toMap());
                wrapped.put("contextDigest", MappingSupport.text(
                        record, "context_digest", "SYMBIVELA context_digest"));
                return wrapped;
            }
            return ref.toMap();
        }
        throw CorrelationException.invalid("unknown SYMBIVELA mapping kind");
    }
    public static Map<String, Object> mapRheovelaRecord(
            Map<String, Object> record) {
        return MappingWorld.mapRheovelaRecord(record);
    }

    public static Map<String, Object> mapAegivelaRecord(
            Map<String, Object> record) {
        return MappingWorld.mapAegivelaRecord(record);
    }

    public static Map<String, Object> mapHarmovelaEnvelope(
            Map<String, Object> record) {
        return MappingWorld.mapHarmovelaEnvelope(record);
    }

    public static Map<String, Object> mapOntovelaAssertion(
            Map<String, Object> record) {
        return MappingOntovela.mapOntovelaAssertion(record);
    }

    public static Map<String, Object> mapOntovelaEffect(
            Map<String, Object> record) {
        return MappingOntovela.mapOntovelaEffect(record);
    }

    public static Map<String, Object> mapKelivelaRecord(
            Map<String, Object> record) {
        return MappingOntovela.mapKelivelaRecord(record);
    }
}
