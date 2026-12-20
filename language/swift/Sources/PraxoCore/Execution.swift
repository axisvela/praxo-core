import Foundation

final class SecondaryErrorBox {
    var errors: [Error] = []

    func add(_ error: Error) {
        if errors.contains(where: { sameErrorInstance($0, error) }) { return }
        errors.append(error)
    }
}

func sameErrorInstance(_ lhs: Error, _ rhs: Error) -> Bool {
    if let left = lhs as? ExecutionFailure, let right = rhs as? ExecutionFailure {
        if left.secondaryBox === right.secondaryBox { return true }
        if let leftCause = left.cause, let rightCause = right.cause {
            return sameErrorInstance(leftCause, rightCause)
        }
    }
    if let left = lhs as? PraxoError, let right = rhs as? PraxoError,
       left.secondaryBox === right.secondaryBox {
        return true
    }
    if let left = lhs as? ExecutionError, let right = rhs as? ExecutionError {
        if left.secondaryBox === right.secondaryBox { return true }
        return sameErrorInstance(left.primary, right.primary)
    }
    return (lhs as AnyObject) === (rhs as AnyObject)
}

public struct ExecutionError: Error, CustomStringConvertible, LocalizedError {
    public let primary: Error
    let secondaryBox: SecondaryErrorBox

    public init(primary: Error, secondaryErrors: [Error] = []) {
        self.primary = primary
        self.secondaryBox = SecondaryErrorBox()
        for error in secondaryErrors {
            if !sameErrorInstance(primary, error) {
                secondaryBox.add(error)
            }
        }
    }

    public var secondaryErrors: [Error] { secondaryBox.errors }

    public var code: String? {
        if let failure = primary as? ExecutionFailure { return failure.code }
        if let praxo = primary as? PraxoError { return praxo.code }
        if let execution = primary as? ExecutionError { return execution.code }
        return nil
    }

    public var description: String {
        var output = "\(primary)"
        for secondary in secondaryErrors {
            output += "; secondary: \(secondary)"
        }
        return output
    }

    public var errorDescription: String? { description }

    @discardableResult
    public func addSecondary(_ error: Error) -> ExecutionError {
        if !sameErrorInstance(self, error) {
            secondaryBox.add(error)
        }
        return self
    }

    @discardableResult
    public func attachSecondary(_ error: Error) -> ExecutionError {
        addSecondary(error)
    }
}

@discardableResult
public func attachSecondary(_ primary: Error, _ secondary: Error) -> Error {
    if sameErrorInstance(primary, secondary) { return primary }
    if let failure = primary as? ExecutionFailure {
        return failure.attachSecondary(secondary)
    }
    if let praxo = primary as? PraxoError {
        return praxo.attachSecondary(secondary)
    }
    if let execution = primary as? ExecutionError {
        return execution.attachSecondary(secondary)
    }
    return ExecutionError(primary: primary, secondaryErrors: [secondary])
}

public func secondaryErrors(_ error: Error) -> [Error] {
    if let failure = error as? ExecutionFailure { return failure.secondaryErrors }
    if let praxo = error as? PraxoError { return praxo.secondaryErrors }
    if let execution = error as? ExecutionError { return execution.secondaryErrors }
    return []
}

fileprivate struct DeadlineContext {
    let deadlineAt: Date
    let owned: Bool
}

fileprivate final class DeadlineStorage {
    var context: DeadlineContext?
}

private let executionDeadlineThreadKey = "com.axisvela.praxo.execution.deadline"

fileprivate func executionDeadlineStorage() -> DeadlineStorage {
    let dictionary = Thread.current.threadDictionary
    if let existing = dictionary[executionDeadlineThreadKey] as? DeadlineStorage {
        return existing
    }
    let created = DeadlineStorage()
    dictionary[executionDeadlineThreadKey] = created
    return created
}

public enum ExecutionDeadline {
    public final class Scope {
        fileprivate let previous: DeadlineContext?
        private var closed = false

        fileprivate init(previous: DeadlineContext?) {
            self.previous = previous
        }

