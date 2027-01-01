package com.axisvela.praxo.correlation;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.util.Json;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

public final class CorrelationSemanticsSelfTest {
    private CorrelationSemanticsSelfTest() {
    }

    public static void main(String[] args) throws Exception {
        validationSemantics();
        transitionSemantics();
        propagationSemantics();
        System.out.println("correlation semantics ok");
    }

    private static Map<String, Object> object(String json) {
        return Json.object(json);
    }

    private static void validationSemantics() {
        Map<String, Object> valid = object("""
                {"runId":"run-root","rootRunId":"run-root","sessionId":"session-1",
                 "scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true},
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-1","verified":true}}
                """);
        Snapshot snapshot = Correlation.decodeSnapshot(valid, false);
        check(snapshot.runId.equals("run-root"), "run id");
        check(Correlation.decodeSnapshot(snapshot.toMap(), false).toMap()
                .equals(snapshot.toMap()), "round trip");
        for (String bad : List.of(
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"tenantId\":\"x\"}",
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"traceId\":\"x\"}",
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"parentRunId\":\"r\"}",
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"scopeRef\":null}",
                "{\"runId\":\"bad\\u0000id\",\"rootRunId\":\"r\"}",
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"sessionId\":\"bad\\u0001s\"}")) {
            expectInvalid(() -> Correlation.decodeSnapshot(object(bad), false));
        }
        Ref parsed = CorrelationJson.decodeRef(object(
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"scope-1\",\"version\":\"1\",\"verified\":true}"),
                List.of("scope"), false);
        check(parsed.verified, "trusted ref");
        Ref untrusted = CorrelationJson.decodeRef(parsed.toMap(), List.of("scope"), true);
        check(!untrusted.verified, "untrusted ref");
        check(!Correlation.projectRef(parsed).toProjectedMap().containsKey("verified"),
                "projected ref no verified");
        for (String bad : List.of(
                "{\"source\":\"host\",\"type\":\"unknown\",\"id\":\"x\"}",
                "{\"source\":\"UPPER\",\"type\":\"scope\",\"id\":\"x\"}",
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"\"}",
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\" x\"}",
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"" + "x".repeat(257) + "\"}",
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"x\",\"version\":\"\"}",
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"x\",\"verified\":\"yes\"}",
                "{\"source\":\"host\",\"type\":\"scope\",\"id\":\"x\",\"extra\":1}",
                "\"not-an-object\"")) {
            expectInvalid(() -> CorrelationJson.decodeRef(
                    Json.parse(bad), List.of("scope"), false));
        }
        expectInvalid(() -> CorrelationJson.decodeRef(parsed.toMap(),
                List.of("process"), false));
        Map<String, Object> dedup = object("""
                {"runId":"run-root","rootRunId":"run-root",
                 "domainRefs":[{"source":"praxo-core","type":"policyDecision","id":"dec-1","verified":true},
                               {"source":"praxo-core","type":"policyDecision","id":"dec-1","verified":true}],
                 "causalLinks":[{"type":"authorized-by","target":{"source":"praxo-core","type":"policyDecision","id":"dec-1","verified":true}},
                                {"type":"authorized-by","target":{"source":"praxo-core","type":"policyDecision","id":"dec-1","verified":true}}]}
                """);
        Snapshot deduped = Correlation.decodeSnapshot(dedup, false);
        check(deduped.domainRefs.size() == 1 && deduped.causalLinks.size() == 1, "dedupe");
        Snapshot added = Correlation.addCausalLink(deduped, new CausalLink(
                "evaluated-by", new Ref("aegivela", "policyEvaluation", "eval-1",
                        "", true)), true);
        check(added.causalLinks.size() == 2 && !added.causalLinks.get(1).target.verified,
                "untrusted link");
        for (String badLink : List.of(
                "{\"type\":\"authorized-by\",\"target\":{\"source\":\"praxo-core\",\"type\":\"approval\",\"id\":\"a\"}}",
                "{\"type\":\"unknown\",\"target\":{\"source\":\"praxo-core\",\"type\":\"policyDecision\",\"id\":\"a\"}}",
                "{\"type\":\"authorized-by\",\"target\":{\"source\":\"praxo-core\",\"type\":\"policyDecision\",\"id\":\"a\"},\"extra\":1}")) {
            expectInvalid(() -> Correlation.decodeCausalLink(
                    Json.parse(badLink), false));
        }
        Snapshot human = Correlation.addCausalLink(deduped, new CausalLink(
                "human-decided-by", new Ref("symbivela", "humanDecision", "human-1")),
                false);
        check(human.causalLinks.get(1).type.equals("human-decided-by"), "human link");
        Snapshot verified = Correlation.addDomainRef(snapshot,
                new Ref("ontovela", "assertion", "assert-1", "", true), false);
        check(verified.domainRefs.get(0).verified, "verified domain ref");
        Snapshot downgraded = Correlation.addDomainRef(verified,
                new Ref("ontovela", "assertion", "assert-1", "", true), true);
        check(!downgraded.domainRefs.get(0).verified, "downgrade");
        check(Correlation.addDomainRef(verified,
                new Ref("ontovela", "assertion", "assert-1", "", true), false)
                .domainRefs.size() == 1, "duplicate domain ref");
        List<String> refs = new ArrayList<>();
        for (int index = 0; index < 32; index++) {
            refs.add("{\"source\":\"praxo-core\",\"type\":\"operation\",\"id\":\"op-" + index + "\"}");
        }
        Snapshot full = Correlation.decodeSnapshot(object(
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"domainRefs\":["
                        + String.join(",", refs) + "]}"), false);
        check(full.domainRefs.size() == 32, "32 refs");
        expectInvalid(() -> Correlation.addDomainRef(full,
                new Ref("praxo-core", "operation", "new"), false));
        List<String> links = new ArrayList<>();
        for (int index = 0; index < 17; index++) {
            links.add("{\"type\":\"authorized-by\",\"target\":{\"source\":\"praxo-core\",\"type\":\"policyDecision\",\"id\":\"d-"
                    + index + "\"}}");
        }
        expectInvalid(() -> Correlation.decodeSnapshot(object(
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"causalLinks\":["
                        + String.join(",", links) + "]}"), false));
        List<String> oversized = new ArrayList<>();
        for (int index = 0; index < 32; index++) {
            oversized.add("{\"source\":\"praxo-core\",\"type\":\"snapshot\",\"id\":\""
                    + String.format("%02d", index) + "x".repeat(248) + "\"}");
        }
        expectInvalid(() -> Correlation.decodeSnapshot(object(
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"domainRefs\":["
                        + String.join(",", oversized) + "]}"), false));
        check(Correlation.validateId("run-1").equals("run-1"), "valid id");
        for (String bad : List.of("bad\u0000id", "bad\nid", "bad\u007fid")) {
            expectInvalid(() -> Correlation.validateId(bad));
        }
    }

