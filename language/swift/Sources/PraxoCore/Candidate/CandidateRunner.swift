import Foundation

public final class CandidateRunner {
    private let source: CandidateOptions
    private let assemblyScope: [String]?
    private let assemblyTools: [String: Tool]?

    public init(_ options: CandidateOptions) {
        self.source = options
        self.assemblyTools = options.tools?.snapshot()
        if options.allowAllTools && options.allowedTools == nil {
            self.assemblyScope = Self.registryNames(options.tools)
        } else {
            self.assemblyScope = nil
        }
    }

    public func run(_ session: Session, _ prompt: String) throws -> RunResult {
        try ExecutionErrorClassifier.call("run.execute") {
            if let deadline = self.source.deadline, deadline <= 0 {
                throw PraxoError.deadlineExceeded("candidate: execution deadline exceeded")
            }
            let config = try ExecutionErrorClassifier.call("run.validate") { try snapshot() }
            if let deadline = config.deadline {
                let scope = ExecutionDeadline.enter(deadline)
                defer { scope.close() }
                return try execute(config, session, prompt)
            }
            return try execute(config, session, prompt)
        }
    }

    private struct EffectiveConfig {
        let model: Model
        let policy: PolicyHook?
        let policyHandler: ((Action) throws -> Decision)?
        let events: EventSink?
        let eventEmitter: ((Event) throws -> Void)?
        let tools: [String: Tool]?
        let specs: [ToolSpec]
        let systemPrompt: String
        let context: ContextBudget?
        let maxSteps: Int
        let maxTokens: Int
        let allowedTools: [String]
        let middleware: [ToolMiddleware]
        let modelMiddleware: [ModelMiddleware]
        let onToolResult: ((ToolCall, Any?, Error?) throws -> Void)?
        let cancellation: (() -> Bool)?
        let maxParallelTools: Int
        let interruptOn: [String]
        let onInterruptDecision: InterruptHandler?
        let onInterrupt: InterruptApproval?
        let onDelta: ((String) throws -> Void)?
        let onStream: ((StreamPart) throws -> Void)?
        let deadline: TimeInterval?
        let outcomeLedger: OutcomeLedger?
        let lifecycle: LifecycleObserver?
    }

    private struct PreparedTool {
        let call: ToolCall
        let tool: Tool?
        let respondValue: Any?
        let skip: Bool
        let actionID: String
    }

    private struct ToolOutcome {
        let call: ToolCall
        let message: Message?
        let value: Any?
        let error: Error?
    }

    private static func registryNames(_ registry: ToolRegistry?) -> [String] {
        registry?.specs().map { $0.name } ?? []
    }

    private func snapshot() throws -> EffectiveConfig {
        guard let model = source.model else {
            throw PraxoError("AGENT_MODEL_REQUIRED", "candidate: model required")
        }
        if source.policy == nil && source.policyHandler == nil
            && (!source.allowNoPolicy || source.requirePolicy) {
            throw PraxoError("AGENT_POLICY_REQUIRED", "candidate: policy required")
        }
        if source.allowedTools == nil && (!source.allowAllTools || source.requireToolScope) {
            throw PraxoError("AGENT_TOOL_SCOPE_REQUIRED", "candidate: scope required")
        }
        if source.allowAllTools && source.allowedTools != nil {
            throw PraxoError("AGENT_INVALID_OPTIONS", "candidate: scope conflicts with all-tools opt-out")
        }
        if let names = source.allowedTools, names.contains(where: { $0.isEmpty }) {
            throw PraxoError("AGENT_INVALID_OPTIONS", "candidate: scope names must be nonempty strings")
        }
        let names = source.allowedTools
            ?? (assemblyScope ?? [])
        let toolMap = assemblyTools
        let specs: [ToolSpec]
        if let toolMap = toolMap {
            specs = toolMap.values
                .map { $0.registrySpec }
                .filter { names.contains($0.name) }
                .sorted { $0.name < $1.name }
        } else {
            specs = []
        }
        return EffectiveConfig(
            model: model,
            policy: source.policy,
            policyHandler: source.policyHandler,
            events: source.events,
            eventEmitter: source.eventEmitter,
            tools: toolMap,
            specs: specs,
            systemPrompt: source.systemPrompt,
            context: source.context,
            maxSteps: source.maxSteps,
            maxTokens: source.maxTokens,
            allowedTools: names,
            middleware: source.middleware,
            modelMiddleware: source.modelMiddleware,
            onToolResult: source.onToolResult,
            cancellation: source.cancellation,
            maxParallelTools: source.maxParallelTools,
            interruptOn: source.interruptOn,
            onInterruptDecision: source.onInterruptDecision,
            onInterrupt: source.onInterrupt,
            onDelta: source.onDelta,
            onStream: source.onStream,
            deadline: source.deadline,
            outcomeLedger: source.outcomeLedger,
            lifecycle: source.lifecycle
        )
    }

