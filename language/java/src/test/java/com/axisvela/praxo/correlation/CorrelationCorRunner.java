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

public final class CorrelationCorRunner {
    private CorrelationCorRunner() {
    }

    public static int runAll(Path directory) throws Exception {
        Map<String, Object> fixture = Json.object(Files.readString(
                directory.resolve("cor.json"), StandardCharsets.UTF_8));
        check("0.5.0".equals(fixture.get("specVersion")), "cor specVersion");
        List<Object> cases = Json.asArray(fixture.get("cases"));
        int total = 0;
        for (Object raw : cases) {
            Map<String, Object> item = Json.asObject(raw);
            String scenario = Json.string(item.get("scenario"));
            Map<String, Object> input = item.get("input") == null
                    ? new LinkedHashMap<>()
                    : Json.asObject(item.get("input"));
            Map<String, Object> expected = Json.asObject(item.get("expect"));
            Map<String, Object> actual = scenario(scenario, input);
            if (!CorrelationVectorRunner.deepEquals(
                    CorrelationVectorRunner.normalize(actual),
                    CorrelationVectorRunner.normalize(expected))) {
                throw new AssertionError("cor " + item.get("id")
                        + " expected " + expected + " got " + actual);
            }
            total++;
        }
        return total;
    }

    public static Map<String, Object> scenario(
            String name, Map<String, Object> data) {
        return switch (name) {
            case "concurrent_runs" -> concurrentRuns(data);
            case "same_action" -> sameAction(data);
            case "delegation_fan_in" -> delegationFanIn(data);
            case "worker_retry_resume" -> workerRetryResume(data);
            case "human_vs_policy" -> humanVsPolicy(data);
            case "effect_unknown" -> effectUnknown(data);
            case "otel_off" -> otelOff(data);
            case "forged_identity" -> forgedIdentity(data);
            case "duplicate_events" -> duplicateEvents(data);
            case "kelivela_cancel" -> kelivelaCancel(data);
            case "cross_language_model" -> crossLanguageModel(data);
            case "sampling_unknown" -> samplingUnknown(data);
            case "otlp_payload" -> Map.of(
                    "status", "not-run-in-core-model",
                    "requires", "adapter lifecycle OTLP collector harness");
            case "missing_context" -> missingContext(data);
            case "identity_separation" -> identitySeparation(data);
            case "epoch_change" -> epochChange(data);
            case "nomivela_evidence" -> nomivelaEvidence(data);
            case "eidovela_profiles" -> eidovelaProfiles(data);
            case "ontovela_twin_agent" -> ontovelaTwinAgent(data);
            case "bitemporal_versions" -> bitemporalVersions(data);
            case "approval_state_change" -> approvalStateChange(data);
            case "state_kind_effect" -> stateKindEffect(data);
            case "world_ingest" -> worldIngest(data);
            case "trace_vs_world" -> traceVsWorld(data);
            default -> throw new IllegalArgumentException(
                    "unknown cor scenario " + name);
        };
    }

    private static Snapshot start(String runId, String sessionId) {
        return Correlation.startRun(null, runId, sessionId, null);
    }

    private static Map<String, Object> map(Object... entries) {
        Map<String, Object> out = new LinkedHashMap<>();
        for (int index = 0; index < entries.length; index += 2) {
            out.put((String) entries[index], entries[index + 1]);
        }
        return out;
    }

    private static Map<String, String> headers(Object... entries) {
        Map<String, String> out = new LinkedHashMap<>();
        for (int index = 0; index < entries.length; index += 2) {
            out.put((String) entries[index], (String) entries[index + 1]);
        }
        return out;
    }

    private static Map<String, Object> concurrentRuns(Map<String, Object> data) {
        List<Object> runs = new ArrayList<>();
        List<Object> actions = new ArrayList<>();
        List<Object> attempts = new ArrayList<>();
        List<Object> sessions = new ArrayList<>();
        for (Object raw : Json.asArray(data.get("runs"))) {
            Map<String, Object> row = Json.asObject(raw);
            Snapshot snap = start(Json.string(row.get("id")),
                    Json.string(row.get("session")));
            Snapshot action = Correlation.startAction(
                    snap, Json.string(row.get("action")));
            Snapshot attempt = Correlation.startAttempt(
                    action, Json.string(row.get("attempt")));
            runs.add(attempt.runId);
            actions.add(attempt.actionId);
            attempts.add(attempt.attemptId);
            sessions.add(attempt.sessionId);
        }
        return map("runIds", runs, "actionIds", actions,
                "attemptIds", attempts, "sessions", sessions,
                "distinct", new java.util.HashSet<>(runs).size() == runs.size()
                        && new java.util.HashSet<>(attempts).size() == attempts.size());
    }

