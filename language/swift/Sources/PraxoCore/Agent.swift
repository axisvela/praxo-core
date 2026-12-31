import Foundation

public protocol Model {
    func generate(_ request: Request) throws -> Response
}

public protocol StreamingModel: Model {
    func generateStream(_ request: Request, onDelta: (String) -> Void) throws -> Response
}

public protocol Tool {
    var name: String { get }
    var description: String { get }
    func invoke(_ arguments: [String: Any]) throws -> Any
}

public protocol SpecProvider {
    var spec: ToolSpec { get }
}

extension Tool {
    var registrySpec: ToolSpec {
        if let provider = self as? SpecProvider {
            return provider.spec
        }
        return ToolSpec(name: name, description: description)
    }
}

public final class FuncTool: Tool, SpecProvider {
    public let name: String
    public let description: String
    public let spec: ToolSpec
    private let function: ([String: Any]) throws -> Any

    public init(_ name: String, _ description: String, _ function: @escaping ([String: Any]) throws -> Any) {
        self.name = name
        self.description = description
        self.spec = ToolSpec(name: name, description: description)
        self.function = function
    }

    public init(spec: ToolSpec, _ function: @escaping ([String: Any]) throws -> Any) {
        self.name = spec.name
        self.description = spec.description
        self.spec = spec
        self.function = function
    }

    public func invoke(_ arguments: [String: Any]) throws -> Any {
        try function(arguments)
    }
}

public final class ToolRegistry {
    private var tools: [String: Tool] = [:]

    public init() {}

    public func register(_ tool: Tool) { tools[tool.name] = tool }

    public func get(_ name: String) throws -> Tool {
        guard let tool = tools[name] else {
            throw PraxoError("TOOL_NOT_FOUND", "tool not found: \(name)")
        }
        return tool
    }

    public func specs() -> [ToolSpec] {
        tools.values.map(\.registrySpec)
            .sorted { $0.name < $1.name }
    }

    func snapshot() -> [String: Tool] { tools }
}

public final class StaticModel: Model {
    private let content: String
    public init(_ content: String) { self.content = content }
    public func generate(_ request: Request) throws -> Response {
        Response(message: Message.assistant(content))
    }
}

public protocol PolicyHook {
    func authorize(_ action: Action) -> Decision
}

public final class AgentOptions {
    public var model: Model
    public var tools: ToolRegistry?
    public var events: EventSink?
    public var policy: PolicyHook?
    public var systemPrompt: String
    public var context: ContextBudget?
    public var maxSteps: Int
    public var maxTokens: Int
    public var allowedTools: [String] = []
    public var middleware: [ToolMiddleware] = []
    public var interruptOn: [String] = []
    public var onInterruptDecision: InterruptHandler?
    public var onInterrupt: InterruptApproval?
    public var onDelta: ((String) -> Void)?
    public var onStream: ((StreamPart) throws -> Void)?
    public var requirePolicy: Bool = false
    public var requireToolScope: Bool = false
    public var deadline: TimeInterval?
    public var outcomeLedger: OutcomeLedger?
    public var lifecycle: LifecycleObserver?

    public init(_ model: Model) {
        self.model = model
        self.systemPrompt = ""
        self.maxSteps = 8
        self.maxTokens = 0
    }
}

private func validateAgentOptions(_ options: AgentOptions) throws {
    if options.requirePolicy && options.policy == nil {
        throw PraxoError("AGENT_INVALID_OPTIONS", "agent: require policy: policy is required")
    }
    if options.requireToolScope && options.allowedTools.isEmpty {
        throw PraxoError("AGENT_INVALID_OPTIONS", "agent: require tool scope: allowedTools must not be empty")
    }
}

public final class Agent {
    private let options: AgentOptions

    public init(_ options: AgentOptions) throws { try validateAgentOptions(options); self.options = options }