    private func execute(_ config: EffectiveConfig, _ session: Session, _ prompt: String) throws -> RunResult {
        let maxSteps = config.maxSteps > 0 ? config.maxSteps : 8
        let runID = "run-\(UUID().uuidString)"
        let correlationScope = ExecutionCorrelation.enter(runID, session.id)
        defer { correlationScope.close() }
        let correlation = ExecutionCorrelation.current
        let lifecycleObserver = config.lifecycle
        LifecycleRuntime.enterRun(
            runID: runID,
            rootRunID: correlation?.rootRunID ?? runID,
            parentRunID: correlation?.parentRunID ?? "",
            sessionID: correlation?.sessionID ?? session.id
        )
        defer { LifecycleRuntime.leaveRun() }
        var lifecycleStarted = false
        var messages = session.messages
        if !config.systemPrompt.isEmpty {
            messages.insert(Message.text(Roles.system, config.systemPrompt), at: 0)
        }
        messages.append(Message.text(Roles.user, prompt))
        var usage = Usage()
        var entered: [ToolMiddleware] = []
        var afterRunInvoked = false
        var committed = false
        var outcomeRecorded = false
        do {
            for middleware in config.middleware {
                entered.append(middleware)
                if let before = middleware.beforeRun {
                    try ExecutionErrorClassifier.call("middleware.invoke") {
                        try before(runID, session.id)
                    }
                }
            }
            LifecycleRuntime.observe(lifecycleObserver, kind: .run, phase: .start)
            lifecycleStarted = true
            try emitStream(config, runID, session.id, "values", 0,
                           ["prompt": prompt, "messages": messages.count])
            try emit(config, "run.started", session.id, runID)
            for step in 1...maxSteps {
                try checkCancelled(config)
                let modelActionID = "\(runID):model:\(step)"
                let response: Response = try LifecycleRuntime.withAction(
                    lifecycleObserver, kind: .modelAction, actionID: modelActionID
                ) {
                    try authorize(config, Action(kind: "model.generate", sessionID: session.id),
                                  actionID: modelActionID)
                    if let budget = config.context {
                        let compacted = try ExecutionErrorClassifier.call("context.prepare") {
                            budget.compact(messages)
                        }
                        if !compacted.1 {
                            throw PraxoError("AGENT_CONTEXT_BUDGET", "context budget")
                        }
                        messages = compacted.0
                    }
                    let request = Request(messages: messages, tools: config.specs)
                    try checkCancelled(config)
                    do {
                        return try LifecycleRuntime.withAttempt(
                            lifecycleObserver, kind: .modelAttempt, attemptKind: "model"
                        ) {
                            try generate(config, request)
                        }
                    } catch {
                        try checkBoundaryFailure(error)
                        throw error
                    }
                }
                try checkCancelled(config)
                try emitStream(config, runID, session.id, "messages", step, response.message)
                usage = usage.plus(response.usage)
                if config.maxTokens > 0 && usage.inputTokens + usage.outputTokens > config.maxTokens {
                    throw PraxoError("AGENT_MAX_TOKENS", "token budget")
                }
                if response.message.toolCalls.isEmpty {
                    messages.append(response.message)
                    let result = RunResult(runID: runID, output: response.message.content ?? "",
                                           steps: step, usage: usage)
                    afterRunInvoked = true
                    if let cleanupError = afterRun(config, entered, runID, session.id, result, nil) {
                        throw cleanupError
                    }
                    try checkCancelled(config)
                    try emitStream(config, runID, session.id, "checkpoint", result.steps, result)
                    committed = true
                    try emit(config, "run.completed", session.id, runID)
                    outcomeRecorded = true
                    do {
                        try recordOutcome(config, runID, session.id, .succeeded, "OK")
                    } catch {
                    }
                    LifecycleRuntime.observe(lifecycleObserver, kind: .run, phase: .end)
                    return result
                }
                let batch = try invokeTools(
                    config, response.message.toolCalls, runID, session.id, step, messages.count)
                messages.append(Message(
                    role: response.message.role,
                    content: response.message.content,
                    contentBlocks: response.message.contentBlocks,
                    toolCalls: batch.calls,
                    toolID: response.message.toolID
                ))
                messages.append(contentsOf: batch.messages)
            }
            throw PraxoError("AGENT_MAX_STEPS", "maximum steps")
        } catch {
            var classified = ExecutionErrorClassifier.classify(error, operation: "run.execute")
            if ExecutionDeadline.expired && classified.code == "AGENT_CANCELLED" {
                classified = deadlineFailure(secondary: classified)
            }
            if !afterRunInvoked {
                if let cleanupError = afterRun(config, entered, runID, session.id, nil, classified) {
                    classified = classified.attachSecondary(cleanupError)
                }
            }
            if !committed {
                if classified.code == "AGENT_CANCELLED" {
                    do {
                        try emitStream(config, runID, session.id, "values", 0,
                                       ["status": "cancelled", "reason": "AGENT_CANCELLED"])
                    } catch {
                        classified = classified.attachSecondary(error)
                    }
                }
                do {
                    try emit(config, "run.failed", session.id, runID,
                              ExecutionErrorClassifier.project(classified))
                } catch {
                    classified = classified.attachSecondary(error)
                }
            }
            if !outcomeRecorded {
                outcomeRecorded = true
                let cancelled = classified.code == "AGENT_CANCELLED"
                let state: ExecutionState = cancelled ? .cancelled : .failed
                let reason = cancelled ? "AGENT_CANCELLED" : classified.code
                do {
                    try recordOutcome(config, runID, session.id, state, reason)
                } catch {
                    classified = classified.attachSecondary(error)
                }
            }
            if lifecycleStarted {
                LifecycleRuntime.observe(lifecycleObserver, kind: .run, phase: .end,
                                         error: classified)
            }
            throw classified
        }
    }

