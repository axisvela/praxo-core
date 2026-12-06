import Foundation

public enum ExecutionState: String {
    case succeeded
    case failed
    case cancelled
}

public enum EffectCertainty: String {
    case committed
    case noEffect = "no-effect"
    case unknown

    public static let all: [EffectCertainty] = [.committed, .noEffect, .unknown]
}

public struct EffectEvidence {
    public let effectVerified: Bool
    public let preEffectVerified: Bool
    public let retrySafe: Bool

    public init(effectVerified: Bool = false, preEffectVerified: Bool = false,
                retrySafe: Bool = false) throws {
        if effectVerified && preEffectVerified {
            throw PraxoError("AGENT_INVALID_OPTIONS", "candidate: contradictory effect evidence")
        }
        self.effectVerified = effectVerified
        self.preEffectVerified = preEffectVerified
        self.retrySafe = retrySafe
    }

    public var certainty: EffectCertainty {
        if effectVerified { return .committed }
        if preEffectVerified { return .noEffect }
        return .unknown
    }

    public var retryAuthorized: Bool {
        retrySafe && certainty != .unknown
    }
}

public struct ExecutionOutcome {
    public let state: ExecutionState
    public let reason: String?
    public let effectCertainty: EffectCertainty
    public let retryAuthorized: Bool

    public init(state: ExecutionState, reason: String? = nil,
                effectCertainty: EffectCertainty = .unknown,
                retryAuthorized: Bool = false) throws {
        if retryAuthorized && effectCertainty == .unknown {
            throw PraxoError("AGENT_INVALID_OPTIONS", "candidate: retry requires known effects")
        }
        self.state = state
        self.reason = reason
        self.effectCertainty = effectCertainty
        self.retryAuthorized = retryAuthorized
    }

    public static func fromFailure(_ failure: ExecutionFailure, _ evidence: EffectEvidence,
                                   state: ExecutionState = .failed) throws -> ExecutionOutcome {
        try ExecutionOutcome(
            state: state,
            reason: failure.code,
            effectCertainty: evidence.certainty,
            retryAuthorized: evidence.retryAuthorized
        )
    }

    public static func fromSuccess(_ reason: String, _ evidence: EffectEvidence) throws -> ExecutionOutcome {
        try ExecutionOutcome(
            state: .succeeded,
            reason: reason,
            effectCertainty: evidence.certainty,
            retryAuthorized: evidence.retryAuthorized
        )
    }

    public func wire() -> [String: Any] {
        var output: [String: Any] = [
            "state": state.rawValue,
            "effectCertainty": effectCertainty.rawValue,
            "retryAuthorized": retryAuthorized,
        ]
        if let reason = reason { output["reason"] = reason }
        return output
    }
}

public enum ExecutionMetricLabels {
    public static let fields = ["code", "category", "operation"]

    public static func project(_ labels: [String: Any]) throws -> [String: String] {
        for key in labels.keys where !fields.contains(key) {
            throw PraxoError("AGENT_INVALID_OPTIONS", "candidate: unbounded metric label: \(key)")
        }
        var output: [String: String] = [:]
        for field in fields {
            guard let value = labels[field] as? String, !value.isEmpty else {
                throw PraxoError("AGENT_INVALID_OPTIONS", "candidate: missing metric label: \(field)")
            }
            output[field] = value
        }
        return output
    }

    public static func fromFailure(_ failure: ExecutionFailure) -> [String: String] {
        ["code": failure.code, "category": failure.category, "operation": failure.operation]
    }
}