    private static Map<String, Object> sameAction(Map<String, Object> data) {
        Snapshot action = Correlation.startAction(
                start("run-1", null), "action-1");
        Snapshot first = Correlation.startAttempt(action, "att-1");
        first = Correlation.addCausalLink(first, link("evaluated-by",
                "aegivela", "policyEvaluation", "eval-1"), false);
        Snapshot second = Correlation.startAttempt(first, "att-2");
        second = Correlation.addCausalLink(second, link("evaluated-by",
                "aegivela", "policyEvaluation", "eval-2"), false);
        List<Object> evaluations = new ArrayList<>();
        for (CausalLink item : second.causalLinks) {
            evaluations.add(item.target.id);
        }
        return map("actionId", second.actionId,
                "attemptIds", List.of(first.attemptId, second.attemptId),
                "evaluationIds", evaluations);
    }

    private static CausalLink link(String type, String source, String refType, String id) {
        return new CausalLink(type, new Ref(source, refType, id));
    }

    private static Map<String, Object> delegationFanIn(Map<String, Object> data) {
        Snapshot root = start(Json.string(data.get("root")), null);
        List<Snapshot> children = new ArrayList<>();
        List<Object> parents = new ArrayList<>();
        List<Object> roots = new ArrayList<>();
        for (Object raw : Json.asArray(data.get("children"))) {
            Snapshot child = Correlation.startRun(root, Json.string(raw), null, null);
            children.add(child);
            parents.add(child.parentRunId);
            roots.add(child.rootRunId);
        }
        Snapshot joined = root;
        for (Snapshot child : children) {
            joined = Correlation.addCausalLink(joined, link(
                    "links-run", "praxo-core", "run", child.runId), false);
        }
        List<Object> joinTargets = new ArrayList<>();
        for (CausalLink item : joined.causalLinks) {
            joinTargets.add(item.target.id);
        }
        return map("parentRunIds", parents, "rootRunIds", roots,
                "joinTargets", joinTargets);
    }

    private static Map<String, Object> workerRetryResume(Map<String, Object> data) {
        Map<String, Object> rawParent = map(
                "runId", "run-parent", "rootRunId", "run-parent",
                "sessionId", "sess-1",
                "scopeRef", map("source", "host", "type", "scope",
                        "id", "scope-1", "verified", true),
                "attemptId", "attempt-old");
        Snapshot parent = Correlation.decodeSnapshot(rawParent, false);
        String encoded = Correlation.encodeWorker(parent);
        Snapshot adopted = Correlation.adoptWorker(encoded, "run-worker", null, null);
        Snapshot action = Correlation.startAction(adopted, "action-worker");
        Snapshot attempt = Correlation.startAttempt(action, "att-worker");
        Map<String, Object> checkpoint = map(
                "source", "store", "type", "checkpoint", "id", "ckpt-w");
        Snapshot resumed = Correlation.resumeRun(attempt,
                "run-worker-resumed",
                CorrelationJson.decodeRef(checkpoint, List.of("checkpoint"), false),
                "resume-of", null);
        List<Object> linkTypes = new ArrayList<>();
        for (CausalLink item : adopted.causalLinks) {
            linkTypes.add(item.type);
        }
        List<Object> resumedTypes = new ArrayList<>();
        for (CausalLink item : resumed.causalLinks) {
            resumedTypes.add(item.type);
        }
        return map("localRun", adopted.runId, "localRoot", adopted.rootRunId,
                "attemptIdPreserved", !adopted.attemptId.isEmpty(),
                "linkTypes", linkTypes, "resumedRun", resumed.runId,
                "resumedTypes", resumedTypes,
                "oldAttemptVisible", !resumed.attemptId.isEmpty());
    }

    private static Map<String, Object> humanVsPolicy(Map<String, Object> data) {
        Snapshot snap = start("run-1", null);
        snap = Correlation.addCausalLink(snap, link(
                "authorized-by", "aegivela", "policyDecision", "dec-1"), false);
        snap = Correlation.addCausalLink(snap, link(
                "approved-by", "symbivela", "approval", "appr-1"), false);
        snap = Correlation.addCausalLink(snap, link(
                "human-decided-by", "symbivela", "humanDecision", "hd-1"), false);
        List<Object> linkTypes = new ArrayList<>();
        List<Object> targetTypes = new ArrayList<>();
        for (CausalLink item : snap.causalLinks) {
            linkTypes.add(item.type);
            targetTypes.add(item.target.type);
        }
        return map("linkTypes", linkTypes, "targetTypes", targetTypes);
    }

