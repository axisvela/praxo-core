import Foundation

import Foundation

public final class Contract04Parent {
    let parent: Contract04Parent?
    public let depth: Int
    public let tools: Set<String>
    let delegable: Set<String>
    let denied: Set<String>
    let policies: [Contract04Policy]
    let policyError: Bool
    var cancelledState = false

    public var cancelled: Bool { cancelledState }

    init(parent: Contract04Parent?, depth: Int, tools: Set<String>,
         delegable: Set<String>, denied: Set<String>,
         policies: [Contract04Policy], policyError: Bool) {
        self.parent = parent
        self.depth = depth
        self.tools = tools
        self.delegable = delegable
        self.denied = denied
        self.policies = policies
        self.policyError = policyError
    }
}

public struct Contract04Admission {
    public let outcome: String
    public let parent: Contract04Parent?

    public init(_ outcome: String, _ parent: Contract04Parent? = nil) {
        self.outcome = outcome
        self.parent = parent
    }
}

public final class Contract04Reservation {
    let node: Contract04Parent
    let unit: String
    let tool: String?
    let action: Action?

    init(node: Contract04Parent, unit: String, tool: String?, action: Action?) {
        self.node = node
        self.unit = unit
        self.tool = tool
        self.action = action
    }
}

public struct Contract04ReservationResult {
    public let outcome: String
    public let reservation: Contract04Reservation?

    public init(_ outcome: String, _ reservation: Contract04Reservation? = nil) {
        self.outcome = outcome
        self.reservation = reservation
    }
}

public final class Contract04TaskResult {
    public let state: String
    public let result: RunResult?
    public let error: Error?

    public init(_ state: String, result: RunResult? = nil, error: Error? = nil) {
        self.state = state
        self.result = result
        self.error = error
    }
}

public final class Contract04Task {
    public let parent: Contract04Parent
    let runBody: () throws -> RunResult
    let condition = NSCondition()
    var taskState = "queued"
    var completed: Contract04TaskResult?

    init(parent: Contract04Parent, run: @escaping () throws -> RunResult) {
        self.parent = parent
        self.runBody = run
    }

    public var state: String {
        condition.lock()
        defer { condition.unlock() }
        return taskState
    }

    func beginRunning() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        if taskState != "queued" { return false }
        taskState = "running"
        return true
    }

    func cancelIfQueued() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        if taskState != "queued" { return false }
        taskState = "cancelled"
        completed = Contract04TaskResult("cancelled")
        condition.broadcast()
        return true
    }

    func finish(result: RunResult?, error: Error?) {
        condition.lock()
        defer { condition.unlock() }
        if completed != nil { return }
        if parent.cancelledState {
            taskState = "cancelled"
            completed = Contract04TaskResult("cancelled")
        } else if let error = error {
            taskState = "failed"
            completed = Contract04TaskResult("failed", error: error)
        } else {
            taskState = "completed"
            completed = Contract04TaskResult("completed", result: result)
        }
        condition.broadcast()
    }

    public func wait() -> Contract04TaskResult {
        condition.lock()
        while completed == nil {
            condition.wait()
        }
        let value = completed!
        condition.unlock()
        return value
    }
}
