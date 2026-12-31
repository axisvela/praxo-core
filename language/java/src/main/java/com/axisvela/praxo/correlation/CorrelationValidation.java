package com.axisvela.praxo.correlation;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

final class CorrelationValidation {
    static final Pattern SOURCE = Pattern.compile("^[a-z0-9][a-z0-9._-]{0,63}$");
    static final Pattern REF_TYPE = Pattern.compile("^[a-z][a-zA-Z0-9]{0,63}$");
    static final Pattern ID = Pattern.compile("^[A-Za-z0-9._:-]{1,128}$");
    static final Set<String> SNAPSHOT_FIELDS = Set.of(
            "runId", "rootRunId", "parentRunId", "actionId", "attemptId",
            "sessionId", "scopeRef", "correlationRef", "sessionRef",
            "processRef", "checkpointRef", "domainRefs", "causalLinks");
    static final Set<String> REF_TYPES = Set.of(
            "scope", "correlation", "session", "process", "checkpoint", "run",
            "event", "namespace", "registryAgent", "principal", "instance",
            "policyEvaluation", "policyDecision", "approval", "grant",
            "humanDecision", "effect", "receipt", "operation", "twin",
            "assertion", "snapshot", "sandbox", "external");
    static final Map<String, List<String>> CAUSAL_EDGES = Map.of(
            "triggered-by", List.of("event", "operation", "process"),
            "retry-of", List.of("run", "operation"),
            "resume-of", List.of("run", "checkpoint"),
            "compensates", List.of("effect", "operation"),
            "authorized-by", List.of("policyDecision"),
            "approved-by", List.of("approval"),
            "human-decided-by", List.of("humanDecision"),
            "evaluated-by", List.of("policyEvaluation"),
            "observes", List.of("effect", "receipt", "assertion"),
            "links-run", List.of("run"));
    static final List<String> EFFECT_CERTAINTIES = List.of(
            "not-started", "proven-no-effect", "committed", "unknown");
    static final List<String> WORLD_STATE_KINDS = List.of(
            "observed", "reported", "derived", "inferred", "predicted", "simulated");
    static final List<String> WORLD_BASIS_STATUSES = List.of(
            "ready", "stale", "unknown", "conflicted");
    static final List<String> REAL_BASIS_ALLOWED_KINDS = List.of(
            "observed", "reported", "derived");

    private CorrelationValidation() {
    }

    static boolean hasControl(String value) {
        if (value == null) {
            return false;
        }
        for (int index = 0; index < value.length(); index++) {
            char ch = value.charAt(index);
            if (ch < 32 || ch == 127) {
                return true;
            }
        }
        return false;
    }

    static String validateId(String value) {
        if (value == null || value.isEmpty()
                || !value.equals(value.strip())) {
            throw CorrelationException.invalid(
                    "id must be a non-empty trimmed string");
        }
        if (value.length() > 128 || hasControl(value)
                || !ID.matcher(value).matches()) {
            throw CorrelationException.invalid("id format rejected");
        }
        return value;
    }

    static String validateSessionId(String value) {
        if (value == null || value.isEmpty() || value.length() > 128
                || !value.equals(value.strip()) || hasControl(value)) {
            throw CorrelationException.invalid("sessionId invalid");
        }
        return value;
    }

    static Ref validateRef(
            Ref ref, List<String> allowedTypes, boolean untrusted) {
        if (ref == null) {
            throw CorrelationException.invalid("ref must be an object");
        }
        if (!SOURCE.matcher(ref.source == null ? "" : ref.source).matches()
                || (ref.source != null && ref.source.length() > 64)) {
            throw CorrelationException.invalid("ref source invalid");
        }
        if (!REF_TYPE.matcher(ref.type == null ? "" : ref.type).matches()
                || !REF_TYPES.contains(ref.type)) {
            throw CorrelationException.invalid("ref type not in frozen enum");
        }
        if (allowedTypes != null && !allowedTypes.isEmpty()
                && !allowedTypes.contains(ref.type)) {
            throw CorrelationException.invalid(
                    "ref type not allowed for this field or edge");
        }
        String id = ref.id == null ? "" : ref.id;
        if (id.isEmpty() || !id.equals(id.strip()) || id.length() > 256
                || hasControl(id)) {
            throw CorrelationException.invalid("ref id invalid");
        }
        String version = ref.version == null ? "" : ref.version;
        if (!version.isEmpty() && (version.length() > 64 || hasControl(version))) {
            throw CorrelationException.invalid("ref version invalid");
        }
        return new Ref(ref.source, ref.type, id, version,
                untrusted ? false : ref.verified);
    }

    static Ref projectRef(Ref ref) {
        if (ref == null) {
            return null;
        }
        return new Ref(ref.source, ref.type, ref.id, ref.version, false);
    }