    public func run(_ session: Session, _ prompt: String) throws -> RunResult {
        if let deadline = options.deadline, deadline <= 0 {
            throw PraxoError.deadlineExceeded("agent: execution deadline exceeded")
        }
        let scope = options.deadline.map { ExecutionDeadline.enter($0) }
        defer { scope?.close() }
        let maxSteps = options.maxSteps > 0 ? options.maxSteps : 8
        let runID = "run-\(UUID().uuidString)"
        let correlationScope = ExecutionCorrelation.enter(runID, session.id)
        defer { correlationScope.close() }
        let correlation = ExecutionCorrelation.current
        let lifecycleObserver = options.lifecycle
        LifecycleRuntime.enterRun(
            runID: runID,
            rootRunID: correlation?.rootRunID ?? runID,
            parentRunID: correlation?.parentRunID ?? "",
            sessionID: correlation?.sessionID ?? session.id
        )
        defer { LifecycleRuntime.leaveRun() }
        var messages = session.messages
        if !options.systemPrompt.isEmpty {
            messages.insert(Message.text(Roles.system, options.systemPrompt), at: 0)
        }
        messages.append(Message.text(Roles.user, prompt))
        var usage = Usage()
        var outcomeRecorded = false
        do {
            LifecycleRuntime.observe(lifecycleObserver, kind: .run, phase: .start)
            try checkBoundary()
            try emitStream(runID, session.id, "values", 0,
                           ["prompt": prompt, "messages": messages.count])
            emit("run.started", session.id, runID)
            for step in 1...maxSteps {
                try checkBoundary()
                let modelActionID = "\(runID):model:\(step)"
                let response: Response = try LifecycleRuntime.withAction(
                    lifecycleObserver, kind: .modelAction, actionID: modelActionID
                ) {
                    try authorize(Action(kind: "model.generate", sessionID: session.id),
                                  actionID: modelActionID)
                    if let budget = options.context {
                        let (compacted, ok) = budget.compact(messages)
                        if !ok { throw PraxoError("AGENT_CONTEXT_BUDGET", "context budget") }
                        messages = compacted
                    }
                    let specs = (options.tools?.specs() ?? []).filter {
                        options.allowedTools.isEmpty || options.allowedTools.contains($0.name)
                    }
                    let request = Request(messages: messages, tools: specs)
                    do {
                        return try LifecycleRuntime.withAttempt(
                            lifecycleObserver, kind: .modelAttempt, attemptKind: "model"
                        ) {
                            try checkBoundary()
                            if let onDelta = options.onDelta {
                                guard let streaming = options.model as? StreamingModel else {
                                    throw PraxoError("AGENT_STREAM", "agent: model does not support streaming")
                                }
                                return try streaming.generateStream(request, onDelta: onDelta)
                            }
                            return try options.model.generate(request)
                        }
                    } catch {
                        try mapBoundaryFailure(error)
                        throw error
                    }
                }
                try checkBoundary()
                try emitStream(runID, session.id, "messages", step, response.message)
                usage = usage.plus(response.usage)
                if options.maxTokens > 0 && usage.inputTokens + usage.outputTokens > options.maxTokens {
                    throw PraxoError("AGENT_MAX_TOKENS", "token budget")
                }
                messages.append(response.message)
                if response.message.toolCalls.isEmpty {
                    let result = RunResult(
                        runID: runID,
                        output: response.message.content ?? "",
                        steps: step,
                        usage: usage
                    )
                    try emitStream(runID, session.id, "checkpoint", result.steps, result)
                    try checkBoundary()
                    emit("run.completed", session.id, runID)
                    outcomeRecorded = true
                    do {
                        try recordOutcome(runID, session.id, .succeeded, "OK")
                    } catch {
                    }
                    LifecycleRuntime.observe(lifecycleObserver, kind: .run, phase: .end)
                    return result
                }
                for (toolIndex, call) in response.message.toolCalls.enumerated() {
                    try checkBoundary()
                    let (message, name): (Message, String)
                    do {
                        (message, name) = try invokeTool(call, runID, session.id, step, toolIndex)
                    } catch {
                        try mapBoundaryFailure(error)
                        throw error
                    }
                    try checkBoundary()
                    messages.append(message)
                    try emitStream(runID, session.id, "updates", step,
                                   ["messages": messages.count, "tool": name])
                }
            }
            throw PraxoError("AGENT_MAX_STEPS", "maximum steps")
        } catch {
            var finalError: Error = error
            if ExecutionDeadline.expired {
                let code = (finalError as? PraxoError)?.code
                if code == "AGENT_CANCELLED" || finalError is CancellationError {
                    finalError = PraxoError.deadlineExceeded("agent: execution deadline exceeded")
                        .attachSecondary(finalError)
                }
            }
            let praxo = finalError as? PraxoError
            emit("run.failed", session.id, runID, ["error": praxo?.message ?? "\(finalError)"])
            if !outcomeRecorded {
                outcomeRecorded = true
                let classified = ExecutionErrorClassifier.classify(finalError, operation: "run.execute")
                let cancelled = classified.code == "AGENT_CANCELLED"
                let state: ExecutionState = cancelled ? .cancelled : .failed
                let reason = cancelled ? "AGENT_CANCELLED" : classified.code
                do {
                    try recordOutcome(runID, session.id, state, reason)
                } catch {
                    finalError = attachSecondary(finalError, error)
                }
            }
            LifecycleRuntime.observe(lifecycleObserver, kind: .run, phase: .end,
                                     error: finalError)
            throw finalError
        }
    }

