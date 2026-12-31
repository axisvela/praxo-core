import Foundation

public enum LifecycleKind: String {
    case run = "run"
    case policy = "policy"
    case modelAction = "modelAction"
    case modelAttempt = "modelAttempt"
    case toolAction = "toolAction"
    case toolAttempt = "toolAttempt"
}

public enum LifecyclePhase: String {
    case start = "start"
    case end = "end"
}

public enum LifecycleOutcome: String {
    case completed = "completed"
    case policyDenied = "policy-denied"
    case failed = "failed"
    case cancelled = "cancelled"
    case timeout = "timeout"
    case unknown = "unknown"
}

public struct LifecycleError: Equatable {
    public var code: String
    public var category: String
    public var operation: String

    public init(code: String, category: String, operation: String) {
        self.code = code
        self.category = category
        self.operation = operation
    }
}

public struct LifecycleEvent {
    public var kind: LifecycleKind
    public var phase: LifecyclePhase
    public var runID: String
    public var rootRunID: String
    public var parentRunID: String
    public var actionID: String
    public var attemptID: String
    public var sessionID: String
    public var at: Date
    public var outcome: LifecycleOutcome?
    public var error: LifecycleError?

    public init(
        kind: LifecycleKind,
        phase: LifecyclePhase,
        runID: String = "",
        rootRunID: String = "",
        parentRunID: String = "",
        actionID: String = "",
        attemptID: String = "",
        sessionID: String = "",
        at: Date = Date(),
        outcome: LifecycleOutcome? = nil,
        error: LifecycleError? = nil
    ) {
        self.kind = kind
        self.phase = phase
        self.runID = runID
        self.rootRunID = rootRunID
        self.parentRunID = parentRunID
        self.actionID = actionID
        self.attemptID = attemptID
        self.sessionID = sessionID
        self.at = at
        self.outcome = outcome
        self.error = error
    }
}

public protocol LifecycleObserver {
    func observeLifecycle(_ event: LifecycleEvent)
}

public final class LifecycleObserverFunc: LifecycleObserver {
    private let handler: (LifecycleEvent) -> Void

    public init(_ handler: @escaping (LifecycleEvent) -> Void) {
        self.handler = handler
    }

    public func observeLifecycle(_ event: LifecycleEvent) {
        handler(event)
    }
}

public enum LifecycleProfile {
    public static let lifecycleV1 = "lifecycle-v1"
    public static let legacyEventProjection = "legacy-event-projection"
    public static let observationModes = [legacyEventProjection, lifecycleV1]
    public static let spanNames: [String: String] = [
        "run": "agent.run",
        "policy": "policy.evaluate",
        "modelAction": "model.generate",
        "modelAttempt": "model.attempt",
        "toolAction": "tool.invoke",
        "toolAttempt": "tool.attempt",
    ]
    public static let metrics = [
        "praxo.execution.runs",
        "praxo.execution.run.duration",
        "praxo.execution.attempts",
    ]
    public static let privacyExcluded = [
        "scopeRef", "tenantId", "grant", "approvalToken", "prompt",
        "arguments", "output", "result", "credentials", "providerBody",
        "errorMessage",
    ]
}

public struct TraceContext: Equatable {
    public var traceID: String
    public var spanID: String
    public var flags: String
    public var tracestate: String

    public init(traceID: String, spanID: String, flags: String = "01",
                tracestate: String = "") {
        self.traceID = traceID
        self.spanID = spanID
        self.flags = flags
        self.tracestate = tracestate
    }

    public init(traceId: String, spanId: String, flags: String = "01",
                tracestate: String = "") {
        self.init(traceID: traceId, spanID: spanId, flags: flags,
                  tracestate: tracestate)
    }

    public var traceId: String { traceID }
    public var spanId: String { spanID }
    public var sampled: Bool {
        (Int(flags, radix: 16) ?? 0) & 1 == 1
    }
}

private final class TraceContextStorage {
    var current: TraceContext?
}

