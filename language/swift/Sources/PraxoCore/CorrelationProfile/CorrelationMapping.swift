import Foundation

extension CorrelationProfile {
    static let productTypes: [String: [String: String]] = [
        "nomivela": ["registryAgent": "registryAgent", "namespace": "namespace",
                     "instance": "instance", "evidence": "external"],
        "eidovela": ["verifiedContext": "principal"],
        "symbivela": ["approval": "approval", "humanDecision": "humanDecision"],
        "rheovela": ["process": "process", "event": "event"],
        "aegivela": ["policyEvaluation": "policyEvaluation",
                     "policyDecision": "policyDecision", "approval": "approval",
                     "grant": "grant", "evidence": "external"],
        "harmovela": ["envelope": "correlation", "event": "event"],
        "kelivela": ["sandbox": "sandbox", "operation": "operation"],
        "ontovela": ["twin": "twin", "assertion": "assertion",
                     "snapshot": "snapshot", "effect": "effect", "receipt": "receipt"],
    ]

    static func jsonTruthy(_ value: Any?) -> Bool {
        guard let value = value else { return false }
        if value is NSNull { return false }
        if type(of: value) == Bool.self, let bool = value as? Bool { return bool }
        if let number = value as? NSNumber {
            if String(cString: number.objCType) == "c" { return number.boolValue }
            return number.doubleValue != 0
        }
        if let string = value as? String { return !string.isEmpty }
        if let array = value as? [Any] { return !array.isEmpty }
        if let object = value as? [String: Any] { return !object.isEmpty }
        return true
    }

    static func mappingRecord(_ value: Any?, _ label: String) throws -> [String: Any] {
        guard let object = value as? [String: Any] else {
            throw invalid("\(label) must be an object")
        }
        return object
    }

    static func mappingText(_ record: [String: Any], _ key: String,
                            _ label: String? = nil) throws -> String {
        let name = label ?? key
        guard let value = record[key] as? String, !value.isEmpty,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !hasControl(value) else {
            throw invalid("\(name) must be a non-empty trimmed string")
        }
        return value
    }

    public static func mapRef(product: String, kind: String, record: Any?,
                              trusted: Bool = false) throws -> CorrelationRef {
        guard let mapping = productTypes[product] else {
            throw invalid("unknown product: \(product)")
        }
        guard let coreType = mapping[kind] else {
            throw invalid("unknown \(product) mapping kind: \(kind)")
        }
        let object = try mappingRecord(record, "product record")
        let id = try mappingText(object, "id")
        var ref: [String: Any] = ["source": product, "type": coreType, "id": id]
        if object.keys.contains("version") {
            ref["version"] = try mappingText(object, "version")
        }
        var verified = false
        if object.keys.contains("verified") {
            guard let raw = strictBool(object["verified"]) else {
                throw invalid("verified must be boolean")
            }
            verified = raw
        }
        ref["verified"] = trusted ? verified : false
        return try validateRef(ref, allowedTypes: [coreType], untrusted: !trusted)
    }

    public static func mapNomivelaEvidence(_ record: Any?) throws -> CorrelationRef {
        let object = try mappingRecord(record, "NOMIVELA evidence")
        let source = try mappingText(object, "source", "evidence source")
        let correlationId = try mappingText(object, "correlationId",
                                            "evidence correlationId")
        var evidenceId: String
        if let rawId = object["id"], jsonTruthy(rawId) {
            guard let text = rawId as? String else {
                throw invalid("NOMIVELA evidence id must be a string")
            }
            evidenceId = text
        } else {
            evidenceId = "\(source):\(correlationId)"
        }
        var mapped: [String: Any] = ["id": evidenceId]
        if object.keys.contains("version") {
            mapped["version"] = object["version"]!
        }
        return try mapRef(product: "nomivela", kind: "evidence", record: mapped,
                          trusted: false)
    }

