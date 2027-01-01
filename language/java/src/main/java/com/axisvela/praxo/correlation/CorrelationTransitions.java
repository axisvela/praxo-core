package com.axisvela.praxo.correlation;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

final class CorrelationTransitions {
    private CorrelationTransitions() {
    }

    static Snapshot startRun(
            Snapshot parent,
            String runId,
            String sessionId,
            HostContext host) {
        String validatedRunId = CorrelationValidation.validateId(runId);
        HostContext actualHost = host == null ? new HostContext() : host;
        Ref scopeRef = hostRef(actualHost.scopeRef, List.of("scope"));
        Ref correlationRef = hostRef(
                actualHost.correlationRef, List.of("correlation"));
        Ref sessionRef = hostRef(actualHost.sessionRef, List.of("session"));
        Ref processRef = hostRef(actualHost.processRef, List.of("process"));
        Snapshot result = new Snapshot();
        result.runId = validatedRunId;
        result.rootRunId = validatedRunId;
        if (sessionId != null) {
            result.sessionId = sessionId;
        }
        if (parent != null) {
            Snapshot validatedParent = CorrelationValidation.validateSnapshot(
                    parent, false);
            if (validatedParent.runId.isEmpty()) {
                throw CorrelationException.invalid("parent run has no runId");
            }
            if (validatedParent.runId.equals(validatedRunId)) {
                throw CorrelationException.invalid(
                        "spawn runId must differ from parent runId");
            }
            result = new Snapshot();
            result.runId = validatedRunId;
            result.rootRunId = validatedParent.rootRunId.isEmpty()
                    ? validatedParent.runId : validatedParent.rootRunId;
            result.parentRunId = validatedParent.runId;
            result.scopeRef = copyRef(validatedParent.scopeRef);
            result.correlationRef = copyRef(validatedParent.correlationRef);
            result.processRef = copyRef(validatedParent.processRef);
            result.sessionRef = copyRef(validatedParent.sessionRef);
            result.sessionId = sessionId != null
                    ? sessionId : validatedParent.sessionId;
        }
        if (scopeRef != null) {
            result.scopeRef = scopeRef;
        }
        if (correlationRef != null) {
            result.correlationRef = correlationRef;
        }
        if (sessionRef != null) {
            result.sessionRef = sessionRef;
        }
        if (processRef != null) {
            result.processRef = processRef;
        }
        return CorrelationValidation.validateSnapshot(result, false);
    }

    private static Ref hostRef(Ref ref, List<String> allowed) {
        return ref == null ? null : CorrelationValidation.validateRef(
                ref, allowed, false);
    }

    private static Ref copyRef(Ref ref) {
        return ref == null ? null : ref.copy();
    }

    static Snapshot startAction(Snapshot snapshot, String actionId) {
        Snapshot result = CorrelationValidation.validateSnapshot(snapshot, false);
        result.actionId = CorrelationValidation.validateId(actionId);
        result.attemptId = "";
        return CorrelationValidation.validateSnapshot(result, false);
    }

    static Snapshot startAttempt(Snapshot snapshot, String attemptId) {
        Snapshot result = CorrelationValidation.validateSnapshot(snapshot, false);
        if (result.actionId.isEmpty()) {
            throw CorrelationException.invalid("attempt requires actionId");
        }
        String validatedAttempt = CorrelationValidation.validateId(attemptId);
        if (validatedAttempt.equals(result.attemptId)) {
            throw CorrelationException.invalid(
                    "attemptId must be fresh per dispatch");
        }
        result.attemptId = validatedAttempt;
        return CorrelationValidation.validateSnapshot(result, false);
    }

    static RetryDecision authorizeRetry(RetryInput input) {
        if (input == null) {
            throw CorrelationException.invalid("retry input must be an object");
        }
        String certainty = input.effectCertainty == null
                ? "" : input.effectCertainty;
        if (!CorrelationValidation.EFFECT_CERTAINTIES.contains(certainty)) {
            throw CorrelationException.invalid("unknown effectCertainty");
        }
        if ("committed".equals(certainty)) {
            return new RetryDecision(false, "committed-effect");
        }
        if ("not-started".equals(certainty)
                || "proven-no-effect".equals(certainty)) {
            return new RetryDecision(true, "no-effect-evidence");
        }
        if (input.reconciled && input.effectConfirmedAbsent) {
            return new RetryDecision(true, "reconciled-absent");
        }
        if (input.idempotent && input.hasIdempotencyKey) {
            return new RetryDecision(true, "idempotency-key");
        }
        return new RetryDecision(false, "unknown-effect-no-idempotency");
    }

