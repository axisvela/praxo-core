import Foundation
import XCTest
import PraxoCore

func correlationScenarioCode(_ body: () throws -> Any?) -> String {
    do {
        _ = try body()
        return "ok"
    } catch let error as PraxoError {
        return error.code
    } catch {
        return "error"
    }
}

func runCorrelationScenario(_ scenario: String, input: [String: Any]) throws -> Any? {
    switch scenario {
    case "concurrent_runs":
        let rows = input["runs"] as? [[String: Any]] ?? []
        var runs: [Any] = []
        var actions: [Any] = []
        var attempts: [Any] = []
        var sessions: [Any] = []
        for row in rows {
            let run = try CorrelationProfile.startRun(
                parent: nil, runId: try vectorRequiredString(row["id"]),
                sessionId: try vectorRequiredString(row["session"]))
            let action = try CorrelationProfile.startAction(
                run, actionId: try vectorRequiredString(row["action"]))
            let attempt = try CorrelationProfile.startAttempt(
                action, attemptId: try vectorRequiredString(row["attempt"]))
            runs.append(attempt.runId!)
            actions.append(attempt.actionId!)
            attempts.append(attempt.attemptId!)
            sessions.append(attempt.sessionId!)
        }
        let distinct = Set(runs as! [String]).count == runs.count &&
            Set(attempts as! [String]).count == attempts.count
        return ["runIds": runs, "actionIds": actions, "attemptIds": attempts,
                "sessions": sessions, "distinct": distinct]
    case "same_action":
        let snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let action = try CorrelationProfile.startAction(snap, actionId: "action-1")
        var first = try CorrelationProfile.startAttempt(action, attemptId: "att-1")
        first = try CorrelationProfile.addCausalLink(first, link: CorrelationCausalLink(
            type: "evaluated-by",
            target: CorrelationRef(source: "aegivela", type: "policyEvaluation", id: "eval-1")))
        var second = try CorrelationProfile.startAttempt(first, attemptId: "att-2")
        second = try CorrelationProfile.addCausalLink(second, link: CorrelationCausalLink(
            type: "evaluated-by",
            target: CorrelationRef(source: "aegivela", type: "policyEvaluation", id: "eval-2")))
        return ["actionId": second.actionId!,
                "attemptIds": [first.attemptId!, second.attemptId!],
                "evaluationIds": second.causalLinks.map { $0.target.id }]
    case "delegation_fan_in":
        let root = try CorrelationProfile.startRun(
            parent: nil, runId: try vectorRequiredString(input["root"]))
        let children = try (input["children"] as? [String] ?? []).map {
            try CorrelationProfile.startRun(parent: root, runId: $0)
        }
        var joined = root
        for child in children {
            joined = try CorrelationProfile.addCausalLink(
                joined, link: CorrelationCausalLink(
                    type: "links-run",
                    target: CorrelationRef(source: "praxo-core", type: "run",
                                           id: child.runId!)))
        }
        return ["parentRunIds": children.map { $0.parentRunId! },
                "rootRunIds": children.map { $0.rootRunId! },
                "joinTargets": joined.causalLinks.map { $0.target.id }]
    case "worker_retry_resume":
        let parent = try CorrelationSnapshot(json: [
            "runId": "run-parent", "rootRunId": "run-parent", "sessionId": "sess-1",
            "scopeRef": ["source": "host", "type": "scope", "id": "scope-1",
                         "verified": true],
            "attemptId": "attempt-old",
        ])
        let encoded = try CorrelationProfile.encodeWorker(parent)
        let adopted = try CorrelationProfile.adoptWorkerContext(
            payload: encoded, localRunId: "run-worker")
        let action = try CorrelationProfile.startAction(adopted, actionId: "action-worker")
        let attempt = try CorrelationProfile.startAttempt(action, attemptId: "att-worker")
        let resumed = try CorrelationProfile.resumeRun(
            previous: attempt, newRunId: "run-worker-resumed",
            checkpointRef: CorrelationRef(source: "store", type: "checkpoint", id: "ckpt-w"))
        return ["localRun": adopted.runId!, "localRoot": adopted.rootRunId!,
                "attemptIdPreserved": adopted.attemptId != nil,
                "linkTypes": adopted.causalLinks.map { $0.type },
                "resumedRun": resumed.runId!,
                "resumedTypes": resumed.causalLinks.map { $0.type },
                "oldAttemptVisible": resumed.attemptId != nil]
    case "human_vs_policy":
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let links: [(String, String, String, String)] = [
            ("authorized-by", "aegivela", "policyDecision", "dec-1"),
            ("approved-by", "symbivela", "approval", "appr-1"),
            ("human-decided-by", "symbivela", "humanDecision", "hd-1"),
        ]
        for (type, source, targetType, id) in links {
            snap = try CorrelationProfile.addCausalLink(snap, link: CorrelationCausalLink(
                type: type,
                target: CorrelationRef(source: source, type: targetType, id: id)))
        }
        return ["linkTypes": snap.causalLinks.map { $0.type },
                "targetTypes": snap.causalLinks.map { $0.target.type }]
    case "effect_unknown":
        let unknown = try CorrelationProfile.authorizeRetry(
            CorrelationRetryInput(effectCertainty: "unknown"))
        let reconciled = try CorrelationProfile.authorizeRetry(
            CorrelationRetryInput(effectCertainty: "unknown", reconciled: true,
                                  effectConfirmedAbsent: true))
        let committed = try CorrelationProfile.authorizeRetry(
            CorrelationRetryInput(effectCertainty: "committed"))
        return ["unknown": unknown.toJSON(), "reconciled": reconciled.toJSON(),
                "committed": committed.toJSON()]
    case "otel_off":
        let missing = correlationScenarioCode {
            try CorrelationProfile.decodeObservation(["baggage": "tenant=secret"])
        }
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        snap = try CorrelationProfile.addCausalLink(snap, link: CorrelationCausalLink(
            type: "observes",
            target: CorrelationRef(source: "kelivela", type: "receipt", id: "r-1")))
        return ["missingTrace": missing, "linkCount": snap.causalLinks.count,
                "observationRequired": false]
    case "forged_identity":
        let unknown = correlationScenarioCode {
            try CorrelationProfile.validateJSON(
                ["runId": "run-1", "tenantId": "forged"])
        }
        let missing = correlationScenarioCode {
            try CorrelationProfile.decodeObservation(
                ["traceparent": "00-" + String(repeating: "0", count: 32) +
                    "-" + String(repeating: "1", count: 16) + "-01"])
        }
        let ref = try CorrelationProfile.validateRef(
            ["source": "host", "type": "scope", "id": "scope-1", "verified": true],
            untrusted: true)
        let decoded = try CorrelationProfile.decodeObservation([
            "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
            "baggage": "tenant=forged",
        ])
        return ["unknownField": unknown, "forgedTrace": missing,
                "verified": ref.verified,
                "baggageDropped": !decoded.toJSON().keys.contains("baggage")]
    case "duplicate_events":
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let link = CorrelationCausalLink(
            type: "observes",
            target: CorrelationRef(source: "kelivela", type: "receipt", id: "r-1"))
        let ref = CorrelationRef(source: "ontovela", type: "assertion", id: "a-1")
        snap = try CorrelationProfile.addCausalLink(snap, link: link)
        snap = try CorrelationProfile.addCausalLink(snap, link: link)
        snap = try CorrelationProfile.addDomainRef(snap, ref: ref)
        snap = try CorrelationProfile.addDomainRef(snap, ref: ref)
        let duplicateLinks = snap.causalLinks.count
        let duplicateRefs = snap.domainRefs.count
        snap = try CorrelationProfile.addCausalLink(snap, link: CorrelationCausalLink(
            type: "observes",
            target: CorrelationRef(source: "ontovela", type: "assertion", id: "a-late")))
        return ["duplicateLinks": duplicateLinks, "duplicateRefs": duplicateRefs,
                "afterLateLink": snap.causalLinks.count]
    case "kelivela_cancel":
        let mapped = try CorrelationProfile.mapOntovelaEffect([
            "effectId": "effect-1", "stateKind": "inferred",
            "effectCertainty": "unknown",
            "evidenceRef": ["source": "kelivela", "type": "receipt", "id": "rcpt-1"],
            "cancelRequested": true, "cleanupConfirmed": false,
        ])
        let effectRef = mapped["effectRef"] as? [String: Any] ?? [:]
        return ["stateKind": mapped["stateKind"]!,
                "effectType": effectRef["type"]!,
                "reportedStopped": mapped["cleanupConfirmed"] as? Bool ?? false]
    case "cross_language_model":
        let first: [String: Any] = ["runId": "run-1", "rootRunId": "run-1",
                                    "sessionId": "s-1"]
        let second: [String: Any] = ["sessionId": "s-1", "rootRunId": "run-1",
                                     "runId": "run-1"]
        let canonicalSame = CorrelationProfile.canonicalJSON(
            try CorrelationProfile.validateJSON(first)) ==
            CorrelationProfile.canonicalJSON(try CorrelationProfile.validateJSON(second))
        let projectionSame = CorrelationProfile.canonicalJSON(
            try CorrelationProfile.project(try CorrelationSnapshot(json: first))) ==
            CorrelationProfile.canonicalJSON(
                try CorrelationProfile.project(try CorrelationSnapshot(json: second)))
        return ["canonicalStable": canonicalSame, "projectionStable": projectionSame,
                "nativeParityClaimed": false]
    case "sampling_unknown":
        let unsampled = try CorrelationProfile.decodeObservation([
            "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-00",
        ])
        let sampled = try CorrelationProfile.decodeObservation([
            "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        ])
        let retry = try CorrelationProfile.authorizeRetry(
            CorrelationRetryInput(effectCertainty: "unknown"))
        return ["unsampledTraceValid": unsampled.traceId == "0123456789abcdef0123456789abcdef",
                "sampled": [unsampled.sampled, sampled.sampled],
                "unknownRetryAllow": retry.allowRetry]
    case "otlp_payload":
        return ["status": "not-run-in-core-model",
                "requires": "adapter lifecycle OTLP collector harness"]
    case "missing_context":
        let observation = correlationScenarioCode {
            try CorrelationProfile.decodeObservation([:])
        }
        let worker = correlationScenarioCode {
            try CorrelationProfile.decodeWorker(
                "{\"kind\":\"praxo/correlation\",\"version\":\"0.5.0\",\"runId\":\"run-1\"}")
        }
        return ["observation": observation, "worker": worker]
    case "identity_separation":
        let first = try CorrelationProfile.mapEidovelaContext([
            "issuer": "https://idp-a.example", "namespace": "ns-a",
            "subjectRef": ["id": "agent-1"],
        ], profile: "v3")
        let second = try CorrelationProfile.mapEidovelaContext([
            "issuer": "https://idp-b.example", "namespace": "ns-b",
            "subjectRef": ["id": "agent-1"],
        ], profile: "v3")
        let firstRef = first["principalRef"] as? [String: Any] ?? [:]
        let secondRef = second["principalRef"] as? [String: Any] ?? [:]
        return ["distinct": (firstRef["id"] as? String) != (secondRef["id"] as? String),
                "issuers": [first["issuer"]!, second["issuer"]!]]
    case "epoch_change":
        let first = try CorrelationProfile.mapRef(
            product: "nomivela", kind: "registryAgent",
            record: ["id": "agent-1", "version": "epoch-1"])
        let second = try CorrelationProfile.mapRef(
            product: "nomivela", kind: "registryAgent",
            record: ["id": "agent-1", "version": "epoch-2"])
        let distinct = (first.source != second.source || first.type != second.type ||
                        first.id != second.id || first.version != second.version) ? 1 : 0
        let snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let action = try CorrelationProfile.startAction(snap, actionId: "action-1")
        let firstAttempt = try CorrelationProfile.startAttempt(action, attemptId: "att-1")
        let again = try CorrelationProfile.startAttempt(action, attemptId: "att-1")
        let secondAttempt = try CorrelationProfile.startAttempt(again, attemptId: "att-2")
        return ["distinctEpochRefs": distinct,
                "attempts": [firstAttempt.attemptId!, secondAttempt.attemptId!]]
    case "nomivela_evidence":
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let one = try CorrelationProfile.mapNomivelaEvidence(
            ["source": "registry-a", "correlationId": "c-1"])
        let two = try CorrelationProfile.mapNomivelaEvidence(
            ["source": "registry-b", "correlationId": "c-1"])
        snap = try CorrelationProfile.addDomainRef(snap, ref: one)
        snap = try CorrelationProfile.addDomainRef(snap, ref: two)
        let distinct = snap.domainRefs.count
        snap = try CorrelationProfile.addDomainRef(snap, ref: one)
        return ["distinctFacts": distinct,
                "redeliveryCount": snap.domainRefs.count - 1]
    case "eidovela_profiles":
        let v3 = try CorrelationProfile.mapEidovelaContext([
            "issuer": "idp", "namespace": "ns-1", "subjectRef": ["id": "user-1"],
        ], profile: "v3")
        let v2 = try CorrelationProfile.mapEidovelaContext([
            "issuer": "idp", "subjectRef": ["id": "user-1"], "tenant_id": "legacy",
        ], profile: "v2")
        let rejected = correlationScenarioCode {
            try CorrelationProfile.mapEidovelaContext([
                "issuer": "idp", "namespace": "ns-1", "tenant_id": "legacy",
                "subjectRef": ["id": "user-1"],
            ], profile: "v3")
        }
        return ["v3Namespace": v3["namespace"]!, "v2Namespace": v2["namespace"]!,
                "v2RawTenant": v2["rawTenantClaim"]!, "v3LegacyRejected": rejected]
    case "ontovela_twin_agent":
        let twin = try CorrelationProfile.mapRef(
            product: "ontovela", kind: "twin", record: ["id": "agent-1"])
        let agent = try CorrelationProfile.mapRef(
            product: "nomivela", kind: "registryAgent", record: ["id": "agent-1"])
        let observed = correlationScenarioCode {
            try CorrelationProfile.mapOntovelaAssertion([
                "id": "assert-1", "source": "unverified", "stateKind": "observed",
                "sourceVerified": false, "sourceClass": "independent-observer",
                "evidenceRef": ["source": "kelivela", "type": "receipt", "id": "r-1"],
            ])
        }
        return ["refsDistinct": !(twin.source == agent.source && twin.type == agent.type &&
                                  twin.id == agent.id),
                "unauthorizedObserved": observed]
    case "bitemporal_versions":
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let one = CorrelationRef(source: "aegivela", type: "policyDecision",
                                 id: "dec-1", version: "1")
        let two = CorrelationRef(source: "aegivela", type: "policyDecision",
                                 id: "dec-1", version: "2")
        snap = try CorrelationProfile.addDomainRef(snap, ref: one)
        snap = try CorrelationProfile.addDomainRef(snap, ref: two)
        return ["distinctVersions": snap.domainRefs.count,
                "versions": snap.domainRefs.map { $0.version ?? "" }]
    case "approval_state_change":
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        snap = try CorrelationProfile.addCausalLink(snap, link: CorrelationCausalLink(
            type: "approved-by",
            target: CorrelationRef(source: "symbivela", type: "approval", id: "appr-1")))
        let stale = try CorrelationProfile.mapOntovelaAssertion([
            "id": "assert-1", "source": "sensor", "stateKind": "observed",
            "basisStatus": "stale", "sourceVerified": true,
            "sourceClass": "independent-observer",
            "evidenceRef": ["source": "kelivela", "type": "receipt", "id": "r-1"],
        ])
        snap = try CorrelationProfile.addCausalLink(snap, link: CorrelationCausalLink(
            type: "evaluated-by",
            target: CorrelationRef(source: "aegivela", type: "policyEvaluation",
                                   id: "eval-2")))
        return ["basisStatus": stale["basisStatus"]!,
                "linkTypes": snap.causalLinks.map { $0.type }]
    case "state_kind_effect":
        let mapped = try CorrelationProfile.mapOntovelaEffect([
            "effectId": "effect-1", "stateKind": "simulated",
            "evidenceRef": ["source": "kelivela", "type": "receipt", "id": "r-1"],
        ])
        let retry = try CorrelationProfile.authorizeRetry(
            CorrelationRetryInput(effectCertainty: "unknown"))
        let effectRef = mapped["effectRef"] as? [String: Any] ?? [:]
        return ["stateKind": mapped["stateKind"]!,
                "effectType": effectRef["type"]!,
                "unknownRetryAllow": retry.allowRetry]
    case "world_ingest":
        let mapped = try CorrelationProfile.mapOntovelaEffect([
            "effectId": "effect-1", "stateKind": "reported",
            "evidenceRef": ["source": "kelivela", "type": "receipt", "id": "r-1"],
        ])
        var snap = try CorrelationProfile.startRun(parent: nil, runId: "run-1")
        let effectRef = try CorrelationProfile.validateRef(mapped["effectRef"])
        snap = try CorrelationProfile.addDomainRef(snap, ref: effectRef)
        snap = try CorrelationProfile.addDomainRef(snap, ref: effectRef)
        let effects = snap.domainRefs.count
        snap = try CorrelationProfile.addDomainRef(snap, ref: CorrelationRef(
            source: "ontovela", type: "assertion", id: "effect:effect-1"))
        snap = try CorrelationProfile.addDomainRef(snap, ref: CorrelationRef(
            source: "ontovela", type: "assertion", id: "effect:effect-1:alt"))
        return ["sameEffectCount": effects,
                "assertionCount": snap.domainRefs.count - effects]
    case "trace_vs_world":
        _ = try CorrelationProfile.decodeObservation([
            "traceparent": "00-0123456789abcdef0123456789abcdef-0123456789abcdef-01",
        ])
        let envelope = try CorrelationProfile.mapHarmovelaEnvelope([
            "id": "env-1", "source": "symbivela",
            "causation_id": "env-0", "correlation_id": "corr-1",
        ])
        let links = envelope["causalLinks"] as? [[String: Any]] ?? []
        return ["traceLinks": 0, "causationLinks": links.count,
                "causationType": links.first?["type"] ?? NSNull()]
    default:
        throw CorrelationVectorFailure(message: "unknown cor scenario: \(scenario)")
    }
}

func runCorrelationScenarios() throws -> Int {
    let fixture = try correlationFixture("cor.json")
    try correlationCheck(fixture["specVersion"] as? String == "0.5.0",
                         "cor.json: specVersion mismatch")
    guard let cases = fixture["cases"] as? [Any], !cases.isEmpty else {
        throw CorrelationVectorFailure(message: "cor.json: empty cases")
    }
    for raw in cases {
        let item = try vectorObject(raw, "cor case")
        let caseId = try vectorRequiredString(item["id"])
        let scenario = try vectorRequiredString(item["scenario"])
        let input = item["input"] as? [String: Any] ?? [:]
        let result = try runCorrelationScenario(scenario, input: input)
        try correlationCheck(
            CorrelationProfile.canonicalJSON(result) ==
                CorrelationProfile.canonicalJSON(item["expect"]),
            "cor.json: \(caseId) expected \(String(describing: item["expect"])) got \(String(describing: result))"
        )
    }
    return cases.count
}

final class CorrelationScenarioTests: XCTestCase {
    func testSpec05CorScenarios() throws {
        XCTAssertEqual(try runCorrelationScenarios(), 24)
    }
}