private let lifecycleTraceThreadKey = "com.axisvela.praxo.lifecycle.trace"

private func traceContextStorage() -> TraceContextStorage {
    let dictionary = Thread.current.threadDictionary
    if let existing = dictionary[lifecycleTraceThreadKey] as? TraceContextStorage {
        return existing
    }
    let created = TraceContextStorage()
    dictionary[lifecycleTraceThreadKey] = created
    return created
}

public func currentTraceContext() -> TraceContext? {
    traceContextStorage().current
}

public func withTraceContext<T>(_ context: TraceContext?,
                                _ body: () throws -> T) rethrows -> T {
    let storage = traceContextStorage()
    let previous = storage.current
    storage.current = context
    defer { storage.current = previous }
    return try body()
}

final class LifecycleToolActions {
    private let observer: LifecycleObserver?
    private var pending: [String] = []

    init(_ observer: LifecycleObserver?) {
        self.observer = observer
    }

    func start(_ actionID: String) {
        guard observer != nil else { return }
        pending.append(actionID)
        LifecycleRuntime.withActionID(actionID) {
            LifecycleRuntime.observe(observer, kind: .toolAction, phase: .start)
        }
    }

    func end(_ actionID: String, error: Error? = nil) {
        guard let index = pending.firstIndex(of: actionID) else { return }
        pending.remove(at: index)
        LifecycleRuntime.withActionID(actionID) {
            LifecycleRuntime.observe(observer, kind: .toolAction, phase: .end, error: error)
        }
    }

    func closeAll(error: Error?) {
        for actionID in pending {
            end(actionID, error: error)
        }
    }
}

final class LifecycleScopeState {
    let runID: String
    let rootRunID: String
    let parentRunID: String
    let sessionID: String
    var attemptSequence = 0

    init(runID: String, rootRunID: String, parentRunID: String,
         sessionID: String) {
        self.runID = runID
        self.rootRunID = rootRunID
        self.parentRunID = parentRunID
        self.sessionID = sessionID
    }
}

final class LifecycleRuntimeState {
    var scopes: [LifecycleScopeState] = []
    var actionIDs: [String] = []
    var attemptIDs: [String] = []
}

private let lifecycleRuntimeThreadKey = "com.axisvela.praxo.lifecycle.runtime"

func lifecycleRuntimeState() -> LifecycleRuntimeState {
    let dictionary = Thread.current.threadDictionary
    if let existing = dictionary[lifecycleRuntimeThreadKey] as? LifecycleRuntimeState {
        return existing
    }
    let created = LifecycleRuntimeState()
    dictionary[lifecycleRuntimeThreadKey] = created
    return created
}

enum LifecycleRuntime {
    static func operation(_ kind: LifecycleKind) -> String {
        switch kind {
        case .policy: return "policy.authorize"
        case .modelAction, .modelAttempt: return "model.generate"
        case .toolAction, .toolAttempt: return "tool.invoke"
        case .run: return "run.execute"
        }
    }

    static func errorCode(_ error: Error) -> String {
        if let failure = error as? ExecutionFailure { return failure.code }
        if let execution = error as? ExecutionError { return execution.code ?? "" }
        if let praxo = error as? PraxoError { return praxo.code }
        return ""
    }

    static func outcome(_ error: Error) -> LifecycleOutcome {
        let code = errorCode(error)
        switch code {
        case "AGENT_POLICY_DENIED", "AGENT_APPROVAL_DENIED":
            return .policyDenied
        case "AGENT_CANCELLED":
            return .cancelled
        case "AGENT_DEADLINE_EXCEEDED":
            return .timeout
        default:
            if error is CancellationError { return .cancelled }
            return .failed
        }
    }

