import Foundation

public enum CorrelationProfile {
    public static let specVersion = "0.5.0"
    public static let profileName = "execution-correlation"
    public static let propagationVersion = "0.5.0"
    public static let propagationKind = "praxo/correlation"
    public static let mcpMetaKey = "praxo.correlation/0.5.0"
    public static let errorCodeInvalid = "AGENT_CORRELATION_INVALID"
    public static let errorCodeConflict = "AGENT_CORRELATION_CONFLICT"
    public static let maxSnapshotBytes = 4096
    public static let maxEnvelopeBytes = 4096
    public static let maxDomainRefs = 32
    public static let maxCausalLinks = 16
    public static let maxPropagationCausalLinks = 8
    public static let maxWorkerEnvelopeDomainRefs = 8
    public static let maxRefIDLength = 256
    public static let maxRefVersionLength = 64
    public static let maxIDLength = 128
    public static let maxTraceStateBytes = 512
    public static let maxTraceStateMembers = 32
    public static let refTypes: [String] = [
        "scope", "correlation", "session", "process", "checkpoint", "run",
        "event", "namespace", "registryAgent", "principal", "instance",
        "policyEvaluation", "policyDecision", "approval", "grant",
        "humanDecision", "effect", "receipt", "operation", "twin",
        "assertion", "snapshot", "sandbox", "external",
    ]
    public static let causalEdges: [String: [String]] = [
        "triggered-by": ["event", "operation", "process"],
        "retry-of": ["run", "operation"],
        "resume-of": ["run", "checkpoint"],
        "compensates": ["effect", "operation"],
        "authorized-by": ["policyDecision"],
        "approved-by": ["approval"],
        "human-decided-by": ["humanDecision"],
        "evaluated-by": ["policyEvaluation"],
        "observes": ["effect", "receipt", "assertion"],
        "links-run": ["run"],
    ]
    public static let effectCertainties = [
        "not-started", "proven-no-effect", "committed", "unknown",
    ]
    public static let worldStateKinds = [
        "observed", "reported", "derived", "inferred", "predicted", "simulated",
    ]
    public static let worldBasisStatuses = ["ready", "stale", "unknown", "conflicted"]
    public static let realBasisAllowedKinds = ["observed", "reported", "derived"]
}

public struct CorrelationRef: Equatable {
    public var source: String
    public var type: String
    public var id: String
    public var version: String?
    public var verified: Bool

    public init(source: String, type: String, id: String,
                version: String? = nil, verified: Bool = false) {
        self.source = source
        self.type = type
        self.id = id
        self.version = version
        self.verified = verified
    }

    public func toJSON(includeVerified: Bool = true) -> [String: Any] {
        var result: [String: Any] = ["source": source, "type": type, "id": id]
        if let version = version {
            result["version"] = version
        }
        if includeVerified {
            result["verified"] = verified
        }
        return result
    }
}

public struct CorrelationCausalLink: Equatable {
    public var type: String
    public var target: CorrelationRef

    public init(type: String, target: CorrelationRef) {
        self.type = type
        self.target = target
    }

    public func toJSON(includeVerified: Bool = true) -> [String: Any] {
        ["type": type, "target": target.toJSON(includeVerified: includeVerified)]
    }
}

public struct CorrelationSnapshot: Equatable {
    public var runId: String?
    public var rootRunId: String?
    public var parentRunId: String?
    public var actionId: String?
    public var attemptId: String?
    public var sessionId: String?
    public var scopeRef: CorrelationRef?
    public var correlationRef: CorrelationRef?
    public var sessionRef: CorrelationRef?
    public var processRef: CorrelationRef?
    public var checkpointRef: CorrelationRef?
    public var domainRefs: [CorrelationRef]
    public var causalLinks: [CorrelationCausalLink]