    private func recordOutcome(_ config: EffectiveConfig, _ runID: String, _ sessionID: String,
                               _ state: ExecutionState, _ reason: String) throws {
        guard let ledger = config.outcomeLedger else { return }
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

    private func deadlineFailure(secondary: Error? = nil) -> ExecutionFailure {
        let failure = ExecutionErrorClassifier.classify(
            PraxoError.deadlineExceeded("candidate: execution deadline exceeded"),
            operation: "run.execute"
        )
        if let secondary = secondary {
            return failure.attachSecondary(secondary)
        }
        return failure
    }

    private func checkBoundaryFailure(_ error: Error) throws {
        if ExecutionDeadline.expired {
            throw deadlineFailure(secondary: error)
        }
        if error is CancellationError || currentTaskIsCancelled() {
            throw ExecutionErrorClassifier.classify(
                PraxoError("AGENT_CANCELLED", "candidate: run cancelled"),
                operation: "run.execute"
            ).attachSecondary(error)
        }
    }

    private func generate(_ config: EffectiveConfig, _ request: Request) throws -> Response {
        let base: ModelHandler = { req in
            if let onDelta = config.onDelta {
                guard let streaming = config.model as? StreamingModel else {
                    throw ExecutionErrorClassifier.classify(
                        PraxoError("MODEL_OPERATION_UNSUPPORTED", "streaming unsupported"),
                        operation: "model.stream"
                    )
                }
                var deliveryError: Error?
                let wrapped: (String) -> Void = { delta in
                    guard deliveryError == nil else { return }
                    do {
                        try ExecutionErrorClassifier.call("stream.deliver") { try onDelta(delta) }
                    } catch {
                        deliveryError = error
                    }
                }
                var generated: Response?
                var modelError: Error?
                do {
                    generated = try ExecutionErrorClassifier.call("model.stream") {
                        try streaming.generateStream(req, onDelta: wrapped)
                    }
                } catch {
                    modelError = error
                }
                if let deliveryError = deliveryError { throw deliveryError }
                if let modelError = modelError { throw modelError }
                guard let response = generated else {
                    throw ExecutionErrorClassifier.classify(
                        PraxoError("MODEL_RESPONSE", "invalid model response"),
                        operation: "model.stream"
                    )
                }
                return response
            }
            return try ExecutionErrorClassifier.call("model.generate") {
                try config.model.generate(req)
            }
        }
        var handler = base
        for middleware in config.modelMiddleware.reversed() {
            handler = middleware(handler)
        }
        return try ExecutionErrorClassifier.call("middleware.invoke") {
            try handler(request)
        }
    }

    private func invokeTools(_ config: EffectiveConfig, _ calls: [ToolCall],
                             _ runID: String, _ sessionID: String, _ step: Int,
                             _ baseMessageCount: Int) throws -> (calls: [ToolCall], messages: [Message]) {
        let actions = LifecycleToolActions(config.lifecycle)
        var terminalError: Error?
        defer { actions.closeAll(error: terminalError) }
        do {
        try checkCancelled(config)
        var prepared: [PreparedTool] = []
        for (index, call) in calls.enumerated() {
            try checkCancelled(config)
            actions.start("\(runID):tool:\(step):\(index)")
            prepared.append(try prepareTool(
                config, call, runID, sessionID, step, index))
        }
        var outcomes: [ToolOutcome] = []
        for entry in prepared {
            try checkCancelled(config)
            let outcome = executePrepared(entry, config)
            actions.end(entry.actionID, error: outcome.error)
            if let outcomeError = outcome.error {
                if ExecutionDeadline.expired {
                    throw deadlineFailure(secondary: outcomeError)
                }
            } else if ExecutionDeadline.expired {
                throw deadlineFailure()
            }
            outcomes.append(outcome)
        }
        var effectiveCalls: [ToolCall] = []
        var messages: [Message] = []
        var firstError: Error?
        var observationError: Error?
        for outcome in outcomes {
            effectiveCalls.append(outcome.call)
            do {
                try emitStream(config, runID, sessionID, "tasks", step, taskEndData(outcome))
            } catch {
                if let firstError = firstError { throw attachSecondary(firstError, error) }
                throw error
            }
            if let handler = config.onToolResult {
                do {
                    try ExecutionErrorClassifier.call("hook.invoke") {
                        try handler(outcome.call, outcome.value, outcome.error)
                    }
                } catch {
                    if let firstError = firstError { throw attachSecondary(firstError, error) }
                    self.firstError(&observationError, error)
                }
            }
            if let outcomeError = outcome.error {
                self.firstError(&firstError, outcomeError)
                continue
            }
            if firstError != nil { continue }
            if let message = outcome.message {
                messages.append(message)
                do {
                    try emitStream(config, runID, sessionID, "updates", step, [
                        "messages": baseMessageCount + 1 + messages.count,
                        "tool": outcome.call.name,
                    ])
                } catch {
                    if let firstError = firstError { throw attachSecondary(firstError, error) }
                    throw error
                }
            }
        }
        if let firstError = firstError {
            if let observationError = observationError {
                throw attachSecondary(firstError, observationError)
            }
            throw firstError
        }
        if let observationError = observationError { throw observationError }
        try checkCancelled(config)
        return (effectiveCalls, messages)
        } catch {
            terminalError = error
            throw error
        }
    }

    private func firstError(_ current: inout Error?, _ error: Error) {
        if let existing = current {
            current = attachSecondary(existing, error)
        } else {
            current = error
        }
    }

    private func taskEndData(_ outcome: ToolOutcome) -> [String: Any] {
        var data: [String: Any] = [
            "status": "end",
            "name": outcome.call.name,
            "result": outcome.value ?? NSNull(),
        ]
        if let error = outcome.error {
            data["error"] = streamErrorText(error)
        }
        return data
    }

    private func streamErrorText(_ error: Error) -> String {
        if let failure = error as? ExecutionFailure, let cause = failure.cause {
            return "\(cause)"
        }
        if let praxo = error as? PraxoError { return praxo.message }
        return "\(error)"
    }

    private func prepareTool(_ config: EffectiveConfig, _ call: ToolCall,
                             _ runID: String, _ sessionID: String, _ step: Int,
                             _ index: Int) throws -> PreparedTool {
        let actionID = "\(runID):tool:\(step):\(index)"
        let originalName = call.name
        let originalArguments = Contract04Json.deepCopyDictionary(call.arguments)
        if !allowed(config, originalName) {
            throw PraxoError("AGENT_TOOL_NOT_ALLOWED",
                             "candidate: tool \(originalName) is not allowed")
        }
        try authorize(config, Action(kind: "tool.invoke", sessionID: sessionID,
                                     toolName: originalName,
                                     arguments: Contract04Json.deepCopyDictionary(originalArguments)),
                      actionID: actionID)
        var active = ToolCall(id: call.id, name: call.name,
                              arguments: Contract04Json.deepCopyDictionary(call.arguments))
        for middleware in config.middleware {
            if let before = middleware.beforeTool {
                active = try ExecutionErrorClassifier.call("middleware.invoke") {
                    try before(runID, sessionID, active)
                }
            }
        }
        if !allowed(config, active.name) {
            throw PraxoError("AGENT_TOOL_NOT_ALLOWED",
                             "candidate: tool \(active.name) is not allowed")
        }
        let snapshot = ToolCall(id: active.id, name: active.name,
                                arguments: Contract04Json.deepCopyDictionary(active.arguments))
        let interruptResponse = try applyInterrupt(
            config, &active, runID, sessionID, snapshot: snapshot)
        if !allowed(config, active.name) {
            throw PraxoError("AGENT_TOOL_NOT_ALLOWED",
                             "candidate: tool \(active.name) is not allowed")
        }
        let interrupted = config.interruptOn.contains(originalName) ||
            config.interruptOn.contains(active.name)
        if interrupted || active.name != originalName ||
            !Json.equals(originalArguments, active.arguments) {
            try authorize(config, Action(kind: "tool.invoke", sessionID: sessionID,
                                         toolName: active.name,
                                         arguments: Contract04Json.deepCopyDictionary(active.arguments)),
                          actionID: actionID)
        }
        if let response = interruptResponse {
            return PreparedTool(call: active, tool: nil, respondValue: response,
                                skip: true, actionID: actionID)
        }
        guard let tools = config.tools, let tool = tools[active.name] else {
            throw PraxoError("TOOL_NOT_FOUND", "tool is not registered")
        }
        try emit(config, "tool.call", sessionID, runID,
                 ["name": active.name, "arguments": active.arguments])
        try emitStream(config, runID, sessionID, "tasks", step, [
            "status": "start",
            "name": active.name,
            "arguments": active.arguments,
        ])
        return PreparedTool(call: active, tool: tool, respondValue: nil,
                            skip: false, actionID: actionID)
    }

    private func executePrepared(_ prepared: PreparedTool,
                                 _ config: EffectiveConfig) -> ToolOutcome {
        if prepared.skip {
            do {
                let serialized = try ExecutionErrorClassifier.call("tool.result") {
                    try Json.stringify(prepared.respondValue ?? "")
                }
                return ToolOutcome(call: prepared.call,
                                   message: Message.tool(serialized, toolID: prepared.call.id),
                                   value: prepared.respondValue, error: nil)
            } catch {
                return ToolOutcome(call: prepared.call, message: nil,
                                   value: prepared.respondValue, error: error)
            }
        }
        guard let tool = prepared.tool else {
            let failure = ExecutionErrorClassifier.classify(
                PraxoError("TOOL_NOT_FOUND", "tool is not registered"), operation: "tool.resolve")
            return ToolOutcome(call: prepared.call, message: nil, value: nil, error: failure)
        }
        do {
            let value: Any = try LifecycleRuntime.withActionID(prepared.actionID) {
                try LifecycleRuntime.withAttempt(
                    config.lifecycle, kind: .toolAttempt, attemptKind: "tool"
                ) {
                    try ExecutionErrorClassifier.call("tool.invoke") {
                        try tool.invoke(prepared.call.arguments)
                    }
                }
            }
            let serialized = try ExecutionErrorClassifier.call("tool.result") {
                try Json.stringify(value)
            }
            return ToolOutcome(call: prepared.call,
                               message: Message.tool(serialized, toolID: prepared.call.id),
                               value: value, error: nil)
        } catch {
            return ToolOutcome(call: prepared.call, message: nil, value: nil, error: error)
        }
    }

    private func applyInterrupt(_ config: EffectiveConfig, _ call: inout ToolCall,
                                _ runID: String, _ sessionID: String,
                                snapshot: ToolCall) throws -> Any? {
        if !config.interruptOn.contains(call.name) { return nil }
        return try ExecutionErrorClassifier.call("approval.decide") { () throws -> Any? in
            guard config.onInterruptDecision != nil || config.onInterrupt != nil else {
                throw PraxoError("AGENT_INTERRUPT_UNHANDLED",
                                 "candidate: approval handler not configured: \(call.name)")
            }
            let approvedSnapshot = ToolCall(
                id: snapshot.id, name: snapshot.name,
                arguments: Contract04Json.deepCopyDictionary(snapshot.arguments))
            try emit(config, "tool.interrupt", sessionID, runID,
                     ["name": approvedSnapshot.name,
                      "arguments": Contract04Json.deepCopyDictionary(approvedSnapshot.arguments)])
            let interruptCall = ToolCall(
                id: approvedSnapshot.id, name: approvedSnapshot.name,
                arguments: Contract04Json.deepCopyDictionary(approvedSnapshot.arguments))
            let interrupt = Interrupt(runID: runID, sessionID: sessionID, call: interruptCall)
            func ensureUnchanged(_ candidate: ToolCall, _ interruptCall: ToolCall) throws {
                if candidate.id != approvedSnapshot.id ||
                    candidate.name != approvedSnapshot.name ||
                    !Json.equals(candidate.arguments, approvedSnapshot.arguments) ||
                    interruptCall.id != approvedSnapshot.id ||
                    interruptCall.name != approvedSnapshot.name ||
                    !Json.equals(interruptCall.arguments, approvedSnapshot.arguments) {
                    throw PraxoError(
                        "AGENT_APPROVAL_DENIED",
                        "candidate: tool call denied by approval: \(approvedSnapshot.name): arguments changed after approval")
                }
            }
            if let handler = config.onInterruptDecision {
                let decision = try ExecutionErrorClassifier.call("hook.invoke") {
                    try handler(interrupt)
                }
                try ensureUnchanged(call, interrupt.call)
                switch decision.action {
                case INTERRUPT_APPROVE:
                    call = ToolCall(
                        id: approvedSnapshot.id, name: approvedSnapshot.name,
                        arguments: Contract04Json.deepCopyDictionary(approvedSnapshot.arguments))
                    return nil
                case INTERRUPT_EDIT:
                    guard let arguments = decision.arguments else {
                        throw PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                                         "candidate: edit requires arguments")
                    }
                    call.arguments = Contract04Json.deepCopyDictionary(arguments)
                    return nil
                case INTERRUPT_REJECT:
                    throw PraxoError("AGENT_APPROVAL_DENIED",
                                     "candidate: tool call denied by approval: \(approvedSnapshot.name): \(decision.reason ?? "")")
                case INTERRUPT_RESPOND:
                    return decision.response ?? ""
                default:
                    throw PraxoError("AGENT_INTERRUPT_DECISION_INVALID",
                                     "candidate: invalid interrupt decision: \(decision.action)")
                }
            }
            if let approval = config.onInterrupt {
                let approved = try ExecutionErrorClassifier.call("hook.invoke") {
                    try approval(interrupt)
                }
                try ensureUnchanged(call, interrupt.call)
                if !approved {
                    throw PraxoError("AGENT_APPROVAL_DENIED",
                                     "candidate: tool call denied by approval: \(approvedSnapshot.name)")
                }
                call = ToolCall(
                    id: approvedSnapshot.id, name: approvedSnapshot.name,
                    arguments: Contract04Json.deepCopyDictionary(approvedSnapshot.arguments))
                return nil
            }
            throw PraxoError("AGENT_INTERRUPT_UNHANDLED",
                             "candidate: approval handler not configured: \(approvedSnapshot.name)")
        }
    }

