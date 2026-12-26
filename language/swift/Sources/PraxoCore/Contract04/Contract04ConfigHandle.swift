import Foundation

import Foundation

public final class Contract04AssemblyReport {
    public let revision: String
    public internal(set) var extensions: [String] = []
    public internal(set) var skippedExtensions: [String] = []
    public internal(set) var mcpServers: [String] = []
    public internal(set) var skippedMcpServers: [String] = []
    private let lifetime: Contract04ResourceLifetime

    init(revision: String, lifetime: Contract04ResourceLifetime) {
        self.revision = revision
        self.lifetime = lifetime
    }

    public func release() -> [Contract04Diagnostic] {
        lifetime.release()
    }

    public func close() -> [Contract04Diagnostic] {
        release()
    }
}

public final class Contract04AssemblyHandle {
    public let runner: CandidateRunner
    public let report: Contract04AssemblyReport
    public let revision: String
    public let definitionDigest: String
    public let mcpResources: [String: Any]
    private let options: CandidateOptions
    private let lock = NSLock()
    private var closed = false
    private var closeResult: [Contract04Diagnostic]?

    init(runner: CandidateRunner, options: CandidateOptions,
         report: Contract04AssemblyReport, revision: String,
         definitionDigest: String, mcpResources: [String: Any]) {
        self.runner = runner
        self.options = options
        self.report = report
        self.revision = revision
        self.definitionDigest = definitionDigest
        self.mcpResources = mcpResources
    }

    public var agent: CandidateRunner { runner }
    public var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    public var interruptOn: [String] {
        get { options.interruptOn }
        set { options.interruptOn = newValue }
    }

    public var onInterruptDecision: InterruptHandler? {
        get { options.onInterruptDecision }
        set { options.onInterruptDecision = newValue }
    }

    public var onInterrupt: InterruptApproval? {
        get { options.onInterrupt }
        set { options.onInterrupt = newValue }
    }

    public func run(_ session: Session, _ prompt: String) throws -> RunResult {
        if isClosed {
            throw PraxoError("AGENT_INVALID_OPTIONS",
                             "contract04 assembly handle is closed")
        }
        return try runner.run(session, prompt)
    }

    public func close() -> [Contract04Diagnostic] {
        lock.lock()
        if let cached = closeResult {
            let out = cached.map { $0.copy() }
            lock.unlock()
            return out
        }
        closed = true
        lock.unlock()
        let diagnostics = report.release()
        lock.lock()
        if let cached = closeResult {
            let out = cached.map { $0.copy() }
            lock.unlock()
            return out
        }
        closeResult = diagnostics
        let out = diagnostics.map { $0.copy() }
        lock.unlock()
        return out
    }

    public func release() -> [Contract04Diagnostic] { close() }
    public func dispose() -> [Contract04Diagnostic] { close() }
}