    private func recordOutcome(_ runID: String, _ sessionID: String,
                               _ state: ExecutionState, _ reason: String) throws {
        guard let ledger = options.outcomeLedger else { return }
        let record = OutcomeRecord(
            runID: runID,
            sessionID: sessionID,
            state: state,
            reason: reason,
            effectCertainty: .unknown,
            retryAuthorized: false
        )
        try ledger.recordOutcome(record)
    }

    private func checkBoundary() throws {
        if ExecutionDeadline.expired {
            throw PraxoError.deadlineExceeded("agent: execution deadline exceeded")
        }
        if currentTaskIsCancelled() {
            throw PraxoError("AGENT_CANCELLED", "agent: run cancelled")
        }
    }

    private func mapBoundaryFailure(_ error: Error) throws {
        if ExecutionDeadline.expired {
            throw PraxoError.deadlineExceeded("agent: execution deadline exceeded")
                .attachSecondary(error)
        }
        if error is CancellationError || currentTaskIsCancelled() {
            throw PraxoError("AGENT_CANCELLED", "agent: run cancelled")
                .attachSecondary(error)
        }
    }

    private func invokeTool(_ call: ToolCall, _ runID: String, _ sessionID: String,
                            _ step: Int, _ toolIndex: Int) throws -> (Message, String) {
        try LifecycleRuntime.withAction(
            options.lifecycle, kind: .toolAction,
            actionID: "\(runID):tool:\(step):\(toolIndex)"
        ) {
            try invokeToolBody(call, runID, sessionID, step, toolIndex)
        }
    }

    private func invokeToolBody(_ call: ToolCall, _ runID: String, _ sessionID: String,
                                _ step: Int, _ toolIndex: Int) throws -> (Message, String) {
        let actionID = "\(runID):tool:\(step):\(toolIndex)"
        let lifecycleObserver = options.lifecycle
        let originalName = call.name
        let originalArguments = call.arguments
        if !toolAllowed(originalName) {
            throw PraxoError("AGENT_TOOL_NOT_ALLOWED", "agent: tool \(originalName) is not allowed")
        }
        try authorize(Action(kind: "tool.invoke", sessionID: sessionID,
                             toolName: originalName, arguments: originalArguments),
                      actionID: actionID)
        guard let tools = options.tools else {
            throw PraxoError("TOOL_NOT_FOUND", "tool is not registered")
        }
        var active = call
        for middleware in options.middleware {
            if let beforeTool = middleware.beforeTool {
                active = try beforeTool(runID, sessionID, active)
            }
        }
        if !toolAllowed(active.name) {
            throw PraxoError("AGENT_TOOL_NOT_ALLOWED", "agent: tool \(active.name) is not allowed")
        }
        if let response = try applyInterrupt(&active, runID, sessionID) {
            return (Message.tool(try Json.stringify(response), toolID: active.id), active.name)
        }
        if !toolAllowed(active.name) {
            throw PraxoError("AGENT_TOOL_NOT_ALLOWED", "agent: tool \(active.name) is not allowed")
        }
        if active.name != originalName || !Json.equals(originalArguments, active.arguments) {
            try authorize(Action(kind: "tool.invoke", sessionID: sessionID,
                                 toolName: active.name, arguments: active.arguments),
                          actionID: actionID)
        }
        let tool = try tools.get(active.name)
        emit("tool.call", sessionID, runID, ["name": active.name, "arguments": active.arguments])
        try emitStream(runID, sessionID, "tasks", step,
                       ["status": "start", "name": active.name, "arguments": active.arguments])
        let value: Any
        do {
            value = try LifecycleRuntime.withAttempt(
                lifecycleObserver, kind: .toolAttempt, attemptKind: "tool"
            ) {
                try tool.invoke(active.arguments)
            }
        } catch {
            try emitStream(runID, sessionID, "tasks", step, [
                "status": "end",
                "name": active.name,
                "result": NSNull(),
                "error": "\(error)",
            ])
            throw error
        }
        try emitStream(runID, sessionID, "tasks", step,
                       ["status": "end", "name": active.name, "result": value])
        return (Message.tool(try Json.stringify(value), toolID: active.id), active.name)
    }

