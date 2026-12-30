import Foundation

public final class Contract04Delegation {
    public let root: Contract04Parent
    public let maxDepth: Int
    public let limits: [String: Int]
    public let workers: Int
    public let queueCapacity: Int

    let condition = NSCondition()
    var nodes: [Contract04Parent] = []
    var identities = Set<String>()
    var usedReservations = Set<String>()
    var reservations: [String: Contract04Reservation] = [:]
    var consumedLedger: [String: Int] = [
        "childRuns": 0, "modelCalls": 0, "toolCalls": 0,
    ]
    let frozenTools: [String: Tool]
    var queue: [Contract04Task] = []
    var tasks: [Contract04Task] = []
    var sequence = 0
    var active = 0
    var effectsCount = 0
    var paused = false
    var stopped = false
    var workersStarted = false

    public init(
        maxDepth: Any? = nil,
        limits: [String: Any],
        tools: [String],
        delegable: [String],
        ceiling: [String],
        registry: ToolRegistry? = nil,
        policies: [Contract04Policy] = [],
        deniedTools: [String] = [],
        policyError: Bool = false,
        workers: Int = 1,
        queueCapacity: Int = 64
    ) throws {
        guard let depth = Contract04Delegation.portableInt(maxDepth) else {
            throw PraxoError("AGENT_INVALID_OPTIONS",
                             "explicit portable integer required for maxDepth")
        }
        guard let parsedLimits = Contract04Delegation.parseLimits(limits) else {
            throw PraxoError("AGENT_INVALID_OPTIONS",
                             "three explicit budgets required")
        }
        guard workers >= 1, workers <= 1024,
              queueCapacity >= 1, queueCapacity <= 2147483647 else {
            throw PraxoError("AGENT_INVALID_OPTIONS", "invalid worker bound")
        }
        self.maxDepth = depth
        self.limits = parsedLimits
        self.workers = workers
        self.queueCapacity = queueCapacity
        let frozen = Set(tools).intersection(Set(ceiling))
        var copiedTools: [String: Tool] = [:]
        if let registry = registry {
            for name in frozen {
                copiedTools[name] = try registry.get(name)
            }
        }
        self.frozenTools = copiedTools
        self.root = Contract04Parent(
            parent: nil, depth: 0, tools: frozen,
            delegable: Set(delegable), denied: Set(deniedTools),
            policies: policies, policyError: policyError)
        self.nodes = [root]
        self.identities = ["root"]
    }

    static func portableInt(_ value: Any?) -> Int? {
        guard let value = value else { return nil }
        if Contract04Json.isBool(value) { return nil }
        guard let int = value as? Int else { return nil }
        if int < 0 || int > 2147483647 { return nil }
        return int
    }

    static func parseLimits(_ values: [String: Any]) -> [String: Int]? {
        let units: Set<String> = ["childRuns", "modelCalls", "toolCalls"]
        guard values.count == 3, Set(values.keys) == units else { return nil }
        var out: [String: Int] = [:]
        for key in units {
            guard let int = portableInt(values[key]) else { return nil }
            out[key] = int
        }
        return out
    }

    public var consumed: [String: Int] {
        condition.lock()
        defer { condition.unlock() }
        return consumedLedger
    }

    public var effects: Int {
        condition.lock()
        defer { condition.unlock() }
        return effectsCount
    }

    func containsNode(_ node: Contract04Parent) -> Bool {
        nodes.contains { $0 === node }
    }

    func availableLocked(_ unit: String) -> Bool {
        guard let limit = limits[unit], let used = consumedLedger[unit] else {
            return false
        }
        let reserved = reservations.values.filter { $0.unit == unit }.count
        return used + reserved < limit
    }

    func admitLocked(
        parent: Any?, tools: [String], identity: String? = nil,
        deniedTools: [String] = [], policy: Contract04Policy? = nil,
        request: [String: Any] = [:]
    ) -> Contract04Admission {
        let forbidden: Set<String> = [
            "depth", "maxDepth", "limits", "ledger", "allowNoPolicy", "policy",
        ]
        if request.keys.contains(where: forbidden.contains) {
            return Contract04Admission("reset-denied")
        }
        guard let parentNode = parent as? Contract04Parent,
              containsNode(parentNode) else {
            return Contract04Admission("parent-denied")
        }
        if parentNode.cancelledState { return Contract04Admission("cancelled") }
        let id: String
        if let identity = identity {
            id = identity
        } else {
            sequence += 1
            id = "child-\(sequence)"
        }
        if identities.contains(id) { return Contract04Admission("identity-denied") }
        if parentNode.depth + 1 > maxDepth {
            return Contract04Admission("depth-denied")
        }
        let names = Set(tools)
        if !parentNode.tools.intersection(parentNode.delegable).isSuperset(of: names) {
            return Contract04Admission("scope-denied")
        }
        if !availableLocked("childRuns") {
            return Contract04Admission("budget-denied")
        }
        consumedLedger["childRuns"] = (consumedLedger["childRuns"] ?? 0) + 1
        var nextPolicies = parentNode.policies
        if let policy = policy { nextPolicies.append(policy) }
        let node = Contract04Parent(
            parent: parentNode, depth: parentNode.depth + 1, tools: names,
            delegable: names.intersection(parentNode.delegable),
            denied: parentNode.denied.union(Set(deniedTools)),
            policies: nextPolicies, policyError: parentNode.policyError)
        nodes.append(node)
        identities.insert(id)
        return Contract04Admission("admitted", node)
    }

