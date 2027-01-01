package com.axisvela.praxo.correlation;

import com.axisvela.praxo.util.Json;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

final class CorrelationPropagation {
    private static final Pattern TRACE_PARENT = Pattern.compile(
            "^00-([0-9a-f]{32})-([0-9a-f]{16})-([0-9a-f]{2})$");
    private static final Pattern TRACE_STATE_KEY = Pattern.compile(
            "^(?:[a-z][a-z0-9_*/:-]{0,255}|[a-z0-9][a-z0-9_-]*@[a-z][a-z0-9_*-]{0,255})$");

    private CorrelationPropagation() {
    }

    static TraceParent parseTraceParent(String value) {
        if (value == null || value.length() > 55) {
            throw CorrelationException.invalid(
                    "traceparent must be a string of at most 55 characters");
        }
        var matcher = TRACE_PARENT.matcher(value);
        if (!matcher.matches()) {
            throw CorrelationException.invalid(
                    "traceparent must be strict lowercase version 00");
        }
        String traceId = matcher.group(1);
        String spanId = matcher.group(2);
        String flags = matcher.group(3);
        if (zeroHex(traceId)) {
            throw CorrelationException.invalid(
                    "traceparent trace-id must not be all zero");
        }
        if (zeroHex(spanId)) {
            throw CorrelationException.invalid(
                    "traceparent parent-id must not be all zero");
        }
        TraceParent parsed = new TraceParent();
        parsed.version = "00";
        parsed.traceId = traceId;
        parsed.spanId = spanId;
        parsed.flags = flags;
        parsed.sampled = (Integer.parseInt(flags, 16) & 1) == 1;
        return parsed;
    }

    static String formatTraceParent(
            String traceId, String spanId, String flags) {
        if (traceId == null || !traceId.matches("[0-9a-f]{32}")
                || zeroHex(traceId)) {
            throw CorrelationException.invalid(
                    "trace-id must be 32 lowercase non-zero hex characters");
        }
        if (spanId == null || !spanId.matches("[0-9a-f]{16}")
                || zeroHex(spanId)) {
            throw CorrelationException.invalid(
                    "span-id must be 16 lowercase non-zero hex characters");
        }
        if (flags == null || !flags.matches("[0-9a-f]{2}")) {
            throw CorrelationException.invalid(
                    "trace flags must be 2 lowercase hex characters");
        }
        String value = "00-" + traceId + "-" + spanId + "-" + flags;
        parseTraceParent(value);
        return value;
    }

    static List<TraceStateMember> validateTraceState(String value) {
        List<TraceStateMember> out = new ArrayList<>();
        if (value == null) {
            return out;
        }
        if (CorrelationValidation.hasControl(value)) {
            throw CorrelationException.invalid(
                    "tracestate contains control characters");
        }
        if (value.getBytes(StandardCharsets.UTF_8).length > 512) {
            throw CorrelationException.invalid("tracestate exceeds byte limit");
        }
        if (value.strip().isEmpty()) {
            throw CorrelationException.invalid(
                    "tracestate must not be empty when present");
        }
        String[] members = value.split(",", -1);
        if (members.length > 32) {
            throw CorrelationException.invalid(
                    "tracestate exceeds member limit");
        }
        java.util.Set<String> seen = new java.util.HashSet<>();
        for (String member : members) {
            String text = member.strip();
            int equals = text.indexOf('=');
            if (equals < 0) {
                throw CorrelationException.invalid(
                        "tracestate member missing '='");
            }
            String key = text.substring(0, equals);
            String memberValue = text.substring(equals + 1);
            if (!TRACE_STATE_KEY.matcher(key).matches()) {
                throw CorrelationException.invalid("tracestate key invalid");
            }
            if (!seen.add(key)) {
                throw CorrelationException.invalid(
                        "duplicate tracestate key");
            }
            if (!validTraceStateValue(memberValue)) {
                throw CorrelationException.invalid("tracestate value invalid");
            }
            out.add(new TraceStateMember(key, memberValue));
        }
        return out;
    }

    private static boolean zeroHex(String value) {
        for (int index = 0; index < value.length(); index++) {
            if (value.charAt(index) != '0') {
                return false;
            }
        }
        return true;
    }

