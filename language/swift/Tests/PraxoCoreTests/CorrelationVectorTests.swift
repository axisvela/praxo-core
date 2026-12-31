import Foundation
import XCTest
import PraxoCore

struct CorrelationVectorFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

func correlationCheck(_ condition: Bool, _ message: String) throws {
    if !condition { throw CorrelationVectorFailure(message: message) }
}

func correlationSpecRoot() throws -> String {
    let environment = ProcessInfo.processInfo.environment
    if let configured = environment["PRAXO_SPEC_ROOT"], !configured.isEmpty {
        let path = configured + "/contract-0.5.0/profile.json"
        try correlationCheck(FileManager.default.fileExists(atPath: path),
                             "configured spec root missing: \(configured)")
        return configured
    }
    var directory = FileManager.default.currentDirectoryPath
    while true {
        let candidate = directory + "/spec"
        if FileManager.default.fileExists(
            atPath: candidate + "/contract-0.5.0/profile.json") {
            return candidate
        }
        let parent = URL(fileURLWithPath: directory).deletingLastPathComponent().path
        if parent == directory {
            throw CorrelationVectorFailure(message: "contract-0.5.0 fixtures missing")
        }
        directory = parent
    }
}

func correlationFixture(_ name: String) throws -> [String: Any] {
    let path = try correlationSpecRoot() + "/contract-0.5.0/" + name
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw CorrelationVectorFailure(message: "fixture is not an object: \(name)")
    }
    return object
}

func vectorBool(_ value: Any?) -> Bool? {
    guard let value = value, !(value is NSNull) else { return nil }
    if type(of: value) == Bool.self { return value as? Bool }
    guard let number = value as? NSNumber else { return nil }
    return String(cString: number.objCType) == "c" ? number.boolValue : nil
}

func vectorObject(_ value: Any?, _ label: String) throws -> [String: Any] {
    guard let object = value as? [String: Any] else {
        throw PraxoError(CorrelationProfile.errorCodeInvalid, "\(label) must be an object")
    }
    return object
}

func vectorOptionalString(_ value: Any?) throws -> String? {
    if value == nil || value is NSNull { return nil }
    guard let text = value as? String else {
        throw PraxoError(CorrelationProfile.errorCodeInvalid, "expected string")
    }
    return text
}

func vectorRequiredString(_ value: Any?) throws -> String {
    guard let text = try vectorOptionalString(value) else {
        throw PraxoError(CorrelationProfile.errorCodeInvalid, "missing string")
    }
    return text
}

func vectorFlag(_ input: [String: Any], _ key: String, _ fallback: Bool = false) throws -> Bool {
    guard input.keys.contains(key) else { return fallback }
    guard let value = vectorBool(input[key]) else {
        throw PraxoError(CorrelationProfile.errorCodeInvalid, "\(key) must be boolean")
    }
    return value
}

func vectorOptionalRef(_ value: Any?, _ type: String) throws -> CorrelationRef? {
    if value == nil || value is NSNull { return nil }
    return try CorrelationProfile.validateRef(value, allowedTypes: [type], untrusted: false)
}

func vectorSnapshot(_ value: Any?) throws -> CorrelationSnapshot {
    try CorrelationSnapshot(json: value)
}

func vectorHostScope(_ value: Any?) throws -> CorrelationRef? {
    try vectorOptionalRef(value, "scope")
}

