import Foundation

public final class CandidateOptions {
    public var model: Model?
    public var tools: ToolRegistry?
    public var events: EventSink?
    public var eventEmitter: ((Event) throws -> Void)?
    public var policy: PolicyHook?
    public var policyHandler: ((Action) throws -> Decision)?
    public var systemPrompt: String
    public var context: ContextBudget?
    public var maxSteps: Int
    public var maxTokens: Int
    public var allowedTools: [String]?
    public var middleware: [ToolMiddleware]
    public var modelMiddleware: [ModelMiddleware]
    public var onToolResult: ((_ call: ToolCall, _ value: Any?, _ error: Error?) throws -> Void)?
    public var cancellation: (() -> Bool)?
    public var maxParallelTools: Int
    public var interruptOn: [String]
    public var onInterruptDecision: InterruptHandler?
    public var onInterrupt: InterruptApproval?
    public var onDelta: ((String) throws -> Void)?
    public var onStream: ((StreamPart) throws -> Void)?
    public var requirePolicy: Bool
    public var requireToolScope: Bool
    public var allowNoPolicy: Bool
    public var allowAllTools: Bool
    public var deadline: TimeInterval?
    public var outcomeLedger: OutcomeLedger?
    public var lifecycle: LifecycleObserver?

    public init(_ model: Model? = nil) {
        self.model = model
        self.systemPrompt = ""
        self.maxSteps = 8
        self.maxTokens = 0
        self.allowedTools = nil
        self.middleware = []
        self.modelMiddleware = []
        self.interruptOn = []
        self.maxParallelTools = 1
        self.requirePolicy = false
        self.requireToolScope = false
        self.allowNoPolicy = false
        self.allowAllTools = false
    }

    @discardableResult
    public func allRegisteredTools() -> CandidateOptions {
        allowedTools = tools.map { $0.specs().map { $0.name } } ?? []
        return self
    }
}
