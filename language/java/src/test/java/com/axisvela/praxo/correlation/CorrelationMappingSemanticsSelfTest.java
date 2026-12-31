package com.axisvela.praxo.correlation;

import com.axisvela.praxo.PraxoException;
import com.axisvela.praxo.util.Json;

import java.util.List;
import java.util.Map;

public final class CorrelationMappingSemanticsSelfTest {
    private CorrelationMappingSemanticsSelfTest() {
    }

    public static void main(String[] args) {
        eidovelaAndAegivela();
        otherProducts();
        System.out.println("correlation mapping semantics ok");
    }

    private static Map<String, Object> object(String json) {
        return Json.object(json);
    }

    private static void eidovelaAndAegivela() {
        Map<String, Object> full = CorrelationMapping.mapEidovelaContext(object("""
                {"issuer":"https://idp.example","namespace":"ns-1","agentRef":"agent-ref-1",
                 "agentId":"agent-1","agentClass":"service","registryClass":"registry-service",
                 "identityType":"interactive","subjectRef":{"id":"user-1"},
                 "agentState":"active","identityState":"active","agentEpoch":2,
                 "identityEpoch":3,"tokenable":true,
                 "instance":{"instanceId":"inst-1","agentId":"agent-1",
                   "state":"active","generation":4,"tokenable":true}}
                """), "v3");
        check("agent-ref-1".equals(full.get("agentRef"))
                && "registry-service".equals(full.get("registryClass"))
                && ((Number) full.get("agentEpoch")).longValue() == 2
                && ((Number) full.get("identityEpoch")).longValue() == 3
                && ((Number) Json.asObject(full.get("instance"))
                        .get("generation")).longValue() == 4L
                && "https://idp.example:ns-1:user-1".equals(
                        Json.asObject(full.get("principalRef")).get("id")), "full eidovela " + full);
        Map<String, Object> autonomous = CorrelationMapping.mapEidovelaContext(object("""
                {"issuer":"https://idp.example","namespace":"ns-1","agentRef":"agent-ref-2",
                 "agentId":"agent-2","identityType":"autonomous","agentEpoch":1,"identityEpoch":1}
                """), "v3");
        check(!autonomous.containsKey("principalRef")
                && "agent-2".equals(autonomous.get("agentId")), "autonomous");
        expectInvalid(() -> CorrelationMapping.mapEidovelaContext(object(
                "{\"issuer\":\"https://idp.example\",\"namespace\":\"ns-1\",\"identityType\":\"autonomous\"}"),
                "v3"));
        expectInvalid(() -> CorrelationMapping.mapEidovelaContext(object(
                "{\"issuer\":\"https://idp.example\",\"namespace\":\"ns-1\",\"identityType\":\"interactive\"}"),
                "v3"));
        expectInvalid(() -> CorrelationMapping.mapEidovelaContext(object(
                "{\"issuer\":\"idp\",\"namespace\":\"ns-1\",\"tenant_id\":\"legacy\",\"subjectRef\":{\"id\":\"u\"}}"),
                "v3"));
        Map<String, Object> v2 = CorrelationMapping.mapEidovelaContext(object("""
                {"issuer":"idp","subjectRef":{"id":"user-1"},"tenant_id":"legacy"}
                """), "v2");
        check(v2.get("namespace") == null && "legacy".equals(v2.get("rawTenantClaim")),
                "v2 tenant");
        Map<String, Object> evaluation = CorrelationMapping.mapAegivelaRecord(object(
                "{\"kind\":\"policyEvaluation\",\"evaluationId\":\"eval-1\",\"policyVersion\":\"v2\"}"));
        check("eval-1".equals(Json.asObject(evaluation.get("ref")).get("id"))
                && "policyEvaluation".equals(Json.asObject(evaluation.get("ref")).get("type")),
                "aegivela evaluation");
        Map<String, Object> decision = CorrelationMapping.mapAegivelaRecord(object("""
                {"kind":"policyDecision","decisionId":"dec-1","policyEvaluationId":"eval-1","traceId":"not-w3c"}
                """));
        check("dec-1".equals(Json.asObject(decision.get("ref")).get("id"))
                && "eval-1".equals(Json.asObject(decision.get("evaluationRef")).get("id")),
                "aegivela decision");
        expectInvalid(() -> CorrelationMapping.mapAegivelaRecord(object(
                "{\"kind\":\"policyDecision\",\"id\":\"dec-1\",\"trace_id\":\"a\",\"traceId\":\"b\"}")));
    }