    private static boolean validTraceStateValue(String value) {
        if (value.isEmpty() || value.startsWith(" ") || value.endsWith(" ")) {
            return false;
        }
        for (int index = 0; index < value.length(); index++) {
            char ch = value.charAt(index);
            boolean allowed = (ch >= 0x20 && ch <= 0x2b)
                    || (ch >= 0x2d && ch <= 0x3c)
                    || (ch >= 0x3e && ch <= 0x7e);
            if (!allowed) {
                return false;
            }
        }
        return true;
    }

    static Map<String, String> encodeObservation(
            String traceId,
            String spanId,
            String flags,
            String traceState) {
        String actualFlags = flags == null ? "01" : flags;
        Map<String, String> headers = new LinkedHashMap<>();
        headers.put("traceparent",
                formatTraceParent(traceId, spanId, actualFlags));
        if (traceState != null) {
            List<TraceStateMember> parsed = validateTraceState(traceState);
            if (!parsed.isEmpty()) {
                headers.put("tracestate", formatMembers(parsed));
            }
        }
        return headers;
    }

    static Map<String, String> encodeObservationFromTraceParent(
            String traceParent, String traceState) {
        TraceParent parsed = parseTraceParent(traceParent);
        return encodeObservation(
                parsed.traceId, parsed.spanId, parsed.flags, traceState);
    }

    private static String formatMembers(List<TraceStateMember> members) {
        StringBuilder out = new StringBuilder();
        for (TraceStateMember member : members) {
            if (out.length() > 0) {
                out.append(',');
            }
            out.append(member.key).append('=').append(member.value);
        }
        return out.toString();
    }

    static String formatTraceState(List<TraceStateMember> members) {
        if (members == null || members.isEmpty()) {
            return "";
        }
        String joined = formatMembers(members);
        return formatMembers(validateTraceState(joined));
    }

    static Observation decodeObservation(Map<String, String> headers) {
        if (headers == null) {
            throw CorrelationException.invalid("headers must be an object");
        }
        Map<String, String> lowered = new LinkedHashMap<>();
        for (Map.Entry<String, String> entry : headers.entrySet()) {
            if (entry.getKey() == null || entry.getValue() == null) {
                throw CorrelationException.invalid(
                        "header names and values must be strings");
            }
            String value = entry.getValue();
            if (CorrelationValidation.hasControl(value)) {
                throw CorrelationException.invalid(
                        "header value contains control characters");
            }
            lowered.put(entry.getKey().toLowerCase(Locale.ROOT), value);
        }
        if (!lowered.containsKey("traceparent")) {
            throw CorrelationException.invalid(
                    "traceparent header is required");
        }
        TraceParent parsed = parseTraceParent(lowered.get("traceparent"));
        String normalizedState = null;
        if (lowered.containsKey("tracestate")) {
            List<TraceStateMember> parsedState =
                    validateTraceState(lowered.get("tracestate"));
            normalizedState = formatMembers(parsedState);
        }
        Observation observation = new Observation();
        observation.traceId = parsed.traceId;
        observation.spanId = parsed.spanId;
        observation.flags = parsed.flags;
        observation.sampled = parsed.sampled;
        observation.traceState = normalizedState;
        return observation;
    }

    static Envelope encodeEnvelope(Snapshot snapshot) {
        Snapshot validated = CorrelationValidation.validateSnapshot(
                snapshot, false);
        if (validated.runId.isEmpty() || validated.rootRunId.isEmpty()) {
            throw CorrelationException.invalid(
                    "propagated snapshot requires runId and rootRunId");
        }
        Envelope envelope = new Envelope();
        envelope.kind = Correlation.PROPAGATION_KIND;
        envelope.version = Correlation.PROPAGATION_VERSION;
        envelope.runId = validated.runId;
        envelope.rootRunId = validated.rootRunId;
        envelope.sessionId = validated.sessionId;
        envelope.correlationRef = CorrelationValidation.projectRef(
                validated.correlationRef);
        envelope.sessionRef = CorrelationValidation.projectRef(
                validated.sessionRef);
        envelope.processRef = CorrelationValidation.projectRef(
                validated.processRef);
        envelope.checkpointRef = CorrelationValidation.projectRef(
                validated.checkpointRef);
        if (validated.domainRefs.size() > 8) {
            throw CorrelationException.invalid(
                    "domainRefs exceeds propagation limit");
        }
        for (Ref ref : validated.domainRefs) {
            envelope.domainRefs.add(CorrelationValidation.projectRef(ref));
        }
        if (validated.causalLinks.size() > 8) {
            throw CorrelationException.invalid(
                    "causalLinks exceeds propagation limit");
        }
        for (CausalLink link : validated.causalLinks) {
            envelope.causalLinks.add(new CausalLink(
                    link.type, CorrelationValidation.projectRef(link.target)));
        }
        if (CorrelationValidation.byteLen(envelope.toMap()) > 4096) {
            throw CorrelationException.invalid("envelope exceeds byte budget");
        }
        return envelope;
    }