    private static void transitionSemantics() {
        Map<String, Object> host = object("""
                {"scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true},
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-1"}}
                """);
        Snapshot root = Correlation.startRun(null, "run-root", "session-1",
                Correlation.decodeHostContext(host));
        check(root.rootRunId.equals("run-root") && root.parentRunId.isEmpty(),
                "root");
        Snapshot child = Correlation.startRun(root, "run-child", null,
                Correlation.decodeHostContext(object(
                        "{\"processRef\":{\"source\":\"rheovela\",\"type\":\"process\",\"id\":\"work-1\"}}")));
        check(child.rootRunId.equals("run-root") && child.parentRunId.equals("run-root")
                && child.sessionId.equals("session-1") && child.processRef.id.equals("work-1"),
                "child");
        expectInvalid(() -> Correlation.startRun(root, "run-root", null, null));
        expectInvalid(() -> Correlation.startRun(root, "run-child", null,
                Correlation.decodeHostContext(object(
                        "{\"scopeRef\":{\"source\":\"host\",\"type\":\"trust\",\"id\":\"x\"}}"))));
        expectInvalid(() -> Correlation.decodeHostContext(object("{\"other\":1}")));
        Snapshot action = Correlation.startAction(root, "action-1");
        check(action.actionId.equals("action-1") && action.attemptId.isEmpty(), "action");
        Snapshot attempt = Correlation.startAttempt(action, "attempt-1");
        expectInvalid(() -> Correlation.startAttempt(attempt, "attempt-1"));
        check(Correlation.startAttempt(attempt, "attempt-2").attemptId.equals("attempt-2"),
                "fresh attempt");
        expectInvalid(() -> Correlation.startAttempt(root, "attempt-1"));
        check(Correlation.authorizeRetry(retry("committed")).reason.equals("committed-effect"),
                "committed");
        check(Correlation.authorizeRetry(retry("not-started")).allowRetry, "not started");
        check(!Correlation.authorizeRetry(retry("unknown")).allowRetry, "unknown");
        RetryInput idem = retry("unknown");
        idem.idempotent = true;
        idem.hasIdempotencyKey = true;
        check(Correlation.authorizeRetry(idem).reason.equals("idempotency-key"), "idempotent");
        RetryInput reconciled = retry("unknown");
        reconciled.reconciled = true;
        reconciled.effectConfirmedAbsent = true;
        check(Correlation.authorizeRetry(reconciled).reason.equals("reconciled-absent"),
                "reconciled");
        RetryInput invalidRetry = new RetryInput();
        invalidRetry.effectCertainty = "maybe";
        expectInvalid(() -> Correlation.authorizeRetry(invalidRetry));
        Snapshot resumed = Correlation.resumeRun(root, "run-new",
                new Ref("store", "checkpoint", "ckpt-1", "3"), "resume-of", null);
        check(resumed.runId.equals("run-new") && resumed.parentRunId.isEmpty()
                && resumed.scopeRef == null && resumed.sessionId.equals("session-1")
                && resumed.causalLinks.size() == 2
                && resumed.causalLinks.get(0).type.equals("resume-of"), "resume");
        Snapshot retried = Correlation.resumeRun(root, "run-retry", null, "retry-of",
                new Ref("host", "scope", "scope-new", "", true));
        check(retried.causalLinks.get(0).type.equals("retry-of")
                && retried.scopeRef.id.equals("scope-new"), "retry");
        expectInvalid(() -> Correlation.resumeRun(root, "run-root", null, "resume-of", null));
        expectInvalid(() -> Correlation.resumeRun(root, "run-2", null, "spawn-of", null));
        Map<String, Object> ambientRaw = object("""
                {"runId":"run-1","rootRunId":"run-1","sessionId":"session-1",
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-1","verified":true}}
                """);
        Snapshot ambient = Correlation.decodeSnapshot(ambientRaw, false);
        ambient.actionId = "action-1";
        final Snapshot ambientSnapshot = Correlation.validateSnapshot(ambient);
        Map<String, Object> explicitRaw = object("""
                {"runId":"run-1","rootRunId":"run-1","actionId":"action-1","attemptId":"attempt-1",
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-1","verified":true}}
                """);
        Snapshot resolved = Correlation.resolveContext(
                Correlation.decodeSnapshot(explicitRaw, false), ambientSnapshot, false);
        check(resolved.attemptId.equals("attempt-1")
                && resolved.sessionId.equals("session-1")
                && resolved.correlationRef.verified, "resolved");
        for (String field : List.of("runId", "rootRunId", "sessionId")) {
            Map<String, Object> brokenRaw = object("""
                    {"runId":"run-1","rootRunId":"run-1","sessionId":"session-1","actionId":"action-1","attemptId":"attempt-1",
                     "correlationRef":{"source":"host","type":"correlation","id":"corr-1","verified":true}}
                    """);
            brokenRaw.put(field, "different");
            expectConflict(() -> Correlation.resolveContext(
                    Correlation.decodeSnapshot(brokenRaw, false), ambientSnapshot, false));
        }
        Map<String, Object> conflictRefRaw = object("""
                {"runId":"run-1","rootRunId":"run-1","actionId":"action-1","attemptId":"attempt-1",
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-2","verified":true}}
                """);
        expectConflict(() -> Correlation.resolveContext(
                Correlation.decodeSnapshot(conflictRefRaw, false), ambientSnapshot, false));
        expectInvalid(() -> Correlation.resolveContext(null, null, false));
        Map<String, Object> explicitOnlyRaw = object("""
                {"runId":"run-2","rootRunId":"run-2",
                 "scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true}}
                """);
        Snapshot only = Correlation.resolveContext(
                Correlation.decodeSnapshot(explicitOnlyRaw, true), null, true);
        check(!only.scopeRef.verified, "untrusted explicit");
        Projection projected = Correlation.project(Correlation.decodeSnapshot(object("""
                {"runId":"run-1","rootRunId":"run-1","actionId":"action-1","attemptId":"attempt-1",
                 "parentRunId":"run-parent","scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true},
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-1","verified":true},
                 "domainRefs":[{"source":"ontovela","type":"assertion","id":"a-1","verified":true}],
                 "causalLinks":[{"type":"observes","target":{"source":"ontovela","type":"receipt","id":"r-1","verified":true}}]}
                """), false), null);
        Map<String, Object> projection = projected.toMap();
        check("0.5.0".equals(projection.get("specVersion"))
                && !projection.containsKey("scopeRef")
                && !projection.containsKey("domainRefs")
                && !Json.asObject(projection.get("correlationRef")).containsKey("verified"),
                "projection");
        Projection fullProjection = Correlation.project(Correlation.decodeSnapshot(object(
                "{\"runId\":\"r\",\"rootRunId\":\"r\",\"scopeRef\":{\"source\":\"host\",\"type\":\"scope\",\"id\":\"s\",\"verified\":true},"
                        + "\"domainRefs\":[{\"source\":\"ontovela\",\"type\":\"assertion\",\"id\":\"a\",\"verified\":true}]}"),
                false), new ProjectionOptions(true, true));
        check(fullProjection.toMap().containsKey("scopeRef")
                && fullProjection.toMap().containsKey("domainRefs"), "full projection");
    }