    private static void otherProducts() {
        Map<String, Object> approval = CorrelationMapping.mapSymbivelaRecord(object("""
                {"kind":"approval","approval_id":"appr-1","source_system":"aegivela",
                 "source_ref":"aeg-approval-7"}
                """));
        check("aegivela".equals(approval.get("source"))
                && "aeg-approval-7".equals(approval.get("id")), "symbivela approval");
        Map<String, Object> human = CorrelationMapping.mapSymbivelaRecord(object("""
                {"kind":"humanDecision","decision_id":"hd-1","context_digest":"sha256:abc"}
                """));
        check("hd-1".equals(Json.asObject(human.get("ref")).get("id"))
                && "sha256:abc".equals(human.get("contextDigest")), "human digest");
        Map<String, Object> item = CorrelationMapping.mapRheovelaRecord(object("""
                {"kind":"workItem","work_item_id":"wi-1","lease":{"token":"secret","fencingToken":"f-9"}}
                """));
        check("wi-1".equals(Json.asObject(item.get("ref")).get("id"))
                && !Json.stringify(item).contains("secret")
                && !Json.stringify(item).contains("f-9"), "rheovela work item");
        Map<String, Object> event = CorrelationMapping.mapRheovelaRecord(object("""
                {"kind":"event","id":"ev-1","stream_id":"s-1","lamport_clock":12,
                 "wall_time":"2026-01-01T00:00:00Z"}
                """));
        check(Long.valueOf(12).equals(event.get("lamportClock"))
                && "s-1".equals(event.get("streamId")), "rheovela event");
        expectInvalid(() -> CorrelationMapping.mapRheovelaRecord(object(
                "{\"kind\":\"process\",\"id\":\"p\",\"wal_time\":\"x\"}")));
        Map<String, Object> envelope = CorrelationMapping.mapHarmovelaEnvelope(object("""
                {"id":"env-1","source":"symbivela","session_id":"s-1","task_id":"t-1",
                 "delivery":{"mode":"at_least_once","sequence":4,"ack":true},
                 "source_trust":"signed","evidence_chain":[{"source":"kelivela","id":"rcpt-1"}]}
                """));
        check("t-1".equals(envelope.get("task_id"))
                && "signed".equals(envelope.get("sourceTrust"))
                && !envelope.containsKey("effectRef"), "harmovela");
        expectInvalid(() -> CorrelationMapping.mapHarmovelaEnvelope(object(
                "{\"id\":\"env-2\",\"source\":\"x\",\"delivery\":{\"mode\":\"invalid\"}}")));
        Map<String, Object> unknown = CorrelationMapping.mapKelivelaRecord(object("""
                {"kind":"operation","id":"op-1","state":"outcome_unknown",
                 "stopEvidence":"process_exit"}
                """));
        check("unknown".equals(unknown.get("effectCertainty"))
                && Boolean.TRUE.equals(unknown.get("outcomeUnknown"))
                && Boolean.FALSE.equals(unknown.get("retryAuthorized")), "kelivela unknown");
        Map<String, Object> canceled = CorrelationMapping.mapKelivelaRecord(object("""
                {"kind":"operation","id":"op-2","state":"canceled","stopEvidence":"not_started"}
                """));
        check("not-started".equals(canceled.get("effectCertainty")), "kelivela canceled");
        expectInvalid(() -> CorrelationMapping.mapKelivelaRecord(object("""
                {"kind":"operation","id":"op-3","state":"outcome_unknown",
                 "effectCertainty":"committed"}
                """)));
        Map<String, Object> assertion = CorrelationMapping.mapOntovelaAssertion(object("""
                {"id":"assert-1","source":"sensor-1","state_kind":"observed",
                 "source_verified":true,"source_class":"independent-observer",
                 "evidence_ref":{"source":"kelivela","type":"receipt","id":"rcpt-1"},
                 "as_of":"2026-01-01T00:00:00Z","as_known":"2026-01-01T00:01:00Z"}
                """));
        check("observed".equals(assertion.get("stateKind"))
                && "2026-01-01T00:00:00Z".equals(assertion.get("asOf")), "ontovela aliases");
        expectInvalid(() -> CorrelationMapping.mapOntovelaEffect(object("""
                {"effect_id":"effect-1","evidence_ref":{"source":"kelivela","type":"receipt","id":"rcpt-1"}}
                """)));
        expectInvalid(() -> CorrelationMapping.mapOntovelaEffect(object("""
                {"effect_id":"effect-1","state_kind":"predicted","stateKind":"observed",
                 "evidence_ref":{"source":"kelivela","type":"receipt","id":"rcpt-1"}}
                """)));
        expectInvalid(() -> CorrelationMapping.mapOntovelaAssertion(object("""
                {"id":"assert-1","source":"sensor","stateKind":"predicted","basisStatus":"ready"}
                """)));
        expectInvalid(() -> CorrelationMapping.mapOntovelaAssertion(object("""
                {"id":"assert-1","source":"sensor","stateKind":"observed",
                 "sourceVerified":false,"sourceClass":"independent-observer",
                 "evidenceRef":{"source":"kelivela","type":"receipt","id":"rcpt-1"}}
                """)));
        Map<String, Object> sandbox = CorrelationMapping.mapKelivelaRecord(object(
                "{\"kind\":\"sandbox\",\"id\":\"sb-1\"}"));
        check("sandbox".equals(Json.asObject(sandbox.get("ref")).get("type")), "sandbox");
    }

    private static void expectInvalid(Runnable action) {
        try {
            action.run();
            throw new AssertionError("expected invalid");
        } catch (PraxoException error) {
            check("AGENT_CORRELATION_INVALID".equals(error.code), "invalid code");
        }
    }

    private static void check(boolean condition, String detail) {
        if (!condition) {
            throw new AssertionError(detail);
        }
    }
}