func executeCorrelationVector(op: String, input: Any?) throws -> Any? {
    switch op {
    case "validate":
        let data = try vectorObject(input, "input")
        let untrusted = try vectorFlag(data, "untrusted")
        return try CorrelationProfile.validateJSON(data["snapshot"], untrusted: untrusted)
    case "start_run":
        let data = try vectorObject(input, "input")
        let parentValue = data["parent"]
        let parent: CorrelationSnapshot? =
            (parentValue == nil || parentValue is NSNull)
                ? nil : try vectorSnapshot(parentValue)
        let runId = try vectorRequiredString(data["run_id"])
        let sessionId = try vectorOptionalString(data["session_id"])
        let host = try CorrelationHostContext(json: data["host"])
        return try CorrelationProfile.startRun(parent: parent, runId: runId,
                                               sessionId: sessionId, host: host).toJSON()
    case "start_action":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        let actionId = try vectorRequiredString(data["action_id"])
        return try CorrelationProfile.startAction(snapshot, actionId: actionId).toJSON()
    case "start_attempt":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        let attemptId = try vectorRequiredString(data["attempt_id"])
        return try CorrelationProfile.startAttempt(snapshot, attemptId: attemptId).toJSON()
    case "authorize_retry":
        let data = try vectorObject(input, "input")
        return try CorrelationProfile.authorizeRetry(
            CorrelationRetryInput(json: data)).toJSON()
    case "resume_run":
        let data = try vectorObject(input, "input")
        let previous = try vectorSnapshot(data["previous"])
        let newRunId = try vectorRequiredString(data["new_run_id"])
        let checkpointRef = try vectorOptionalRef(data["checkpoint_ref"], "checkpoint")
        let relationValue = data.keys.contains("relation") ? data["relation"] : "resume-of"
        let relation = try vectorRequiredString(relationValue)
        let hostScope = try vectorHostScope(data["host_scope_ref"])
        return try CorrelationProfile.resumeRun(
            previous: previous, newRunId: newRunId, checkpointRef: checkpointRef,
            relation: relation, hostScopeRef: hostScope).toJSON()
    case "add_causal_link":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        let untrusted = try vectorFlag(data, "untrusted")
        let link = try CorrelationProfile.validateLink(data["link"], untrusted: untrusted)
        return try CorrelationProfile.addCausalLink(snapshot, link: link,
                                                     untrusted: untrusted).toJSON()
    case "add_domain_ref":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        let untrusted = try vectorFlag(data, "untrusted")
        let ref = try CorrelationProfile.validateRef(data["ref"], allowedTypes: nil,
                                                      untrusted: untrusted)
        return try CorrelationProfile.addDomainRef(snapshot, ref: ref,
                                                   untrusted: untrusted).toJSON()
    case "resolve_context":
        let data = try vectorObject(input, "input")
        let explicit = data["explicit"] == nil || data["explicit"] is NSNull
            ? nil : try vectorSnapshot(data["explicit"])
        let ambient = data["ambient"] == nil || data["ambient"] is NSNull
            ? nil : try vectorSnapshot(data["ambient"])
        let untrusted = try vectorFlag(data, "untrusted_explicit")
        return try CorrelationProfile.resolveContext(
            explicit: explicit, ambient: ambient,
            untrustedExplicit: untrusted).toJSON()
    case "project":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        let includeScope = try vectorFlag(data, "include_scope_ref")
        let includeDomain = try vectorFlag(data, "include_domain_refs")
        return try CorrelationProfile.project(snapshot, includeScopeRef: includeScope,
                                              includeDomainRefs: includeDomain)
    default:
        return try executePropagationVector(op: op, input: input)
    }
}

func executePropagationVector(op: String, input: Any?) throws -> Any? {
    switch op {
    case "validate_traceparent":
        return try CorrelationProfile.parseTraceParent(input).toJSON()
    case "format_traceparent":
        let data = try vectorObject(input, "input")
        let flags: Any = data.keys.contains("flags") ? data["flags"]! : "01"
        return try CorrelationProfile.formatTraceParent(
            traceId: data["trace_id"], spanId: data["span_id"], flags: flags)
    case "validate_tracestate":
        return try CorrelationProfile.parseTraceState(input).map { $0.toJSON() as Any }
    case "encode_observation":
        let data = try vectorObject(input, "input")
        func optional(_ key: String) -> Any? {
            guard data.keys.contains(key), !(data[key] is NSNull) else { return nil }
            return data[key]
        }
        let flags: Any = data.keys.contains("flags") ? data["flags"]! : "01"
        let headers = try CorrelationProfile.encodeObservation(
            traceId: optional("trace_id"), spanId: optional("span_id"),
            flags: flags, tracestate: optional("tracestate"),
            traceparent: optional("traceparent"))
        var result: [String: Any] = [:]
        for (key, value) in headers { result[key] = value }
        return result
    case "decode_observation":
        return try CorrelationProfile.decodeObservation(input).toJSON()
    case "decode_envelope":
        return try CorrelationProfile.decodeEnvelope(input).toJSON()
    case "encode_envelope":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        return try CorrelationProfile.encodeEnvelope(snapshot).toJSON()
    case "encode_worker":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        return try CorrelationProfile.encodeWorker(snapshot)
    case "decode_worker":
        let data = try vectorObject(input, "input")
        return try CorrelationProfile.decodeWorker(data["payload"]).toJSON()
    case "encode_mcp_meta":
        let data = try vectorObject(input, "input")
        let snapshot = try vectorSnapshot(data["snapshot"])
        return try CorrelationProfile.encodeMCPMeta(snapshot)
    case "decode_mcp_meta":
        return try CorrelationProfile.decodeMCPMeta(input).toJSON()
    case "adopt_worker_context":
        let data = try vectorObject(input, "input")
        let localRun = try vectorRequiredString(data["local_run_id"])
        let sessionId = try vectorOptionalString(data["session_id"])
        let hostScope = try vectorHostScope(data["host_scope_ref"])
        return try CorrelationProfile.adoptWorkerContext(
            payload: data["payload"], localRunId: localRun, sessionId: sessionId,
            hostScopeRef: hostScope).toJSON()
    case "adopt_mcp_context":
        let data = try vectorObject(input, "input")
        let localRun = try vectorRequiredString(data["local_run_id"])
        let sessionId = try vectorOptionalString(data["session_id"])
        let hostScope = try vectorHostScope(data["host_scope_ref"])
        return try CorrelationProfile.adoptMCPContext(
            meta: data["meta"], localRunId: localRun, sessionId: sessionId,
            hostScopeRef: hostScope).toJSON()
    default:
        return try executeMappingVector(op: op, input: input)
    }
}