    static Snapshot decodeEnvelope(Envelope envelope) {
        if (envelope == null) {
            throw CorrelationException.invalid("envelope must be an object");
        }
        if (!Correlation.PROPAGATION_KIND.equals(envelope.kind)
                || !Correlation.PROPAGATION_VERSION.equals(envelope.version)) {
            throw CorrelationException.invalid(
                    "envelope kind or version mismatch");
        }
        if (CorrelationValidation.byteLen(envelope.toMap()) > 4096) {
            throw CorrelationException.invalid("envelope exceeds byte budget");
        }
        if (envelope.runId == null || envelope.runId.isEmpty()
                || envelope.rootRunId == null || envelope.rootRunId.isEmpty()) {
            throw CorrelationException.invalid(
                    "envelope requires runId and rootRunId");
        }
        List<Ref> domainRefs = envelope.domainRefs == null
                ? List.of() : envelope.domainRefs;
        List<CausalLink> causalLinks = envelope.causalLinks == null
                ? List.of() : envelope.causalLinks;
        if (domainRefs.size() > 8) {
            throw CorrelationException.invalid(
                    "envelope domainRefs exceeds propagation limit");
        }
        if (causalLinks.size() > 8) {
            throw CorrelationException.invalid(
                    "envelope causalLinks exceeds propagation limit");
        }
        Snapshot snapshot = new Snapshot();
        snapshot.runId = envelope.runId;
        snapshot.rootRunId = envelope.rootRunId;
        snapshot.sessionId = envelope.sessionId == null ? "" : envelope.sessionId;
        snapshot.correlationRef = copyRef(envelope.correlationRef);
        snapshot.sessionRef = copyRef(envelope.sessionRef);
        snapshot.processRef = copyRef(envelope.processRef);
        snapshot.checkpointRef = copyRef(envelope.checkpointRef);
        for (Ref ref : domainRefs) {
            snapshot.domainRefs.add(ref == null ? null : ref.copy());
        }
        for (CausalLink link : causalLinks) {
            snapshot.causalLinks.add(link == null ? null : link.copy());
        }
        Snapshot validated = CorrelationValidation.validateSnapshot(snapshot, true);
        clearVerified(validated);
        return validated;
    }

    private static Ref copyRef(Ref ref) {
        return ref == null ? null : ref.copy();
    }

    private static void clearVerified(Snapshot snapshot) {
        if (snapshot.correlationRef != null) {
            snapshot.correlationRef.verified = false;
        }
        if (snapshot.sessionRef != null) {
            snapshot.sessionRef.verified = false;
        }
        if (snapshot.processRef != null) {
            snapshot.processRef.verified = false;
        }
        if (snapshot.checkpointRef != null) {
            snapshot.checkpointRef.verified = false;
        }
        for (Ref ref : snapshot.domainRefs) {
            if (ref != null) {
                ref.verified = false;
            }
        }
        for (CausalLink link : snapshot.causalLinks) {
            if (link != null && link.target != null) {
                link.target.verified = false;
            }
        }
    }

    static Snapshot decodeEnvelopeValue(Object value) {
        return decodeEnvelope(CorrelationJson.envelopeFromValue(value));
    }

    static String encodeWorker(Snapshot snapshot) {
        Envelope envelope = encodeEnvelope(snapshot);
        String encoded = CorrelationJson.canonicalJson(envelope.toMap());
        if (encoded.getBytes(StandardCharsets.UTF_8).length > 4096) {
            throw CorrelationException.invalid(
                    "worker envelope exceeds byte budget");
        }
        return encoded;
    }