    static Snapshot resumeRun(
            Snapshot previous,
            String newRunId,
            Ref checkpointRef,
            String relation,
            Ref hostScopeRef) {
        Snapshot validatedPrevious = CorrelationValidation.validateSnapshot(
                previous, false);
        if (validatedPrevious.runId.isEmpty()) {
            throw CorrelationException.invalid("previous run has no runId");
        }
        String validatedNewRun = CorrelationValidation.validateId(newRunId);
        if (validatedNewRun.equals(validatedPrevious.runId)) {
            throw CorrelationException.invalid(
                    "resume must mint a new runId");
        }
        String actualRelation = relation == null || relation.isEmpty()
                ? "resume-of" : relation;
        if (!"resume-of".equals(actualRelation)
                && !"retry-of".equals(actualRelation)) {
            throw CorrelationException.invalid(
                    "resume relation must be resume-of or retry-of");
        }
        Snapshot result = new Snapshot();
        result.runId = validatedNewRun;
        result.rootRunId = validatedNewRun;
        result.causalLinks.add(new CausalLink(
                actualRelation,
                new Ref("praxo-core", "run", validatedPrevious.runId,
                        "", true)));
        if (checkpointRef != null) {
            Ref cref = CorrelationValidation.validateRef(
                    checkpointRef, List.of("checkpoint"), false);
            result.checkpointRef = cref.copy();
            result.causalLinks.add(new CausalLink(
                    actualRelation, cref.copy()));
        }
        result.sessionId = validatedPrevious.sessionId;
        if (validatedPrevious.correlationRef != null) {
            result.correlationRef = validatedPrevious.correlationRef.copy();
        }
        if (validatedPrevious.processRef != null) {
            result.processRef = validatedPrevious.processRef.copy();
        }
        if (hostScopeRef != null) {
            result.scopeRef = CorrelationValidation.validateRef(
                    hostScopeRef, List.of("scope"), false);
        }
        return CorrelationValidation.validateSnapshot(result, false);
    }

    static Snapshot addCausalLink(
            Snapshot snapshot, CausalLink link, boolean untrusted) {
        Snapshot result = CorrelationValidation.validateSnapshot(snapshot, false);
        CausalLink item = CorrelationValidation.validateLink(link, untrusted);
        String key = CorrelationValidation.linkKey(item);
        for (CausalLink existing : result.causalLinks) {
            if (CorrelationValidation.linkKey(existing).equals(key)) {
                return CorrelationValidation.validateSnapshot(result, false);
            }
        }
        if (result.causalLinks.size() >= 16) {
            throw CorrelationException.invalid("causalLinks limit reached");
        }
        result.causalLinks.add(item);
        return CorrelationValidation.validateSnapshot(result, false);
    }

    static Snapshot addDomainRef(
            Snapshot snapshot, Ref ref, boolean untrusted) {
        Snapshot result = CorrelationValidation.validateSnapshot(snapshot, false);
        Ref item = CorrelationValidation.validateRef(ref, null, untrusted);
        String key = CorrelationValidation.refKey(item);
        for (int index = 0; index < result.domainRefs.size(); index++) {
            Ref existing = result.domainRefs.get(index);
            if (CorrelationValidation.refKey(existing).equals(key)) {
                existing.verified = existing.verified && item.verified;
                return CorrelationValidation.validateSnapshot(result, false);
            }
        }
        if (result.domainRefs.size() >= 32) {
            throw CorrelationException.invalid("domainRefs limit reached");
        }
        result.domainRefs.add(item);
        return CorrelationValidation.validateSnapshot(result, false);
    }