    private func afterRun(_ config: EffectiveConfig, _ entered: [ToolMiddleware],
                          _ runID: String, _ sessionID: String,
                          _ result: RunResult?, _ error: Error?) -> Error? {
        var first: Error?
        for middleware in entered {
            guard let after = middleware.afterRun else { continue }
            do {
                try ExecutionErrorClassifier.call("middleware.invoke") {
                    try after(runID, sessionID, result, error)
                }
            } catch {
                if let existing = first {
                    first = attachSecondary(existing, error)
                } else {
                    first = error
                }
            }
        }
        return first
    }

    private func checkCancelled(_ config: EffectiveConfig) throws {
        if ExecutionDeadline.expired {
            throw PraxoError.deadlineExceeded("candidate: execution deadline exceeded")
        }
        if let cancellation = config.cancellation, cancellation() {
            throw ExecutionErrorClassifier.classify(
                PraxoError("AGENT_CANCELLED", "candidate: run cancelled"),
                operation: "run.execute"
            )
        }
        if currentTaskIsCancelled() {
            throw ExecutionErrorClassifier.classify(
                PraxoError("AGENT_CANCELLED", "candidate: run cancelled"),
                operation: "run.execute"
            )
        }
    }

    private func allowed(_ config: EffectiveConfig, _ name: String) -> Bool {
        config.allowedTools.contains(name)
    }