        public func close() {
            if closed { return }
            closed = true
            executionDeadlineStorage().context = previous
        }
    }

    public static func enter(_ timeout: TimeInterval) -> Scope {
        let storage = executionDeadlineStorage()
        let previous = storage.context
        let candidate = Date().addingTimeInterval(max(0, timeout))
        let deadlineAt = previous.map { min($0.deadlineAt, candidate) } ?? candidate
        storage.context = DeadlineContext(deadlineAt: deadlineAt, owned: true)
        return Scope(previous: previous)
    }

    public static func withDeadline<T>(_ timeout: TimeInterval, _ body: () throws -> T) rethrows -> T {
        let scope = enter(timeout)
        defer { scope.close() }
        return try body()
    }

    public static var active: Bool {
        executionDeadlineStorage().context != nil
    }

    public static var current: Date? {
        executionDeadlineStorage().context?.deadlineAt
    }

    public static var remaining: TimeInterval? {
        guard let context = executionDeadlineStorage().context else { return nil }
        return max(0, context.deadlineAt.timeIntervalSinceNow)
    }

    public static var expired: Bool {
        guard let context = executionDeadlineStorage().context else { return false }
        return Date() >= context.deadlineAt
    }

    public static var owned: Bool {
        executionDeadlineStorage().context?.owned ?? false
    }

    public static func currentDeadline() -> Date? { current }

    public static func remainingTime() -> TimeInterval? { remaining }

    public static func deadlineExpired() -> Bool { expired }

    public static func deadlineOwned() -> Bool { owned }
}

public func currentDeadline() -> Date? { ExecutionDeadline.current }

public func remainingTime() -> TimeInterval? { ExecutionDeadline.remaining }

public func deadlineExpired() -> Bool { ExecutionDeadline.expired }

public func deadlineOwned() -> Bool { ExecutionDeadline.owned }

func currentTaskIsCancelled() -> Bool {
    withUnsafeCurrentTask { task in task?.isCancelled ?? false }
}

public struct OutcomeRecord: Equatable {
    public let runID: String
    public let sessionID: String
    public let state: ExecutionState
    public let reason: String
    public let effectCertainty: EffectCertainty
    public let retryAuthorized: Bool

    public init(runID: String, sessionID: String, state: ExecutionState, reason: String,
                effectCertainty: EffectCertainty = .unknown, retryAuthorized: Bool = false) {
        self.runID = runID
        self.sessionID = sessionID
        self.state = state
        self.reason = reason
        self.effectCertainty = effectCertainty
        self.retryAuthorized = retryAuthorized
    }
}

public protocol OutcomeLedger {
    func recordOutcome(_ record: OutcomeRecord) throws
}

public final class MemoryOutcomeLedger: OutcomeLedger {
    private let lock = NSLock()
    private var recordsByRunID: [String: OutcomeRecord] = [:]
    private var order: [String] = []

    public init() {}

    public func recordOutcome(_ record: OutcomeRecord) throws {
        try Self.validate(record)
        lock.lock()
        defer { lock.unlock() }
        if recordsByRunID[record.runID] == nil {
            order.append(record.runID)
        }
        recordsByRunID[record.runID] = record
    }

    public func loadOutcome(_ runID: String) -> OutcomeRecord? {
        lock.lock()
        defer { lock.unlock() }
        return recordsByRunID[runID]
    }

    public func allRecords() -> [OutcomeRecord] {
        lock.lock()
        defer { lock.unlock() }
        return order.compactMap { recordsByRunID[$0] }
    }

    public static func validate(_ record: OutcomeRecord) throws {
        if record.runID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw PraxoError("AGENT_INVALID_OPTIONS", "execution: outcome run id required")
        }
        if record.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw PraxoError("AGENT_INVALID_OPTIONS", "execution: reason code required")
        }
        if record.retryAuthorized && record.effectCertainty == .unknown {
            throw PraxoError("AGENT_INVALID_OPTIONS", "execution: retry requires known effect certainty")
        }
    }
}