    public func admit(
        parent: Any?, tools: [String], identity: String? = nil,
        deniedTools: [String] = [], policy: Contract04Policy? = nil,
        request: [String: Any] = [:]
    ) -> Contract04Admission {
        condition.lock()
        defer { condition.unlock() }
        return admitLocked(parent: parent, tools: tools, identity: identity,
                           deniedTools: deniedTools, policy: policy, request: request)
    }

    func authorizeLocked(
        parent: Any?, unit: String, tool: String?, action: Action?
    ) -> String {
        guard let node = parent as? Contract04Parent, containsNode(node) else {
            return "parent-denied"
        }
        if node.cancelledState { return "cancelled" }
        if unit != "modelCalls" && unit != "toolCalls" { return "unit-denied" }
        if unit == "toolCalls" && !node.tools.contains(tool ?? "") {
            return "scope-denied"
        }
        if node.policyError { return "policy-error" }
        if unit == "toolCalls" && node.denied.contains(tool ?? "") {
            return "policy-denied"
        }
        for policy in node.policies {
            do {
                let arguments = action?.arguments.map {
                    Contract04Json.deepCopyDictionary($0)
                } ?? [:]
                let request = Action(
                    kind: action?.kind ?? (unit == "modelCalls" ? "model.generate" : "tool.invoke"),
                    sessionID: action?.sessionID ?? "",
                    toolName: tool ?? "",
                    arguments: arguments)
                let decision = try policy(request)
                if !decision.allowed { return "policy-denied" }
            } catch {
                return "policy-error"
            }
        }
        return "allowed"
    }

    func reserveLocked(
        parent: Any?, unit: String, identity: String,
        tool: String?, action: Action?
    ) -> Contract04ReservationResult {
        let authorized = authorizeLocked(
            parent: parent, unit: unit, tool: tool, action: action)
        if authorized != "allowed" {
            return Contract04ReservationResult(authorized)
        }
        if usedReservations.contains(identity) {
            return Contract04ReservationResult("reservation-denied")
        }
        if !availableLocked(unit) {
            return Contract04ReservationResult("budget-denied")
        }
        guard let node = parent as? Contract04Parent else {
            return Contract04ReservationResult("parent-denied")
        }
        let snapshot: Action?
        if let action = action {
            snapshot = Action(
                kind: action.kind, sessionID: action.sessionID,
                toolName: action.toolName,
                arguments: action.arguments.map {
                    Contract04Json.deepCopyDictionary($0)
                } ?? [:])
        } else {
            snapshot = nil
        }
        let reservation = Contract04Reservation(
            node: node, unit: unit, tool: tool, action: snapshot)
        usedReservations.insert(identity)
        reservations[identity] = reservation
        return Contract04ReservationResult("reserved", reservation)
    }

    public func reserve(
        parent: Any?, unit: String, identity: String,
        tool: String? = nil, action: Action? = nil
    ) -> Contract04ReservationResult {
        condition.lock()
        defer { condition.unlock() }
        return reserveLocked(parent: parent, unit: unit, identity: identity,
                             tool: tool, action: action)
    }

    func dispatchLocked(_ reservation: Any?) -> String {
        guard let target = reservation as? Contract04Reservation else {
            return "reservation-denied"
        }
        guard let entry = reservations.first(where: { $0.value === target }) else {
            return "reservation-denied"
        }
        reservations.removeValue(forKey: entry.key)
        let saved = entry.value
        let authorized = authorizeLocked(
            parent: saved.node, unit: saved.unit, tool: saved.tool,
            action: saved.action)
        if authorized != "allowed" { return authorized }
        consumedLedger[saved.unit] = (consumedLedger[saved.unit] ?? 0) + 1
        if saved.unit == "toolCalls" { effectsCount += 1 }
        return "dispatched"
    }

    public func dispatch(_ reservation: Any?) -> String {
        condition.lock()
        defer { condition.unlock() }
        return dispatchLocked(reservation)
    }

    public func release(_ reservation: Any?) -> String {
        condition.lock()
        defer { condition.unlock() }
        guard let target = reservation as? Contract04Reservation else {
            return "reservation-denied"
        }
        guard let entry = reservations.first(where: { $0.value === target }) else {
            return "reservation-denied"
        }
        reservations.removeValue(forKey: entry.key)
        return "released"
    }