    static Snapshot decodeWorker(String payload) {
        if (payload == null) {
            throw CorrelationException.invalid(
                    "worker payload must be a JSON string");
        }
        if (payload.getBytes(StandardCharsets.UTF_8).length > 4096) {
            throw CorrelationException.invalid(
                    "worker envelope exceeds byte budget");
        }
        Object parsed;
        try {
            parsed = Json.parse(payload);
        } catch (IllegalArgumentException error) {
            throw CorrelationException.invalid(
                    "worker payload is not valid JSON");
        }
        return decodeEnvelopeValue(parsed);
    }

    static Map<String, Object> encodeMcpMeta(Snapshot snapshot) {
        Envelope envelope = encodeEnvelope(snapshot);
        Map<String, Object> out = new LinkedHashMap<>();
        out.put(Correlation.MCP_META_KEY, envelope.toMap());
        return out;
    }

    static Snapshot decodeMcpMeta(Map<String, Object> meta) {
        if (meta == null) {
            throw CorrelationException.invalid("MCP _meta must be an object");
        }
        if (!meta.containsKey(Correlation.MCP_META_KEY)) {
            throw CorrelationException.invalid(
                    "MCP _meta missing correlation entry");
        }
        return decodeEnvelopeValue(meta.get(Correlation.MCP_META_KEY));
    }

    static Snapshot adoptContext(
            Snapshot incoming,
            String localRunId,
            String sessionId,
            Ref hostScopeRef) {
        Snapshot validatedIncoming = CorrelationValidation.validateSnapshot(
                incoming, true);
        if (validatedIncoming.runId.isEmpty()) {
            throw CorrelationException.invalid(
                    "propagated context has no runId");
        }
        String runId = CorrelationValidation.validateId(localRunId);
        if (runId.equals(validatedIncoming.runId)) {
            throw CorrelationException.invalid(
                    "adopted runId must differ from propagated runId");
        }
        Snapshot result = new Snapshot();
        result.runId = runId;
        result.rootRunId = runId;
        if (sessionId != null && !sessionId.isEmpty()) {
            result.sessionId = sessionId;
        } else {
            result.sessionId = validatedIncoming.sessionId;
        }
        result.correlationRef = adoptRef(validatedIncoming.correlationRef);
        result.sessionRef = adoptRef(validatedIncoming.sessionRef);
        result.processRef = adoptRef(validatedIncoming.processRef);
        result.checkpointRef = adoptRef(validatedIncoming.checkpointRef);
        if (hostScopeRef != null) {
            result.scopeRef = CorrelationValidation.validateRef(
                    hostScopeRef, List.of("scope"), false);
        }
        for (Ref ref : validatedIncoming.domainRefs) {
            if (result.domainRefs.size() >= 8) {
                break;
            }
            Ref projected = CorrelationValidation.projectRef(ref);
            projected.verified = false;
            result.domainRefs.add(projected);
        }
        for (CausalLink link : validatedIncoming.causalLinks) {
            Ref target = CorrelationValidation.projectRef(link.target);
            target.verified = false;
            result.causalLinks.add(new CausalLink(link.type, target));
        }
        CausalLink newLink = new CausalLink("links-run", new Ref(
                "praxo-core", "run", validatedIncoming.runId, "", false));
        boolean duplicate = false;
        for (CausalLink link : result.causalLinks) {
            if (CorrelationValidation.linkKey(link)
                    .equals(CorrelationValidation.linkKey(newLink))) {
                duplicate = true;
                break;
            }
        }
        if (!duplicate) {
            result.causalLinks.add(newLink);
        }
        if (result.causalLinks.size() > 16) {
            throw CorrelationException.invalid(
                    "adopted causalLinks exceed snapshot limit");
        }
        return CorrelationValidation.validateSnapshot(result, false);
    }

    private static Ref adoptRef(Ref ref) {
        if (ref == null) {
            return null;
        }
        Ref projected = CorrelationValidation.projectRef(ref);
        projected.verified = false;
        return projected;
    }

    static Snapshot adoptWorker(
            String payload,
            String localRunId,
            String sessionId,
            Ref hostScopeRef) {
        return adoptContext(
                decodeWorker(payload), localRunId, sessionId, hostScopeRef);
    }

    static Snapshot adoptMcpMeta(
            Map<String, Object> meta,
            String localRunId,
            String sessionId,
            Ref hostScopeRef) {
        return adoptContext(
                decodeMcpMeta(meta), localRunId, sessionId, hostScopeRef);
    }
}