    static Snapshot resolveContext(
            Snapshot explicit, Snapshot ambient, boolean untrustedExplicit) {
        if (explicit == null && ambient == null) {
            throw CorrelationException.invalid("no context provided");
        }
        Snapshot a = ambient == null ? null
                : CorrelationValidation.validateSnapshot(ambient, false);
        Snapshot e = explicit == null ? null
                : CorrelationValidation.validateSnapshot(explicit, untrustedExplicit);
        if (e == null) {
            return a.copy();
        }
        if (a == null) {
            return e.copy();
        }
        checkConflict(a.runId, e.runId, "runId");
        checkConflict(a.rootRunId, e.rootRunId, "rootRunId");
        checkConflict(a.sessionId, e.sessionId, "sessionId");
        checkConflict(a.parentRunId, e.parentRunId, "parentRunId");
        checkRefConflict(a.scopeRef, e.scopeRef, "scopeRef");
        checkRefConflict(a.correlationRef, e.correlationRef, "correlationRef");
        checkRefConflict(a.sessionRef, e.sessionRef, "sessionRef");
        checkRefConflict(a.processRef, e.processRef, "processRef");
        checkRefConflict(a.checkpointRef, e.checkpointRef, "checkpointRef");
        Snapshot merged = a.copy();
        if (merged.runId.isEmpty()) {
            merged.runId = e.runId;
        }
        if (merged.rootRunId.isEmpty()) {
            merged.rootRunId = e.rootRunId;
        }
        if (merged.sessionId.isEmpty()) {
            merged.sessionId = e.sessionId;
        }
        if (merged.parentRunId.isEmpty()) {
            merged.parentRunId = e.parentRunId;
        }
        if (!e.actionId.isEmpty()) {
            merged.actionId = e.actionId;
        }
        if (!e.attemptId.isEmpty()) {
            merged.attemptId = e.attemptId;
        }
        merged.scopeRef = mergeRefPair(a.scopeRef, e.scopeRef);
        merged.correlationRef = mergeRefPair(a.correlationRef, e.correlationRef);
        merged.sessionRef = mergeRefPair(a.sessionRef, e.sessionRef);
        merged.processRef = mergeRefPair(a.processRef, e.processRef);
        merged.checkpointRef = mergeRefPair(a.checkpointRef, e.checkpointRef);
        Map<String, Ref> domain = new LinkedHashMap<>();
        for (Ref ref : a.domainRefs) {
            domain.putIfAbsent(CorrelationValidation.refKey(ref), ref.copy());
        }
        for (Ref ref : e.domainRefs) {
            String key = CorrelationValidation.refKey(ref);
            Ref existing = domain.get(key);
            if (existing != null) {
                existing.verified = existing.verified || ref.verified;
            } else {
                domain.put(key, ref.copy());
            }
        }
        if (!domain.isEmpty()) {
            merged.domainRefs = new ArrayList<>(domain.values());
        }
        Map<String, CausalLink> links = new LinkedHashMap<>();
        for (CausalLink link : a.causalLinks) {
            links.put(CorrelationValidation.linkKey(link), link.copy());
        }
        for (CausalLink link : e.causalLinks) {
            links.put(CorrelationValidation.linkKey(link), link.copy());
        }
        if (!links.isEmpty()) {
            merged.causalLinks = new ArrayList<>(links.values());
        }
        return CorrelationValidation.validateSnapshot(merged, false);
    }

    private static void checkConflict(String left, String right, String field) {
        if (!left.isEmpty() && !right.isEmpty() && !left.equals(right)) {
            throw CorrelationException.conflict(
                    "explicit and ambient disagree on " + field);
        }
    }

    private static void checkRefConflict(Ref left, Ref right, String field) {
        if (left != null && right != null
                && !CorrelationValidation.refKey(left)
                        .equals(CorrelationValidation.refKey(right))) {
            throw CorrelationException.conflict(
                    "explicit and ambient disagree on " + field);
        }
    }

    private static Ref mergeRefPair(Ref ambient, Ref explicit) {
        if (ambient != null && explicit != null) {
            Ref merged = explicit.copy();
            merged.verified = ambient.verified && explicit.verified;
            return merged;
        }
        if (explicit != null) {
            return explicit.copy();
        }
        return ambient == null ? null : ambient.copy();
    }
}
