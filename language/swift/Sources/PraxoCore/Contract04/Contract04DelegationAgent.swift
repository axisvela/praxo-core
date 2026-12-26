import Foundation

public extension Contract04Delegation {
    func authorize(
        parent: Any?, unit: String, tool: String? = nil, action: Action? = nil
    ) -> String {
        condition.lock()
        defer { condition.unlock() }
        return authorizeLocked(parent: parent, unit: unit, tool: tool, action: action)
    }

    func runAgent(
        parent: Any?, model: Model, session: Session, prompt: String,
        onInterruptDecision: InterruptHandler? = nil,
        interruptOn: [String] = []
    ) throws -> RunResult {
        guard let node = parent as? Contract04Parent, containsNode(node) else {
            throw Contract04Delegation.rejectError("parent-denied", "childRuns")
        }
        let registry = ToolRegistry()
        let names = node.tools.sorted()
        for name in names {
            guard let inner = frozenTools[name] else {
                throw PraxoError("TOOL_NOT_FOUND", "tool not found: \(name)")
            }
            registry.register(Contract04BudgetTool(
                manager: self, parent: node, inner: inner, sessionID: session.id))
        }
        let options = CandidateOptions(Contract04BudgetModel(
            manager: self, parent: node, inner: model))
        options.tools = registry
        options.allowedTools = names
        options.policyHandler = { action in
            let unit = action.kind == "tool.invoke" ? "toolCalls" : "modelCalls"
            let outcome = self.authorize(
                parent: node, unit: unit, tool: action.toolName, action: action)
            if outcome != "allowed" {
                throw Contract04Delegation.rejectError(outcome, unit)
            }
            return Decision(allowed: true)
        }
        options.interruptOn = interruptOn
        options.onInterruptDecision = onInterruptDecision
        return try CandidateRunner(options).run(session, prompt)
    }
}

private final class Contract04BudgetModel: Model {
    let manager: Contract04Delegation
    let parent: Contract04Parent
    let inner: Model

    init(manager: Contract04Delegation, parent: Contract04Parent, inner: Model) {
        self.manager = manager
        self.parent = parent
        self.inner = inner
    }

    func generate(_ request: Request) throws -> Response {
        let outcome = manager.call(parent, unit: "modelCalls")
        if outcome != "dispatched" {
            throw Contract04Delegation.rejectError(outcome, "modelCalls")
        }
        return try inner.generate(request)
    }
}

private final class Contract04BudgetTool: Tool, SpecProvider {
    let manager: Contract04Delegation
    let parent: Contract04Parent
    let inner: Tool
    let sessionID: String
    public let name: String
    public let description: String

    init(manager: Contract04Delegation, parent: Contract04Parent,
         inner: Tool, sessionID: String) {
        self.manager = manager
        self.parent = parent
        self.inner = inner
        self.sessionID = sessionID
        self.name = inner.name
        self.description = inner.description
    }

    var spec: ToolSpec {
        if let provider = inner as? SpecProvider {
            return provider.spec
        }
        return ToolSpec(name: name, description: description)
    }

    func invoke(_ arguments: [String: Any]) throws -> Any {
        let snapshot = Contract04Json.deepCopyDictionary(arguments)
        let outcome = manager.call(
            parent, unit: "toolCalls", tool: name,
            action: Action(kind: "tool.invoke", sessionID: sessionID,
                           toolName: name, arguments: snapshot))
        if outcome != "dispatched" {
            throw Contract04Delegation.rejectError(outcome, "toolCalls")
        }
        return try inner.invoke(snapshot)
    }
}