    static func errorClass(_ error: Error, operation: String) -> LifecycleError {
        if let execution = error as? ExecutionError {
            return errorClass(execution.primary, operation: operation)
        }
        if errorCode(error) == "AGENT_APPROVAL_DENIED" {
            return LifecycleError(code: "AGENT_APPROVAL_DENIED",
                                  category: "governance",
                                  operation: "approval.decide")
        }
        let failure = ExecutionErrorClassifier.classify(error, operation: operation)
        return LifecycleError(code: failure.code, category: failure.category,
                              operation: failure.operation)
    }

    static func observe(_ observer: LifecycleObserver?,
                        kind: LifecycleKind, phase: LifecyclePhase,
                        error: Error? = nil) {
        guard let observer = observer else { return }
        let state = lifecycleRuntimeState()
        let scope = state.scopes.last
        var event = LifecycleEvent(
            kind: kind, phase: phase,
            runID: scope?.runID ?? "",
            rootRunID: scope?.rootRunID ?? "",
            parentRunID: scope?.parentRunID ?? "",
            actionID: state.actionIDs.last ?? "",
            attemptID: state.attemptIDs.last ?? "",
            sessionID: scope?.sessionID ?? "",
            at: Date()
        )
        if let error = error {
            event.outcome = outcome(error)
            event.error = errorClass(error, operation: operation(kind))
        } else if phase == .end {
            event.outcome = .completed
        }
        observer.observeLifecycle(event)
    }

    static func enterRun(runID: String, rootRunID: String,
                         parentRunID: String, sessionID: String) {
        let state = lifecycleRuntimeState()
        state.scopes.append(LifecycleScopeState(
            runID: runID, rootRunID: rootRunID,
            parentRunID: parentRunID, sessionID: sessionID))
        state.actionIDs.append("")
        state.attemptIDs.append("")
    }

    static func leaveRun() {
        let state = lifecycleRuntimeState()
        if !state.scopes.isEmpty { state.scopes.removeLast() }
        if !state.actionIDs.isEmpty { state.actionIDs.removeLast() }
        if !state.attemptIDs.isEmpty { state.attemptIDs.removeLast() }
    }

    static func withActionID<T>(_ actionID: String,
                                _ body: () throws -> T) rethrows -> T {
        let state = lifecycleRuntimeState()
        state.actionIDs.append(actionID)
        state.attemptIDs.append("")
        defer {
            state.actionIDs.removeLast()
            state.attemptIDs.removeLast()
        }
        return try body()
    }

    static func withAttempt<T>(_ observer: LifecycleObserver?,
                               kind: LifecycleKind, attemptKind: String,
                               _ body: () throws -> T) rethrows -> T {
        guard let observer = observer else { return try body() }
        let state = lifecycleRuntimeState()
        let scope = state.scopes.last
        let actionID = state.actionIDs.last ?? ""
        let currentAttempt = state.attemptIDs.last ?? ""
        var attemptID = currentAttempt
        if let scope = scope, !actionID.isEmpty {
            scope.attemptSequence += 1
            attemptID = "\(actionID):\(attemptKind):\(scope.attemptSequence)"
        }
        state.attemptIDs.append(attemptID)
        defer { state.attemptIDs.removeLast() }
        observe(observer, kind: kind, phase: .start)
        do {
            let value = try body()
            observe(observer, kind: kind, phase: .end)
            return value
        } catch {
            observe(observer, kind: kind, phase: .end, error: error)
            throw error
        }
    }

    static func withAction<T>(_ observer: LifecycleObserver?,
                              kind: LifecycleKind, actionID: String,
                              _ body: () throws -> T) rethrows -> T {
        guard let observer = observer else { return try body() }
        let state = lifecycleRuntimeState()
        state.actionIDs.append(actionID)
        state.attemptIDs.append("")
        defer {
            state.actionIDs.removeLast()
            state.attemptIDs.removeLast()
        }
        observe(observer, kind: kind, phase: .start)
        do {
            let value = try body()
            observe(observer, kind: kind, phase: .end)
            return value
        } catch {
            observe(observer, kind: kind, phase: .end, error: error)
            throw error
        }
    }
}