    private static RetryInput retry(String certainty) {
        RetryInput input = new RetryInput();
        input.effectCertainty = certainty;
        return input;
    }

    private static Map<String, Object> effectUnknown(Map<String, Object> data) {
        RetryInput reconciledInput = retry("unknown");
        reconciledInput.reconciled = true;
        reconciledInput.effectConfirmedAbsent = true;
        return map(
                "unknown", Correlation.authorizeRetry(retry("unknown")).toMap(),
                "reconciled", Correlation.authorizeRetry(reconciledInput).toMap(),
                "committed", Correlation.authorizeRetry(retry("committed")).toMap());
    }

    private static String errorCode(Runnable action) {
        try {
            action.run();
            return "ok";
        } catch (PraxoException error) {
            return error.code;
        }
    }

    private static Map<String, Object> otelOff(Map<String, Object> data) {
        String missing = errorCode(() -> Correlation.decodeObservation(
                Map.of("baggage", "tenant=secret")));
        Snapshot snap = Correlation.addCausalLink(start("run-1", null),
                link("observes", "kelivela", "receipt", "r-1"), false);
        return map("missingTrace", missing,
                "linkCount", snap.causalLinks.size(), "observationRequired", false);
    }

    private static Map<String, Object> forgedIdentity(Map<String, Object> data) {
        String unknown = errorCode(() -> Correlation.decodeSnapshot(
                map("runId", "run-1", "tenantId", "forged"), false));
        String missing = errorCode(() -> Correlation.decodeObservation(Map.of(
                "traceparent",
                "00-" + "0".repeat(32) + "-" + "1".repeat(16) + "-01")));
        Ref ref = CorrelationJson.decodeRef(map(
                "source", "host", "type", "scope", "id", "scope-1",
                "verified", true), null, true);
        Observation decoded = Correlation.decodeObservation(headers(
                "traceparent",
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
                "baggage", "tenant=forged"));
        return map("unknownField", unknown, "forgedTrace", missing,
                "verified", ref.verified,
                "baggageDropped", !decoded.toMap().containsKey("baggage"));
    }

    private static Map<String, Object> duplicateEvents(Map<String, Object> data) {
        Snapshot snap = start("run-1", null);
        CausalLink link = link("observes", "kelivela", "receipt", "r-1");
        Ref ref = new Ref("ontovela", "assertion", "a-1");
        snap = Correlation.addCausalLink(snap, link, false);
        snap = Correlation.addCausalLink(snap, link, false);
        snap = Correlation.addDomainRef(snap, ref, false);
        snap = Correlation.addDomainRef(snap, ref, false);
        int duplicateLinks = snap.causalLinks.size();
        int duplicateRefs = snap.domainRefs.size();
        snap = Correlation.addCausalLink(snap, link(
                "observes", "ontovela", "assertion", "a-late"), false);
        return map("duplicateLinks", duplicateLinks,
                "duplicateRefs", duplicateRefs,
                "afterLateLink", snap.causalLinks.size());
    }

    private static Map<String, Object> kelivelaCancel(Map<String, Object> data) {
        Map<String, Object> mapped = CorrelationMapping.mapOntovelaEffect(map(
                "effectId", "effect-1", "stateKind", "inferred",
                "effectCertainty", "unknown",
                "evidenceRef", map("source", "kelivela", "type", "receipt",
                        "id", "rcpt-1"),
                "cancelRequested", true, "cleanupConfirmed", false));
        Map<String, Object> ref = Json.asObject(mapped.get("effectRef"));
        return map("stateKind", mapped.get("stateKind"),
                "effectType", ref.get("type"),
                "reportedStopped", Boolean.TRUE.equals(mapped.get("cleanupConfirmed")));
    }

    private static Map<String, Object> crossLanguageModel(Map<String, Object> data) {
        Map<String, Object> first = map("runId", "run-1", "rootRunId", "run-1",
                "sessionId", "s-1");
        Map<String, Object> second = map("sessionId", "s-1", "rootRunId", "run-1",
                "runId", "run-1");
        Snapshot a = Correlation.decodeSnapshot(first, false);
        Snapshot b = Correlation.decodeSnapshot(second, false);
        boolean canonical = Correlation.canonicalJson(a.toMap())
                .equals(Correlation.canonicalJson(b.toMap()));
        boolean projection = CorrelationVectorRunner.deepEquals(
                Correlation.project(a, null).toMap(),
                Correlation.project(b, null).toMap());
        return map("canonicalStable", canonical,
                "projectionStable", projection, "nativeParityClaimed", false);
    }