func executeMappingVector(op: String, input: Any?) throws -> Any? {
    let data = try vectorObject(input, "input")
    switch op {
    case "map_ref":
        guard let product = data["product"] as? String else {
            throw PraxoError(CorrelationProfile.errorCodeInvalid, "unknown product")
        }
        guard let kind = data["kind"] as? String else {
            throw PraxoError(CorrelationProfile.errorCodeInvalid, "unknown mapping kind")
        }
        let trusted = try vectorFlag(data, "trusted")
        return try CorrelationProfile.mapRef(product: product, kind: kind,
                                             record: data["record"],
                                             trusted: trusted).toJSON()
    case "map_nomivela_evidence":
        return try CorrelationProfile.mapNomivelaEvidence(data["record"]).toJSON()
    case "map_eidovela_context":
        return try CorrelationProfile.mapEidovelaContext(data["record"],
                                                         profile: data["profile"])
    case "map_symbivela_record":
        return try CorrelationProfile.mapSymbivelaRecord(data["record"]).toJSON()
    case "map_rheovela_record":
        return try CorrelationProfile.mapRheovelaRecord(data["record"])
    case "map_aegivela_record":
        return try CorrelationProfile.mapAegivelaRecord(data["record"])
    case "map_harmovela_envelope":
        return try CorrelationProfile.mapHarmovelaEnvelope(data["record"])
    case "map_ontovela_assertion":
        return try CorrelationProfile.mapOntovelaAssertion(data["record"])
    case "map_ontovela_effect":
        return try CorrelationProfile.mapOntovelaEffect(data["record"])
    case "map_kelivela_record":
        return try CorrelationProfile.mapKelivelaRecord(data["record"])
    default:
        throw CorrelationVectorFailure(message: "unknown vector op: \(op)")
    }
}

func executeVector(op: String, input: Any?) throws -> Any? {
    if op.hasPrefix("map_") { return try executeMappingVector(op: op, input: input) }
    if ["validate_traceparent", "format_traceparent", "validate_tracestate",
        "encode_observation", "decode_observation", "encode_envelope", "decode_envelope",
        "encode_worker", "decode_worker", "encode_mcp_meta", "decode_mcp_meta",
        "adopt_worker_context", "adopt_mcp_context"].contains(op) {
        return try executePropagationVector(op: op, input: input)
    }
    return try executeCorrelationVector(op: op, input: input)
}

func runCorrelationVectorFixtures() throws -> Int {
    var total = 0
    for name in ["correlation.json", "propagation.json", "mapping.json"] {
        let fixture = try correlationFixture(name)
        try correlationCheck(fixture["specVersion"] as? String == "0.5.0",
                             "\(name): specVersion mismatch")
        guard let cases = fixture["cases"] as? [Any], !cases.isEmpty else {
            throw CorrelationVectorFailure(message: "\(name): empty cases")
        }
        for raw in cases {
            let item = try vectorObject(raw, "case")
            let caseId = try vectorRequiredString(item["id"])
            let op = try vectorRequiredString(item["op"])
            let expect = try vectorObject(item["expect"], "expect")
            let expectedOK = try vectorFlag(expect, "ok")
            do {
                let result = try executeVector(op: op, input: item["input"])
                try correlationCheck(expectedOK,
                                     "\(name): \(caseId) expected failure \(expect)")
                let expectedResult = expect["result"]
                try correlationCheck(
                    CorrelationProfile.canonicalJSON(result) ==
                        CorrelationProfile.canonicalJSON(expectedResult),
                    "\(name): \(caseId) expected \(String(describing: expectedResult)) got \(String(describing: result))"
                )
            } catch let error as PraxoError {
                try correlationCheck(!expectedOK,
                                     "\(name): \(caseId) unexpected error \(error.code)")
                try correlationCheck(error.code == expect["code"] as? String,
                                     "\(name): \(caseId) expected code \(String(describing: expect["code"])) got \(error.code)")
            }
            total += 1
        }
    }
    return total
}

final class CorrelationVectorTests: XCTestCase {
    func testSpec05Vectors() throws {
        let count = try runCorrelationVectorFixtures()
        XCTAssertEqual(count, 56)
    }
}