    private func authorize(_ config: EffectiveConfig, _ action: Action,
                           actionID: String? = nil) throws {
        guard config.policy != nil || config.policyHandler != nil else { return }
        let run: () throws -> Void = {
            try ExecutionErrorClassifier.call("policy.authorize") {
                let decision: Decision
                if let handler = config.policyHandler {
                    decision = try handler(action)
                } else {
                    decision = config.policy!.authorize(action)
                }
                if !decision.allowed {
                    throw PraxoError("AGENT_POLICY_DENIED",
                                     "candidate: \(action.kind) denied: \(decision.reason)")
                }
            }
        }
        guard let observer = config.lifecycle else {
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

    private func emit(_ config: EffectiveConfig, _ type: String, _ sessionID: String,
                      _ runID: String, _ data: [String: Any]? = nil) throws {
        let event = Event(type: type, sessionID: sessionID, runID: runID, data: data)
        try ExecutionErrorClassifier.call("sink.emit") {
            if let emitter = config.eventEmitter {
                try emitter(event)
            } else {
                config.events?.emit(event)
            }
        }
    }

    private func emitStream(_ config: EffectiveConfig, _ runID: String, _ sessionID: String,
                            _ kind: String, _ step: Int, _ data: Any? = nil) throws {
        guard let onStream = config.onStream else { return }
        let part = StreamPart(
            runID: runID,
            sessionID: sessionID,
            kind: kind,
            step: step,
            data: data,
            at: streamNow()
        )
        try ExecutionErrorClassifier.call("stream.deliver") {
            try onStream(part)
        }
    }
}