    private static Map<String, Object> samplingUnknown(Map<String, Object> data) {
        Observation unsampled = Correlation.decodeObservation(Map.of(
                "traceparent",
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00"));
        Observation sampled = Correlation.decodeObservation(Map.of(
                "traceparent",
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"));
        return map("unsampledTraceValid",
                "0123456789abcdef0123456789abcdef".equals(unsampled.traceId),
                "sampled", List.of(unsampled.sampled, sampled.sampled),
                "unknownRetryAllow",
                Correlation.authorizeRetry(retry("unknown")).allowRetry);
    }

    private static Map<String, Object> missingContext(Map<String, Object> data) {
        return map(
                "observation", errorCode(() -> Correlation.decodeObservation(Map.of())),
                "worker", errorCode(() -> Correlation.decodeWorker(
                        "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}")));
    }

    private static Map<String, Object> identitySeparation(Map<String, Object> data) {
        Map<String, Object> first = CorrelationMapping.mapEidovelaContext(map(
                "issuer", "https://idp-a.example", "namespace", "ns-a",
                "subjectRef", map("id", "agent-1")), "v3");
        Map<String, Object> second = CorrelationMapping.mapEidovelaContext(map(
                "issuer", "https://idp-b.example", "namespace", "ns-b",
                "subjectRef", map("id", "agent-1")), "v3");
        String firstId = Json.string(Json.asObject(first.get("principalRef")).get("id"));
        String secondId = Json.string(Json.asObject(second.get("principalRef")).get("id"));
        return map("distinct", !firstId.equals(secondId),
                "issuers", List.of(first.get("issuer"), second.get("issuer")));
    }

    private static Map<String, Object> epochChange(Map<String, Object> data) {
        Ref first = CorrelationMapping.mapRef("nomivela", "registryAgent",
                map("id", "agent-1", "version", "epoch-1"), false);
        Ref second = CorrelationMapping.mapRef("nomivela", "registryAgent",
                map("id", "agent-1", "version", "epoch-2"), false);
        Snapshot action = Correlation.startAction(start("run-1", null), "action-1");
        Snapshot att1 = Correlation.startAttempt(action, "att-1");
        Snapshot att2 = Correlation.startAttempt(
                Correlation.startAttempt(action, "att-1"), "att-2");
        return map("distinctEpochRefs", first.toMap().equals(second.toMap()) ? 0 : 1,
                "attempts", List.of(att1.attemptId, att2.attemptId));
    }

    private static Map<String, Object> nomivelaEvidence(Map<String, Object> data) {
        Snapshot snap = start("run-1", null);
        Ref one = CorrelationMapping.mapNomivelaEvidence(map(
                "source", "registry-a", "correlationId", "c-1"));
        Ref two = CorrelationMapping.mapNomivelaEvidence(map(
                "source", "registry-b", "correlationId", "c-1"));
        snap = Correlation.addDomainRef(Correlation.addDomainRef(snap, one, false), two, false);
        int distinct = snap.domainRefs.size();
        snap = Correlation.addDomainRef(snap, one, false);
        return map("distinctFacts", distinct,
                "redeliveryCount", snap.domainRefs.size() - 1);
    }

    private static Map<String, Object> eidovelaProfiles(Map<String, Object> data) {
        Map<String, Object> v3 = CorrelationMapping.mapEidovelaContext(map(
                "issuer", "idp", "namespace", "ns-1",
                "subjectRef", map("id", "user-1")), "v3");
        Map<String, Object> v2 = CorrelationMapping.mapEidovelaContext(map(
                "issuer", "idp", "subjectRef", map("id", "user-1"),
                "tenant_id", "legacy"), "v2");
        String rejected = errorCode(() -> CorrelationMapping.mapEidovelaContext(map(
                "issuer", "idp", "namespace", "ns-1", "tenant_id", "legacy",
                "subjectRef", map("id", "user-1")), "v3"));
        return map("v3Namespace", v3.get("namespace"),
                "v2Namespace", v2.get("namespace"),
                "v2RawTenant", v2.get("rawTenantClaim"),
                "v3LegacyRejected", rejected);
    }

    private static Map<String, Object> ontovelaTwinAgent(Map<String, Object> data) {
        Ref twin = CorrelationMapping.mapRef("ontovela", "twin",
                map("id", "agent-1"), false);
        Ref agent = CorrelationMapping.mapRef("nomivela", "registryAgent",
                map("id", "agent-1"), false);
        String observed = errorCode(() -> CorrelationMapping.mapOntovelaAssertion(map(
                "id", "assert-1", "source", "unverified", "stateKind", "observed",
                "sourceVerified", false, "sourceClass", "independent-observer",
                "evidenceRef", map("source", "kelivela", "type", "receipt",
                        "id", "r-1"))));
        return map("refsDistinct", !twin.toMap().equals(agent.toMap()),
                "unauthorizedObserved", observed);
    }

    private static Map<String, Object> bitemporalVersions(Map<String, Object> data) {
        Snapshot snap = start("run-1", null);
        snap = Correlation.addDomainRef(snap, new Ref(
                "aegivela", "policyDecision", "dec-1", "1"), false);
        snap = Correlation.addDomainRef(snap, new Ref(
                "aegivela", "policyDecision", "dec-1", "2"), false);
        List<Object> versions = new ArrayList<>();
        for (Ref ref : snap.domainRefs) {
            versions.add(ref.version);
        }
        return map("distinctVersions", snap.domainRefs.size(), "versions", versions);
    }

    private static Map<String, Object> approvalStateChange(Map<String, Object> data) {
        Snapshot snap = Correlation.addCausalLink(start("run-1", null),
                link("approved-by", "symbivela", "approval", "appr-1"), false);
        Map<String, Object> stale = CorrelationMapping.mapOntovelaAssertion(map(
                "id", "assert-1", "source", "sensor", "stateKind", "observed",
                "basisStatus", "stale", "sourceVerified", true,
                "sourceClass", "independent-observer",
                "evidenceRef", map("source", "kelivela", "type", "receipt",
                        "id", "r-1")));
        snap = Correlation.addCausalLink(snap,
                link("evaluated-by", "aegivela", "policyEvaluation", "eval-2"), false);
        List<Object> types = new ArrayList<>();
        for (CausalLink item : snap.causalLinks) {
            types.add(item.type);
        }
        return map("basisStatus", stale.get("basisStatus"), "linkTypes", types);
    }

    private static Map<String, Object> stateKindEffect(Map<String, Object> data) {
        Map<String, Object> mapped = CorrelationMapping.mapOntovelaEffect(map(
                "effectId", "effect-1", "stateKind", "simulated",
                "evidenceRef", map("source", "kelivela", "type", "receipt",
                        "id", "r-1")));
        Map<String, Object> ref = Json.asObject(mapped.get("effectRef"));
        return map("stateKind", mapped.get("stateKind"),
                "effectType", ref.get("type"),
                "unknownRetryAllow",
                Correlation.authorizeRetry(retry("unknown")).allowRetry);
    }

    private static Map<String, Object> worldIngest(Map<String, Object> data) {
        Map<String, Object> mapped = CorrelationMapping.mapOntovelaEffect(map(
                "effectId", "effect-1", "stateKind", "reported",
                "evidenceRef", map("source", "kelivela", "type", "receipt",
                        "id", "r-1")));
        Ref effectRef = CorrelationJson.decodeRef(
                mapped.get("effectRef"), null, false);
        Snapshot snap = start("run-1", null);
        snap = Correlation.addDomainRef(snap, effectRef, false);
        snap = Correlation.addDomainRef(snap, effectRef, false);
        int effects = snap.domainRefs.size();
        snap = Correlation.addDomainRef(snap, new Ref(
                "ontovela", "assertion", "effect:effect-1"), false);
        snap = Correlation.addDomainRef(snap, new Ref(
                "ontovela", "assertion", "effect:effect-1:alt"), false);
        return map("sameEffectCount", effects,
                "assertionCount", snap.domainRefs.size() - effects);
    }

    private static Map<String, Object> traceVsWorld(Map<String, Object> data) {
        Observation decoded = Correlation.decodeObservation(Map.of(
                "traceparent",
                "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01"));
        Map<String, Object> envelope = CorrelationMapping.mapHarmovelaEnvelope(map(
                "id", "env-1", "source", "symbivela",
                "causation_id", "env-0", "correlation_id", "corr-1"));
        List<Object> links = Json.asArray(envelope.get("causalLinks"));
        Map<String, Object> first = Json.asObject(links.get(0));
        return map("traceLinks", decoded.toMap().containsKey("causalLinks") ? 1 : 0,
                "causationLinks", links.size(),
                "causationType", first.get("type"));
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