    public init(runId: String? = nil, rootRunId: String? = nil,
                parentRunId: String? = nil, actionId: String? = nil,
                attemptId: String? = nil, sessionId: String? = nil,
                scopeRef: CorrelationRef? = nil,
                correlationRef: CorrelationRef? = nil,
                sessionRef: CorrelationRef? = nil,
                processRef: CorrelationRef? = nil,
                checkpointRef: CorrelationRef? = nil,
                domainRefs: [CorrelationRef] = [],
                causalLinks: [CorrelationCausalLink] = []) {
        self.runId = runId
        self.rootRunId = rootRunId
        self.parentRunId = parentRunId
        self.actionId = actionId
        self.attemptId = attemptId
        self.sessionId = sessionId
        self.scopeRef = scopeRef
        self.correlationRef = correlationRef
        self.sessionRef = sessionRef
        self.processRef = processRef
        self.checkpointRef = checkpointRef
        self.domainRefs = domainRefs
        self.causalLinks = causalLinks
    }

    public init(json value: Any?, untrusted: Bool = false) throws {
        let validated = try CorrelationProfile.validateJSON(value, untrusted: untrusted)
        self = CorrelationProfile.snapshotFromValidated(validated)
    }

    public func toJSON() -> [String: Any] {
        var result: [String: Any] = [:]
        if let runId = runId { result["runId"] = runId }
        if let rootRunId = rootRunId { result["rootRunId"] = rootRunId }
        if let parentRunId = parentRunId { result["parentRunId"] = parentRunId }
        if let actionId = actionId { result["actionId"] = actionId }
        if let attemptId = attemptId { result["attemptId"] = attemptId }
        if let sessionId = sessionId { result["sessionId"] = sessionId }
        if let ref = scopeRef { result["scopeRef"] = ref.toJSON() }
        if let ref = correlationRef { result["correlationRef"] = ref.toJSON() }
        if let ref = sessionRef { result["sessionRef"] = ref.toJSON() }
        if let ref = processRef { result["processRef"] = ref.toJSON() }
        if let ref = checkpointRef { result["checkpointRef"] = ref.toJSON() }
        if !domainRefs.isEmpty {
            result["domainRefs"] = domainRefs.map { $0.toJSON() }
        }
        if !causalLinks.isEmpty {
            result["causalLinks"] = causalLinks.map { $0.toJSON() }
        }
        return result
    }
}

public struct CorrelationHostContext: Equatable {
    public var scopeRef: CorrelationRef?
    public var correlationRef: CorrelationRef?
    public var sessionRef: CorrelationRef?
    public var processRef: CorrelationRef?

    public init(scopeRef: CorrelationRef? = nil,
                correlationRef: CorrelationRef? = nil,
                sessionRef: CorrelationRef? = nil,
                processRef: CorrelationRef? = nil) {
        self.scopeRef = scopeRef
        self.correlationRef = correlationRef
        self.sessionRef = sessionRef
        self.processRef = processRef
    }

    public init(json value: Any?) throws {
        if value == nil || value is NSNull {
            self.init()
            return
        }
        guard let object = value as? [String: Any] else {
            throw CorrelationProfile.invalid("host context must be an object")
        }
        let allowed: Set<String> = ["scopeRef", "correlationRef", "sessionRef", "processRef"]
        for key in object.keys where !allowed.contains(key) {
            throw CorrelationProfile.invalid("host context contains non-host keys")
        }
        func field(_ key: String, _ type: String) throws -> CorrelationRef? {
            guard object.keys.contains(key) else { return nil }
            return try CorrelationProfile.validateRef(
                object[key], allowedTypes: [type], untrusted: false
            )
        }
        let scope = try field("scopeRef", "scope")
        let correlation = try field("correlationRef", "correlation")
        let session = try field("sessionRef", "session")
        let process = try field("processRef", "process")
        self.init(scopeRef: scope, correlationRef: correlation,
                  sessionRef: session, processRef: process)
    }
}

public struct CorrelationRetryInput: Equatable {
    public var effectCertainty: String
    public var idempotent: Bool
    public var hasIdempotencyKey: Bool
    public var reconciled: Bool
    public var effectConfirmedAbsent: Bool