    private func emitStream(_ runID: String, _ sessionID: String, _ kind: String,
                            _ step: Int, _ data: Any? = nil) throws {
        guard let onStream = options.onStream else { return }
        let part = StreamPart(
            runID: runID,
            sessionID: sessionID,
            kind: kind,
            step: step,
            data: data,
            at: streamNow()
        )
        try onStream(part)
    }

    private func applyInterrupt(_ call: inout ToolCall, _ runID: String, _ sessionID: String) throws -> Any? {
        if !options.interruptOn.contains(call.name) {
            return nil
        }
        guard options.onInterruptDecision != nil || options.onInterrupt != nil else {
            throw PraxoError("AGENT_INTERRUPT_UNHANDLED",
                             "agent: approval handler not configured: \(call.name)")
        }
        emit("tool.interrupt", sessionID, runID, ["name": call.name, "arguments": call.arguments])
        let interrupt = Interrupt(runID: runID, sessionID: sessionID, call: call)
        if let handler = options.onInterruptDecision {
            let decision = try handler(interrupt)
            switch decision.action {
            case INTERRUPT_APPROVE:
                return nil
            case INTERRUPT_EDIT:
                guard let arguments = decision.arguments else {
                    throw PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                                     "agent: edit requires arguments")
                }
                call.arguments = arguments
                return nil
            case INTERRUPT_REJECT:
                throw PraxoError(
                    "AGENT_APPROVAL_DENIED",
                    "agent: tool call denied by approval: \(call.name): \(decision.reason ?? "")"
                )
            case INTERRUPT_RESPOND:
                return decision.response ?? ""
            default:
                throw PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                                 "agent: invalid interrupt decision: \(decision.action)")
            }
        }
        if let approval = options.onInterrupt {
            let approved = try approval(interrupt)
            if !approved {
                throw PraxoError("AGENT_APPROVAL_DENIED",
                                 "agent: tool call denied by approval: \(call.name)")
            }
            return nil
        }
        throw PraxoError("AGENT_INTERRUPT_UNHANDLED",
                         "agent: approval handler not configured: \(call.name)")
    }

    private func toolAllowed(_ name: String) -> Bool {
        options.allowedTools.isEmpty || options.allowedTools.contains(name)
    }

    private func authorize(_ action: Action, actionID: String? = nil) throws {
        guard let policy = options.policy else { return }
        let run: () throws -> Void = {
            let decision = policy.authorize(action)
            if !decision.allowed {
                throw PraxoError("AGENT_POLICY_DENIED",
                                 "agent: \(action.kind) denied: \(decision.reason)")
            }
        }
        guard let observer = options.lifecycle else {
            try run()
            return
        }
        if let actionID = actionID {
            try LifecycleRuntime.withActionID(actionID) {
                try LifecycleRuntime.withAttempt(
                    observer, kind: .policy, attemptKind: "policy", run)
            }
        } else {
            try LifecycleRuntime.withAttempt(
                observer, kind: .policy, attemptKind: "policy", run)
        }
    }

    private func emit(_ type: String, _ sessionID: String, _ runID: String, _ data: [String: Any]? = nil) {
        options.events?.emit(Event(type: type, sessionID: sessionID, runID: runID, data: data))
    }
}