    static CausalLink validateLink(CausalLink link, boolean untrusted) {
        if (link == null) {
            throw CorrelationException.invalid(
                    "causal link must have exactly type and target");
        }
        List<String> allowed = CAUSAL_EDGES.get(link.type);
        if (allowed == null) {
            throw CorrelationException.invalid(
                    "causal edge type not in frozen enum");
        }
        Ref target = validateRef(link.target, allowed, untrusted);
        return new CausalLink(link.type, target);
    }

    static Snapshot validateSnapshot(Snapshot snapshot, boolean untrusted) {
        if (snapshot == null) {
            throw CorrelationException.invalid("snapshot must be an object");
        }
        Snapshot out = new Snapshot();
        out.runId = optionalId(snapshot.runId);
        out.rootRunId = optionalId(snapshot.rootRunId);
        out.parentRunId = optionalId(snapshot.parentRunId);
        out.actionId = optionalId(snapshot.actionId);
        out.attemptId = optionalId(snapshot.attemptId);
        out.sessionId = optionalSessionId(snapshot.sessionId);
        if (!out.runId.isEmpty() && out.runId.equals(out.parentRunId)) {
            throw CorrelationException.invalid("run cannot be its own parent");
        }
        out.scopeRef = optionalRef(snapshot.scopeRef, List.of("scope"), untrusted);
        out.correlationRef = optionalRef(
                snapshot.correlationRef, List.of("correlation"), untrusted);
        out.sessionRef = optionalRef(
                snapshot.sessionRef, List.of("session"), untrusted);
        out.processRef = optionalRef(
                snapshot.processRef, List.of("process"), untrusted);
        out.checkpointRef = optionalRef(
                snapshot.checkpointRef, List.of("checkpoint"), untrusted);
        List<Ref> rawRefs = snapshot.domainRefs == null
                ? List.of() : snapshot.domainRefs;
        if (rawRefs.size() > 32) {
            throw CorrelationException.invalid("domainRefs exceeds limit");
        }
        Map<String, Ref> mergedRefs = new LinkedHashMap<>();
        for (Ref item : rawRefs) {
            if (item == null) {
                throw CorrelationException.invalid("ref must be an object");
            }
            Ref validated = validateRef(item, null, untrusted);
            mergedRefs.putIfAbsent(refKey(validated), validated);
        }
        out.domainRefs = new ArrayList<>(mergedRefs.values());
        List<CausalLink> rawLinks = snapshot.causalLinks == null
                ? List.of() : snapshot.causalLinks;
        if (rawLinks.size() > 16) {
            throw CorrelationException.invalid("causalLinks exceeds limit");
        }
        Map<String, CausalLink> mergedLinks = new LinkedHashMap<>();
        for (CausalLink item : rawLinks) {
            CausalLink validated = validateLink(item, untrusted);
            mergedLinks.putIfAbsent(linkKey(validated), validated);
        }
        out.causalLinks = new ArrayList<>(mergedLinks.values());
        if (byteLen(out.toMap()) > 4096) {
            throw CorrelationException.invalid("snapshot exceeds byte budget");
        }
        return out;
    }

    private static String optionalId(String value) {
        return value == null || value.isEmpty() ? "" : validateId(value);
    }

    private static String optionalSessionId(String value) {
        return value == null || value.isEmpty() ? "" : validateSessionId(value);
    }

    private static Ref optionalRef(
            Ref ref, List<String> allowed, boolean untrusted) {
        return ref == null ? null : validateRef(ref, allowed, untrusted);
    }

    static Projection project(Snapshot snapshot, ProjectionOptions options) {
        Snapshot validated = validateSnapshot(snapshot, false);
        ProjectionOptions actual = options == null
                ? new ProjectionOptions() : options;
        Projection out = new Projection();
        out.specVersion = Correlation.SPEC_VERSION;
        out.runId = validated.runId;
        out.rootRunId = validated.rootRunId;
        out.parentRunId = validated.parentRunId;
        out.actionId = validated.actionId;
        out.attemptId = validated.attemptId;
        out.sessionId = validated.sessionId;
        if (actual.includeScopeRef) {
            out.scopeRef = projectRef(validated.scopeRef);
        }
        out.correlationRef = projectRef(validated.correlationRef);
        out.sessionRef = projectRef(validated.sessionRef);
        out.processRef = projectRef(validated.processRef);
        out.checkpointRef = projectRef(validated.checkpointRef);
        if (actual.includeDomainRefs) {
            for (Ref ref : validated.domainRefs) {
                out.domainRefs.add(projectRef(ref));
            }
        }
        for (CausalLink link : validated.causalLinks) {
            out.causalLinks.add(new CausalLink(
                    link.type, projectRef(link.target)));
        }
        return out;
    }

    static String refKey(Ref ref) {
        return ref.source + "\u0000" + ref.type + "\u0000" + ref.id
                + "\u0000" + ref.version;
    }

    static String linkKey(CausalLink link) {
        return link.type + "\u0000" + refKey(link.target);
    }

    static int byteLen(Object value) {
        return CorrelationJson.canonicalJson(value)
                .getBytes(StandardCharsets.UTF_8).length;
    }

    static boolean contains(List<String> values, String target) {
        return values != null && values.contains(target);
    }
}