    func callLocked(
        _ parent: Any?, unit: String, tool: String? = nil, action: Action? = nil
    ) -> String {
        sequence += 1
        let result = reserveLocked(
            parent: parent, unit: unit, identity: "call-\(sequence)",
            tool: tool, action: action)
        if result.outcome == "reserved" {
            return dispatchLocked(result.reservation)
        }
        return result.outcome
    }

    public func call(
        _ parent: Any?, unit: String, tool: String? = nil, action: Action? = nil
    ) -> String {
        condition.lock()
        defer { condition.unlock() }
        return callLocked(parent, unit: unit, tool: tool, action: action)
    }

    func isDescendant(_ node: Contract04Parent, of target: Contract04Parent) -> Bool {
        var current: Contract04Parent? = node
        while let item = current {
            if item === target { return true }
            current = item.parent
        }
        return false
    }

    public func cancel(_ parent: Any?) -> String {
        condition.lock()
        defer { condition.unlock() }
        guard let target = parent as? Contract04Parent, containsNode(target) else {
            return "parent-denied"
        }
        for node in nodes where isDescendant(node, of: target) {
            node.cancelledState = true
        }
        reservations = reservations.filter { !$0.value.node.cancelledState }
        for task in tasks where task.parent.cancelledState {
            _ = task.cancelIfQueued()
        }
        queue.removeAll { $0.state != "queued" }
        condition.broadcast()
        return "cancelled"
    }

    public func pause() {
        condition.lock()
        paused = true
        condition.unlock()
    }

    public func resume() {
        condition.lock()
        paused = false
        condition.broadcast()
        condition.unlock()
    }

    public func shutdown() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    public func launchAgent(
        parent: Any?, tools: [String], model: Model, session: Session,
        prompt: String, policy: Contract04Policy? = nil,
        request: [String: Any] = [:],
        onInterruptDecision: InterruptHandler? = nil,
        interruptOn: [String] = []
    ) throws -> Contract04Task {
        condition.lock()
        if queue.count + active >= queueCapacity + workers {
            condition.unlock()
            throw Contract04Delegation.rejectError("queue-denied", "childRuns")
        }
        let admission = admitLocked(
            parent: parent, tools: tools, policy: policy, request: request)
        guard let node = admission.parent else {
            condition.unlock()
            throw Contract04Delegation.rejectError(admission.outcome, "childRuns")
        }
        let task = Contract04Task(parent: node) {
            try self.runAgent(
                parent: node, model: model, session: session, prompt: prompt,
                onInterruptDecision: onInterruptDecision, interruptOn: interruptOn)
        }
        tasks.append(task)
        queue.append(task)
        if !workersStarted {
            workersStarted = true
            for _ in 0..<workers {
                startWorker()
            }
        }
        condition.broadcast()
        condition.unlock()
        return task
    }

    func startWorker() {
        let thread = Thread { [weak self] in
            guard let self = self else { return }
            while true {
                self.condition.lock()
                while !self.stopped && (self.paused || self.queue.isEmpty) {
                    self.condition.wait()
                }
                if self.stopped {
                    self.condition.unlock()
                    return
                }
                let task = self.queue.removeFirst()
                if !self.containsNode(task.parent) || task.parent.cancelledState {
                    _ = task.cancelIfQueued()
                    self.condition.broadcast()
                    self.condition.unlock()
                    continue
                }
                if !task.beginRunning() {
                    self.condition.broadcast()
                    self.condition.unlock()
                    continue
                }
                self.active += 1
                self.condition.unlock()
                var result: RunResult?
                var failure: Error?
                do {
                    result = try task.runBody()
                } catch {
                    failure = error
                }
                self.condition.lock()
                task.finish(result: result, error: failure)
                self.active -= 1
                self.condition.broadcast()
                self.condition.unlock()
            }
        }
        thread.start()
    }

    static func rejectError(_ outcome: String, _ unit: String) -> PraxoError {
        let code: String
        switch outcome {
        case "scope-denied":
            code = unit == "childRuns" ? "AGENT_INVALID_OPTIONS" : "AGENT_TOOL_NOT_ALLOWED"
        case "policy-denied":
            code = "AGENT_POLICY_DENIED"
        case "policy-error":
            code = "POLICY_ERROR"
        case "cancelled":
            code = "AGENT_CANCELLED"
        case "budget-denied":
            if unit == "modelCalls" {
                code = "AGENT_MODEL_CALL_LIMIT"
            } else if unit == "toolCalls" {
                code = "AGENT_TOOL_CALL_LIMIT"
            } else {
                code = "AGENT_INVALID_OPTIONS"
            }
        default:
            code = "AGENT_INVALID_OPTIONS"
        }
        return PraxoError(code, "governed delegation \(outcome)")
    }
}
