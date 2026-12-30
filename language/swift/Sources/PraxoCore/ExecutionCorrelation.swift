import Foundation

public struct ExecutionCorrelation: Equatable {
    public let runID: String
    public let rootRunID: String
    public let parentRunID: String
    public let sessionID: String

    public static var current: ExecutionCorrelation? {
        executionCorrelationStorage().current
    }

    static func enter(_ runID: String, _ sessionID: String) -> Scope {
        let storage = executionCorrelationStorage()
        let parent = storage.current
        let rootRunID: String
        if let parent = parent, !parent.rootRunID.isEmpty {
            rootRunID = parent.rootRunID
        } else {
            rootRunID = runID
        }
        let correlation = ExecutionCorrelation(
            runID: runID,
            rootRunID: rootRunID,
            parentRunID: parent?.runID ?? "",
            sessionID: sessionID
        )
        let previous = storage.current
        storage.current = correlation
        return Scope(previous: previous)
    }

    final class Scope {
        private let previous: ExecutionCorrelation?
        private var closed = false

        fileprivate init(previous: ExecutionCorrelation?) {
            self.previous = previous
        }

        func close() {
            if closed { return }
            closed = true
            executionCorrelationStorage().current = previous
        }
    }
}

private final class CorrelationStorage {
    var current: ExecutionCorrelation?
}

private let executionCorrelationThreadKey = "com.axisvela.praxo.execution.correlation"

private func executionCorrelationStorage() -> CorrelationStorage {
    let dictionary = Thread.current.threadDictionary
    if let existing = dictionary[executionCorrelationThreadKey] as? CorrelationStorage {
        return existing
    }
    let created = CorrelationStorage()
    dictionary[executionCorrelationThreadKey] = created
    return created
}