    public static func mapEidovelaContext(_ record: Any?, profile: Any?) throws
        -> [String: Any] {
        let object = try mappingRecord(record, "EIDOVELA verified context")
        guard let profile = profile as? String, profile == "v2" || profile == "v3" else {
            throw invalid("EIDOVELA profile must be v2 or v3")
        }
        let issuer = try mappingText(object, "issuer", "EIDOVELA issuer")
        let subject = object["subjectRef"]
        let subjectId: String
        if let subjectObject = subject as? [String: Any] {
            subjectId = try mappingText(subjectObject, "id", "EIDOVELA subjectRef.id")
        } else if subject is String {
            subjectId = try mappingText(object, "subjectRef", "EIDOVELA subjectRef")
        } else {
            throw invalid("EIDOVELA verified context requires subjectRef")
        }
        var namespace: String?
        if profile == "v3" {
            if object.keys.contains("tenant_id") {
                throw invalid("EIDOVELA v3 uses namespace, not legacy tenant_id")
            }
            namespace = try mappingText(object, "namespace", "EIDOVELA v3 namespace")
        }
        let composite = "\(issuer):\(namespace ?? "-"):\(subjectId)"
        let verifiedRaw: Any = object.keys.contains("verified")
            ? object["verified"]! : false
        let principal = try mapRef(
            product: "eidovela", kind: "verifiedContext",
            record: ["id": composite, "version": profile, "verified": verifiedRaw],
            trusted: false
        )
        var result: [String: Any] = [
            "profile": profile, "issuer": issuer,
            "principalRef": principal.toJSON(),
            "namespace": namespace ?? NSNull(),
        ]
        if profile == "v2" && object.keys.contains("tenant_id") {
            guard let raw = object["tenant_id"] as? String,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw invalid("EIDOVELA raw tenant_id invalid")
            }
            result["rawTenantClaim"] = raw
        }
        return result
    }

    public static func mapSymbivelaRecord(_ record: Any?) throws -> CorrelationRef {
        let object = try mappingRecord(record, "SYMBIVELA record")
        let kind = object["kind"] as? String
        var coreKind: String
        var identifier: Any?
        if kind == "approval" {
            coreKind = "approval"
            let approvalId = object["approval_id"]
            identifier = jsonTruthy(approvalId) ? approvalId : object["id"]
        } else if kind == "humanDecision" {
            coreKind = "humanDecision"
            let decisionId = object["decision_id"]
            identifier = jsonTruthy(decisionId) ? decisionId : object["id"]
        } else {
            throw invalid("unknown SYMBIVELA mapping kind")
        }
        var mapped: [String: Any] = ["id": identifier ?? NSNull()]
        if object.keys.contains("version") {
            mapped["version"] = object["version"]!
        }
        return try mapRef(product: "symbivela", kind: coreKind, record: mapped,
                          trusted: false)
    }

    public static func mapRheovelaRecord(_ record: Any?) throws -> [String: Any] {
        let object = try mappingRecord(record, "RHEOVELA record")
        let kind = object["kind"] as? String
        let ref: CorrelationRef
        if kind == "process" {
            let streamId = object["stream_id"]
            let identifier = jsonTruthy(streamId) ? streamId : object["id"]
            ref = try mapRef(product: "rheovela", kind: "process",
                             record: ["id": identifier ?? NSNull()], trusted: false)
        } else if kind == "event" {
            let id = try mappingText(object, "id")
            ref = try mapRef(product: "rheovela", kind: "event", record: ["id": id],
                             trusted: false)
        } else {
            throw invalid("unknown RHEOVELA mapping kind")
        }
        return ["ref": ref.toJSON(), "orderingAuthority": "rheovela"]
    }

    public static func mapAegivelaRecord(_ record: Any?) throws -> [String: Any] {
        let object = try mappingRecord(record, "AEGIVELA record")
        let kind = try mappingText(object, "kind")
        switch kind {
        case "policyEvaluation", "policyDecision", "approval", "grant", "evidence":
            break
        default:
            throw invalid("unknown AEGIVELA mapping kind")
        }
        var mapped: [String: Any] = ["id": object["id"] ?? NSNull()]
        if object.keys.contains("version") {
            mapped["version"] = object["version"]!
        }
        let ref = try mapRef(product: "aegivela", kind: kind, record: mapped,
                             trusted: false)
        return ["ref": ref.toJSON()]
    }

    public static func mapHarmovelaEnvelope(_ record: Any?) throws -> [String: Any] {
        let object = try mappingRecord(record, "Harmovela envelope")
        let envelopeId = try mappingText(object, "id")
        _ = try mappingText(object, "source")
        let eventRef = try mapRef(product: "harmovela", kind: "event",
                                  record: ["id": envelopeId], trusted: false)
        var result: [String: Any] = [
            "eventRef": eventRef.toJSON(), "causalLinks": [Any](),
        ]
        if object.keys.contains("correlation_id") {
            let correlationId = try mappingText(object, "correlation_id")
            let mapped = try mapRef(product: "harmovela", kind: "envelope",
                                    record: ["id": correlationId], trusted: false)
            result["correlationRef"] = CorrelationRef(
                source: "harmovela", type: "correlation", id: mapped.id,
                verified: false
            ).toJSON()
        }
        if object.keys.contains("causation_id") {
            let causationId = try mappingText(object, "causation_id")
            let link = CorrelationCausalLink(
                type: "triggered-by",
                target: CorrelationRef(source: "harmovela", type: "event",
                                       id: causationId, verified: false)
            )
            result["causalLinks"] = [link.toJSON() as Any]
        }
        return result
    }

    static func validateObserved(_ record: [String: Any], _ label: String) throws {
        guard let sourceVerified = strictBool(record["sourceVerified"]),
              sourceVerified else {
            throw invalid("\(label): observed state requires sourceVerified")
        }
        guard (record["sourceClass"] as? String) == "independent-observer" else {
            throw invalid("\(label): observed state requires independent-observer")
        }
        guard let evidence = record["evidenceRef"] as? [String: Any],
              !evidence.isEmpty else {
            throw invalid("\(label): observed state requires evidenceRef")
        }
        _ = try validateRef(evidence, allowedTypes: nil, untrusted: false)
    }

    public static func mapOntovelaAssertion(_ record: Any?) throws -> [String: Any] {
        let object = try mappingRecord(record, "ONTOVELA StateAssertion")
        let assertionId = try mappingText(object, "id")
        _ = try mappingText(object, "source")
        let stateKind = try mappingText(object, "stateKind")
        guard worldStateKinds.contains(stateKind) else {
            throw invalid("ONTOVELA stateKind not in frozen enum")
        }
        let basis: String
        if object.keys.contains("basisStatus") {
            guard let raw = object["basisStatus"] as? String else {
                throw invalid("ONTOVELA basisStatus not in frozen enum")
            }
            basis = raw
        } else {
            basis = "ready"
        }
        guard worldBasisStatuses.contains(basis) else {
            throw invalid("ONTOVELA basisStatus not in frozen enum")
        }
        if basis == "ready" && !realBasisAllowedKinds.contains(stateKind) {
            throw invalid("ONTOVELA ready basis requires observed, reported or derived state")
        }
        if stateKind == "observed" {
            try validateObserved(object, "ONTOVELA assertion")
        }
        let ref = try mapRef(product: "ontovela", kind: "assertion",
                             record: ["id": assertionId], trusted: false)
        var result: [String: Any] = [
            "assertionRef": ref.toJSON(), "stateKind": stateKind, "basisStatus": basis,
        ]
        if object.keys.contains("evidenceRef") {
            let evidence = try validateRef(object["evidenceRef"], allowedTypes: nil,
                                          untrusted: true)
            result["evidenceRef"] = evidence.toJSON(includeVerified: true)
        }
        return result
    }

    public static func mapOntovelaEffect(_ record: Any?) throws -> [String: Any] {
        let object = try mappingRecord(record, "ONTOVELA effect")
        let effectId = try mappingText(object, "effectId")
        let stateKind = try mappingText(object, "stateKind")
        guard worldStateKinds.contains(stateKind) else {
            throw invalid("ONTOVELA effect stateKind is required and must be in frozen enum")
        }
        if stateKind == "observed" {
            try validateObserved(object, "ONTOVELA effect")
        }
        guard object["evidenceRef"] is [String: Any] else {
            throw invalid("ONTOVELA effect requires evidenceRef")
        }
        let effectRef = try mapRef(product: "ontovela", kind: "effect",
                                   record: ["id": effectId], trusted: false)
        var assertionId: String
        if let raw = object["assertionId"], jsonTruthy(raw) {
            guard let text = raw as? String else {
                throw invalid("ONTOVELA assertionId must be a string")
            }
            assertionId = text
        } else {
            assertionId = "effect:\(effectId)"
        }
        let assertionRef = try mapRef(product: "ontovela", kind: "assertion",
                                      record: ["id": assertionId], trusted: false)
        let evidence = try validateRef(object["evidenceRef"], allowedTypes: nil,
                                       untrusted: true)
        return [
            "effectRef": effectRef.toJSON(),
            "assertionRef": assertionRef.toJSON(),
            "stateKind": stateKind,
            "evidenceRef": evidence.toJSON(includeVerified: true),
        ]
    }

    public static func mapKelivelaRecord(_ record: Any?) throws -> [String: Any] {
        let object = try mappingRecord(record, "Kelivela record")
        let kind = object["kind"] as? String
        guard kind == "sandbox" || kind == "operation" else {
            throw invalid("unknown Kelivela mapping kind")
        }
        let id = try mappingText(object, "id")
        let ref = try mapRef(product: "kelivela", kind: kind!,
                             record: ["id": id], trusted: false)
        return ["ref": ref.toJSON()]
    }
}
