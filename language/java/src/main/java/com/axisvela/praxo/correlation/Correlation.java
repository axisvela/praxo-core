package com.axisvela.praxo.correlation;

import java.security.SecureRandom;
import java.util.List;
import java.util.Map;

public final class Correlation {
    private static final SecureRandom RANDOM = new SecureRandom();
    public static final String SPEC_VERSION = "0.5.0";
    public static final String PROFILE_NAME = "execution-correlation";
    public static final String PROPAGATION_VERSION = "0.5.0";
    public static final String PROPAGATION_KIND = "praxo/correlation";
    public static final String MCP_META_KEY = "praxo.correlation/0.5.0";
    public static final String ERROR_INVALID = CorrelationException.INVALID_CODE;
    public static final String ERROR_CONFLICT = CorrelationException.CONFLICT_CODE;
    public static final int MAX_SNAPSHOT_BYTES = 4096;
    public static final int MAX_ENVELOPE_BYTES = 4096;
    public static final int MAX_DOMAIN_REFS = 32;
    public static final int MAX_CAUSAL_LINKS = 16;
    public static final int MAX_WORKER_ENVELOPE_DOMAIN_REFS = 8;
    public static final int MAX_PROPAGATION_CAUSAL_LINKS = 8;
    public static final int MAX_ID_LENGTH = 128;
    public static final int MAX_SESSION_ID_LENGTH = 128;
    public static final int MAX_REF_ID_LENGTH = 256;
    public static final int MAX_REF_VERSION_LENGTH = 64;
    public static final int MAX_TRACESTATE_BYTES = 512;
    public static final int MAX_TRACESTATE_MEMBERS = 32;

    private Correlation() {
    }

    public static String validateId(String value) {
        return CorrelationValidation.validateId(value);
    }

    public static Ref validateRef(
            Ref ref, List<String> allowedTypes, boolean untrusted) {
        return CorrelationValidation.validateRef(ref, allowedTypes, untrusted);
    }

    public static Ref projectRef(Ref ref) {
        return CorrelationValidation.projectRef(ref);
    }

    public static Snapshot validateSnapshot(Snapshot snapshot) {
        return CorrelationValidation.validateSnapshot(snapshot, false);
    }

    public static Snapshot validateSnapshotUntrusted(Snapshot snapshot) {
        return CorrelationValidation.validateSnapshot(snapshot, true);
    }

    public static Snapshot validateSnapshot(Snapshot snapshot, boolean untrusted) {
        return CorrelationValidation.validateSnapshot(snapshot, untrusted);
    }

    public static Snapshot decodeSnapshot(Object value, boolean untrusted) {
        return CorrelationJson.decodeSnapshot(value, untrusted);
    }

    public static Projection project(Snapshot snapshot, ProjectionOptions options) {
        return CorrelationValidation.project(snapshot, options);
    }

    public static CausalLink validateCausalLink(
            CausalLink link, boolean untrusted) {
        return CorrelationValidation.validateLink(link, untrusted);
    }

    public static CausalLink decodeCausalLink(Object value, boolean untrusted) {
        return CorrelationJson.decodeCausalLink(value, untrusted);
    }

    public static HostContext decodeHostContext(Object value) {
        return CorrelationJson.decodeHostContext(value);
    }

    public static Snapshot startRun(
            Snapshot parent, String runId, String sessionId, HostContext host) {
        return CorrelationTransitions.startRun(parent, runId, sessionId, host);
    }

    public static Snapshot startAction(Snapshot snapshot, String actionId) {
        return CorrelationTransitions.startAction(snapshot, actionId);
    }

    public static Snapshot startAttempt(Snapshot snapshot, String attemptId) {
        return CorrelationTransitions.startAttempt(snapshot, attemptId);
    }

    public static RetryDecision authorizeRetry(RetryInput input) {
        return CorrelationTransitions.authorizeRetry(input);
    }

    public static Snapshot resumeRun(
            Snapshot previous,
            String newRunId,
            Ref checkpointRef,
            String relation,
            Ref hostScopeRef) {
        return CorrelationTransitions.resumeRun(
                previous, newRunId, checkpointRef, relation, hostScopeRef);
    }

    public static Snapshot addCausalLink(
            Snapshot snapshot, CausalLink link, boolean untrusted) {
        return CorrelationTransitions.addCausalLink(snapshot, link, untrusted);
    }