    private static RetryInput retry(String certainty) {
        RetryInput input = new RetryInput();
        input.effectCertainty = certainty;
        return input;
    }

    private static void propagationSemantics() {
        String traceId = "0123456789abcdef0123456789abcdef";
        String spanId = "0123456789abcdef";
        check(Correlation.parseTraceParent("00-" + traceId + "-" + spanId + "-01").sampled,
                "sampled");
        check(!Correlation.parseTraceParent("00-" + traceId + "-" + spanId + "-00").sampled,
                "unsampled");
        for (String bad : List.of("", "00-" + traceId.toUpperCase() + "-" + spanId + "-01",
                "00-" + traceId + "-" + spanId.toUpperCase() + "-01",
                "00-" + traceId + "-" + spanId + "-0A",
                "01-" + traceId + "-" + spanId + "-01",
                "00-" + "0".repeat(32) + "-" + spanId + "-01",
                "00-" + traceId + "-" + "0".repeat(16) + "-01",
                "00-" + traceId + "-" + spanId + "-01-extra",
                "00-" + traceId.substring(1) + "-" + spanId + "-01")) {
            expectInvalid(() -> Correlation.parseTraceParent(bad));
        }
        check(Correlation.formatTraceParent(traceId, spanId)
                .equals("00-" + traceId + "-" + spanId + "-01"), "format traceparent");
        for (String[] bad : List.of(
                new String[]{traceId.toUpperCase(), spanId, "01"},
                new String[]{"0".repeat(32), spanId, "01"},
                new String[]{traceId, "0".repeat(16), "01"},
                new String[]{traceId, spanId, "1"},
                new String[]{traceId, spanId, "gg"})) {
            expectInvalid(() -> Correlation.formatTraceParent(bad[0], bad[1], bad[2]));
        }
        StringBuilder state = new StringBuilder();
        for (int index = 0; index < 32; index++) {
            if (index > 0) {
                state.append(',');
            }
            state.append("v").append(index).append("=a");
        }
        check(Correlation.validateTraceState(state.toString()).size() == 32,
                "32 members");
        List<TraceStateMember> parsed = Correlation.validateTraceState("vendor=value,other=two");
        check(parsed.get(0).key.equals("vendor") && parsed.get(0).value.equals("value"),
                "members");
        check(Correlation.validateTraceState(null).isEmpty(), "null state");
        StringBuilder tooMany = new StringBuilder();
        for (int index = 0; index < 33; index++) {
            if (index > 0) {
                tooMany.append(',');
            }
            tooMany.append("v").append(index).append("=1");
        }
        for (String bad : List.of("a=1,b=2,a=3", "a=", "=1", "a", "a=1,", "A=1",
                tooMany.toString(), "a=" + "x".repeat(600), "a=1\u0000")) {
            expectInvalid(() -> Correlation.validateTraceState(bad));
        }
        Map<String, String> headers = Correlation.encodeObservation(
                traceId, spanId, "01", "vendor=value,other=two");
        check(headers.get("traceparent").equals("00-" + traceId + "-" + spanId + "-01")
                && headers.get("tracestate").equals("vendor=value,other=two")
                && !headers.containsKey("baggage"), "encode observation");
        Observation decoded = Correlation.decodeObservation(Map.of(
                "Traceparent", "00-" + traceId + "-" + spanId + "-00",
                "Tracestate", "vendor=value", "baggage", "tenant=secret"));
        check(!decoded.sampled && decoded.traceState.equals("vendor=value")
                && !decoded.toMap().containsKey("baggage"), "decode observation");
        expectInvalid(() -> Correlation.decodeObservation(
                Map.of("tracestate", "vendor=value")));
        expectInvalid(() -> Correlation.decodeObservation(
                Map.of("traceparent", "00-" + traceId + "-" + spanId + "-01",
                        "bad", "x\u0001")));
        expectInvalid(() -> Correlation.encodeObservation(
                traceId, spanId, "1", null));
        Snapshot base = Correlation.decodeSnapshot(object("""
                {"runId":"run-1","rootRunId":"run-1","parentRunId":"run-parent",
                 "actionId":"action-1","attemptId":"attempt-1","sessionId":"session-1",
                 "scopeRef":{"source":"host","type":"scope","id":"scope-1","verified":true},
                 "correlationRef":{"source":"host","type":"correlation","id":"corr-1","verified":true},
                 "sessionRef":{"source":"host","type":"session","id":"sess-1","verified":true},
                 "processRef":{"source":"rheovela","type":"process","id":"work-1","verified":true},
                 "checkpointRef":{"source":"store","type":"checkpoint","id":"ckpt-1","version":"2","verified":true},
                 "domainRefs":[{"source":"ontovela","type":"assertion","id":"a-1","verified":true}],
                 "causalLinks":[{"type":"links-run","target":{"source":"praxo-core","type":"run","id":"run-0","verified":true}}]}
                """), false);
        Envelope envelope = Correlation.encodeEnvelope(base);
        check(envelope.kind.equals("praxo/correlation") && envelope.version.equals("0.5.0")
                && envelope.sessionId.equals("session-1") && envelope.correlationRef != null
                && envelope.causalLinks.size() == 1, "envelope");
        Map<String, Object> envelopeMap = envelope.toMap();
        for (String excluded : List.of("scopeRef", "attemptId", "parentRunId", "actionId")) {
            check(!envelopeMap.containsKey(excluded), "excluded " + excluded);
        }
        check(!Json.asObject(envelopeMap.get("correlationRef")).containsKey("verified"),
                "envelope no verified");
        Snapshot decodedEnvelope = Correlation.decodeEnvelope(envelope);
        check(decodedEnvelope.scopeRef == null && decodedEnvelope.attemptId.isEmpty()
                && decodedEnvelope.sessionRef.id.equals("sess-1")
                && decodedEnvelope.domainRefs.get(0).id.equals("a-1")
                && decodedEnvelope.causalLinks.get(0).target.id.equals("run-0"),
                "decode envelope");
        Map<String, Object> tamperedEnvelope = envelope.toMap();
        tamperedEnvelope.put("kind", "other");
        expectInvalid(() -> Correlation.decodeEnvelope(tamperedEnvelope));
        Map<String, Object> badRefEnvelope = envelope.toMap();
        Json.asObject(badRefEnvelope.get("correlationRef")).put("type", "run");
        expectInvalid(() -> Correlation.decodeEnvelope(badRefEnvelope));
        for (String bad : List.of(
                "{\"kind\":\"praxo/correlation\",\"version\":\"0.4.0\",\"runId\":\"r\",\"rootRunId\":\"r\"}",
                "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"r\",\"rootRunId\":\"r\",\"unknown\":1}",
                "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"rootRunId\":\"r\"}",
                "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"r\"}",
                "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":null,\"rootRunId\":\"r\"}",
                "\"not-an-object\"")) {
            expectInvalid(() -> Correlation.decodeEnvelope(Json.parse(bad)));
        }
        String worker = Correlation.encodeWorker(base);
        check(worker.getBytes(java.nio.charset.StandardCharsets.UTF_8).length <= 4096,
                "worker size");
        check(Correlation.decodeWorker(worker).causalLinks.get(0).target.id.equals("run-0"),
                "worker round trip");
        Map<String, Object> meta = Correlation.encodeMcpMeta(base);
        check(meta.size() == 1 && meta.containsKey("praxo.correlation/0.5.0")
                && Correlation.decodeMcpMeta(meta).correlationRef.id.equals("corr-1"),
                "mcp round trip");
        for (String bad : List.of("", "{bad", "[]", "{\"kind\":\"x\"}")) {
            expectInvalid(() -> Correlation.decodeWorker(bad));
        }
        expectInvalid(() -> Correlation.decodeMcpMeta(null));
        expectInvalid(() -> Correlation.decodeMcpMeta(Map.of()));
        expectInvalid(() -> Correlation.decodeMcpMeta(
                Map.of("praxo.correlation/0.5.0", List.of())));
        Snapshot adopted = Correlation.adoptWorker(worker, "run-new", "session-2",
                new Ref("host", "scope", "scope-new", "", true));
        check(adopted.runId.equals("run-new") && adopted.rootRunId.equals("run-new")
                && adopted.sessionId.equals("session-2") && adopted.parentRunId.isEmpty()
                && adopted.scopeRef.id.equals("scope-new")
                && adopted.correlationRef.id.equals("corr-1")
                && !adopted.correlationRef.verified
                && adopted.checkpointRef.id.equals("ckpt-1")
                && !adopted.domainRefs.get(0).verified
                && adopted.causalLinks.size() == 2
                && adopted.causalLinks.get(0).type.equals("links-run")
                && adopted.causalLinks.get(1).target.id.equals("run-1")
                && !adopted.causalLinks.get(1).target.verified, "adopt");
        expectInvalid(() -> Correlation.adoptWorker(worker, "run-1", null, null));
        expectInvalid(() -> Correlation.adoptWorker(worker, "run-2", null,
                new Ref("host", "process", "not-scope")));
        Snapshot adoptedMcp = Correlation.adoptMcpMeta(meta, "run-mcp", null, null);
        check(adoptedMcp.runId.equals("run-mcp") && adoptedMcp.sessionId.equals("session-1")
                && adoptedMcp.causalLinks.get(0).type.equals("links-run"), "adopt mcp");
        Snapshot bare = Correlation.adoptWorker(worker, "run-child", null, null);
        check(bare.scopeRef == null && bare.attemptId.isEmpty() && bare.actionId.isEmpty()
                && !bare.correlationRef.verified, "adopt strips trust");
    }

    private static void expectInvalid(Runnable action) {
        expectCode("AGENT_CORRELATION_INVALID", action);
    }

    private static void expectConflict(Runnable action) {
        expectCode("AGENT_CORRELATION_CONFLICT", action);
    }

    private static void expectCode(String code, Runnable action) {
        try {
            action.run();
            throw new AssertionError("expected " + code);
        } catch (PraxoException error) {
            check(code.equals(error.code), "expected " + code + " got " + error.code);
        }
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