    public init(effectCertainty: String, idempotent: Bool = false,
                hasIdempotencyKey: Bool = false, reconciled: Bool = false,
                effectConfirmedAbsent: Bool = false) {
        self.effectCertainty = effectCertainty
        self.idempotent = idempotent
        self.hasIdempotencyKey = hasIdempotencyKey
        self.reconciled = reconciled
        self.effectConfirmedAbsent = effectConfirmedAbsent
    }

    public init(json value: Any?) throws {
        guard let object = value as? [String: Any] else {
            throw CorrelationProfile.invalid("retry input must be an object")
        }
        guard let certainty = object["effectCertainty"] as? String else {
            throw CorrelationProfile.invalid("unknown effectCertainty")
        }
        func boolean(_ key: String) throws -> Bool {
            guard object.keys.contains(key) else { return false }
            guard let value = CorrelationProfile.strictBool(object[key]) else {
                throw CorrelationProfile.invalid("\(key) must be boolean")
            }
            return value
        }
        self.effectCertainty = certainty
        self.idempotent = try boolean("idempotent")
        self.hasIdempotencyKey = try boolean("hasIdempotencyKey")
        self.reconciled = try boolean("reconciled")
        self.effectConfirmedAbsent = try boolean("effectConfirmedAbsent")
    }
}

public struct CorrelationRetryDecision: Equatable {
    public var allowRetry: Bool
    public var reason: String

    public init(allowRetry: Bool, reason: String) {
        self.allowRetry = allowRetry
        self.reason = reason
    }

    public func toJSON() -> [String: Any] {
        ["allowRetry": allowRetry, "reason": reason]
    }
}

public struct CorrelationEnvelope: Equatable {
    public var kind: String
    public var version: String
    public var runId: String
    public var rootRunId: String
    public var sessionId: String?
    public var correlationRef: CorrelationRef?
    public var sessionRef: CorrelationRef?
    public var processRef: CorrelationRef?
    public var checkpointRef: CorrelationRef?
    public var domainRefs: [CorrelationRef]
    public var causalLinks: [CorrelationCausalLink]

    public func toJSON() -> [String: Any] {
        var result: [String: Any] = [
            "kind": kind, "version": version,
            "runId": runId, "rootRunId": rootRunId,
        ]
        if let sessionId = sessionId { result["sessionId"] = sessionId }
        if let ref = correlationRef { result["correlationRef"] = ref.toJSON(includeVerified: false) }
        if let ref = sessionRef { result["sessionRef"] = ref.toJSON(includeVerified: false) }
        if let ref = processRef { result["processRef"] = ref.toJSON(includeVerified: false) }
        if let ref = checkpointRef { result["checkpointRef"] = ref.toJSON(includeVerified: false) }
        if !domainRefs.isEmpty {
            result["domainRefs"] = domainRefs.map { $0.toJSON(includeVerified: false) }
        }
        if !causalLinks.isEmpty {
            result["causalLinks"] = causalLinks.map { $0.toJSON(includeVerified: false) }
        }
        return result
    }
}

public struct CorrelationTraceParent: Equatable {
    public var version: String
    public var traceId: String
    public var spanId: String
    public var flags: String
    public var sampled: Bool

    public func toJSON() -> [String: Any] {
        ["version": version, "traceId": traceId, "spanId": spanId,
         "flags": flags, "sampled": sampled]
    }
}

public struct CorrelationTraceStateMember: Equatable {
    public var key: String
    public var value: String

    public func toJSON() -> [String: Any] {
        ["key": key, "value": value]
    }
}

public struct CorrelationObservation: Equatable {
    public var traceId: String
    public var spanId: String
    public var flags: String
    public var sampled: Bool
    public var tracestate: String?

    public func toJSON() -> [String: Any] {
        ["traceId": traceId, "spanId": spanId, "flags": flags,
         "sampled": sampled, "tracestate": tracestate ?? NSNull()]
    }
}