    public static Snapshot addDomainRef(
            Snapshot snapshot, Ref ref, boolean untrusted) {
        return CorrelationTransitions.addDomainRef(snapshot, ref, untrusted);
    }

    public static Snapshot resolveContext(
            Snapshot explicit, Snapshot ambient, boolean untrustedExplicit) {
        return CorrelationTransitions.resolveContext(
                explicit, ambient, untrustedExplicit);
    }

    public static TraceParent parseTraceParent(String value) {
        return CorrelationPropagation.parseTraceParent(value);
    }

    public static String formatTraceParent(String traceId, String spanId) {
        return CorrelationPropagation.formatTraceParent(
                traceId, spanId, "01");
    }

    public static String formatTraceParent(
            String traceId, String spanId, String flags) {
        return CorrelationPropagation.formatTraceParent(
                traceId, spanId, flags);
    }

    public static List<TraceStateMember> validateTraceState(String value) {
        return CorrelationPropagation.validateTraceState(value);
    }

    public static List<TraceStateMember> parseTraceState(String value) {
        if (value == null) {
            throw CorrelationException.invalid(
                    "tracestate must be a string");
        }
        return CorrelationPropagation.validateTraceState(value);
    }

    public static String formatTraceState(List<TraceStateMember> members) {
        return CorrelationPropagation.formatTraceState(members);
    }

    public static String newId() {
        byte[] bytes = new byte[16];
        RANDOM.nextBytes(bytes);
        bytes[6] = (byte) ((bytes[6] & 0x0f) | 0x40);
        bytes[8] = (byte) ((bytes[8] & 0x3f) | 0x80);
        StringBuilder out = new StringBuilder(36);
        for (int index = 0; index < bytes.length; index++) {
            if (index == 4 || index == 6 || index == 8 || index == 10) {
                out.append('-');
            }
            out.append(Character.forDigit((bytes[index] >> 4) & 0xf, 16));
            out.append(Character.forDigit(bytes[index] & 0xf, 16));
        }
        return out.toString();
    }

    public static Map<String, String> encodeObservation(
            String traceId,
            String spanId,
            String flags,
            String traceState) {
        return CorrelationPropagation.encodeObservation(
                traceId, spanId, flags, traceState);
    }

    public static Map<String, String> encodeObservationFromTraceParent(
            String traceParent, String traceState) {
        return CorrelationPropagation.encodeObservationFromTraceParent(
                traceParent, traceState);
    }

    public static Observation decodeObservation(Map<String, String> headers) {
        return CorrelationPropagation.decodeObservation(headers);
    }

    public static Envelope encodeEnvelope(Snapshot snapshot) {
        return CorrelationPropagation.encodeEnvelope(snapshot);
    }

    public static Snapshot decodeEnvelope(Envelope envelope) {
        return CorrelationPropagation.decodeEnvelope(envelope);
    }

    public static Snapshot decodeEnvelope(Object value) {
        return CorrelationPropagation.decodeEnvelopeValue(value);
    }

    public static String encodeWorker(Snapshot snapshot) {
        return CorrelationPropagation.encodeWorker(snapshot);
    }

    public static Snapshot decodeWorker(String payload) {
        return CorrelationPropagation.decodeWorker(payload);
    }

    public static Map<String, Object> encodeMcpMeta(Snapshot snapshot) {
        return CorrelationPropagation.encodeMcpMeta(snapshot);
    }

    public static Snapshot decodeMcpMeta(Map<String, Object> meta) {
        return CorrelationPropagation.decodeMcpMeta(meta);
    }

    public static Snapshot adoptContext(
            Snapshot incoming,
            String localRunId,
            String sessionId,
            Ref hostScopeRef) {
        return CorrelationPropagation.adoptContext(
                incoming, localRunId, sessionId, hostScopeRef);
    }

    public static Snapshot adoptWorker(
            String payload,
            String localRunId,
            String sessionId,
            Ref hostScopeRef) {
        return CorrelationPropagation.adoptWorker(
                payload, localRunId, sessionId, hostScopeRef);
    }

    public static Snapshot adoptMcpMeta(
            Map<String, Object> meta,
            String localRunId,
            String sessionId,
            Ref hostScopeRef) {
        return CorrelationPropagation.adoptMcpMeta(
                meta, localRunId, sessionId, hostScopeRef);
    }

    public static String canonicalJson(Object value) {
        return CorrelationJson.canonicalJson(value);
    }
}
