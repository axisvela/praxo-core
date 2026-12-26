import Foundation

public typealias Contract04Policy = (Action) throws -> Decision

public struct Contract04Diagnostic: Equatable, CustomStringConvertible {
    public let stage: String
    public let code: String
    public let path: [String]
    public let message: String

    public init(_ stage: String, _ code: String,
                _ path: [String] = [], _ message: String = "") {
        self.stage = stage
        self.code = code
        self.path = path
        self.message = message
    }

    public var description: String {
        "\(stage)/\(code) \(path.joined(separator: ".")): \(message)"
    }

    public func copy() -> Contract04Diagnostic {
        Contract04Diagnostic(stage, code, path, message)
    }
}


public final class Contract04McpAbsentException: Error, CustomStringConvertible {
    public let message: String

    public init(_ message: String = "MCP binding is absent") {
        self.message = message
    }

    public var description: String { message }
}

public final class Contract04PartialResourceException: Error, CustomStringConvertible {
    public let resource: Any?

    public init(_ resource: Any?) {
        self.resource = resource
    }

    public var description: String {
        "candidate resource preparation failed with partial resource"
    }
}

public final class Contract04McpServerBinding {
    public let id: String
    public let binding: String
    public let capabilities: Set<String>
    public let value: Any?

    public init(_ id: String, _ binding: String,
                capabilities: [String] = [], value: Any? = nil) {
        self.id = id
        self.binding = binding
        self.capabilities = Set(capabilities)
        self.value = value
    }
}

public final class Contract04McpPlan {
    public let binding: Contract04McpServerBinding
    public let open: (() throws -> Any?)?
    public let close: ((Any) throws -> Void)?

    public init(binding: Contract04McpServerBinding,
                open: (() throws -> Any?)? = nil,
                close: ((Any) throws -> Void)? = nil) {
        self.binding = binding
        self.open = open
        self.close = close
    }
}

public struct Contract04ExtensionPlan {
    public let id: String
    public let version: String
    public let digest: String

    public init(_ id: String, version: String = "1.0.0", digest: String = "") {
        self.id = id
        self.version = version
        self.digest = digest
    }
}

public final class Contract04ExtensionInstaller {
    public let plan: ((String, [String: Any]) throws -> Contract04ExtensionPlan?)?
    public let verify: ((Contract04ExtensionPlan) throws -> Bool)?
    public let install: ((Contract04ExtensionPlan) throws -> Any?)?
    public let activate: ((Any) throws -> Void)?
    public let cleanup: ((Any) throws -> Void)?

    public init(
        plan: ((String, [String: Any]) throws -> Contract04ExtensionPlan?)? = nil,
        verify: ((Contract04ExtensionPlan) throws -> Bool)? = nil,
        install: ((Contract04ExtensionPlan) throws -> Any?)? = nil,
        activate: ((Any) throws -> Void)? = nil,
        cleanup: ((Any) throws -> Void)? = nil
    ) {
        self.plan = plan
        self.verify = verify
        self.install = install
        self.activate = activate
        self.cleanup = cleanup
    }

    public var isComplete: Bool {
        plan != nil && verify != nil && install != nil &&
            activate != nil && cleanup != nil
    }
}

public struct Contract04ModelHints {
    public let baseUrl: String?
    public let credentialEnv: String?
    public let timeoutMs: Int?

    public init(baseUrl: String? = nil, credentialEnv: String? = nil,
                timeoutMs: Int? = nil) {
        self.baseUrl = baseUrl
        self.credentialEnv = credentialEnv
        self.timeoutMs = timeoutMs
    }
}

public final class Contract04Bindings {
    public let model: ((String, String, Contract04ModelHints) throws -> Model?)?
    public let tool: ((String, String) throws -> Tool?)?
    public let policy: ((String) throws -> Contract04Policy?)?
    public let supportsCapability: ((String) -> Bool)?
    public let capabilities: Set<String>
    public let mcpPlanner: ((String, String) throws -> Contract04McpPlan?)?
    public let mcpServers: [String: Any]
    public let supportsExtension: ((String) -> Bool)?
    public let extensionInstaller: Contract04ExtensionInstaller?

    public init(
        model: ((String, String, Contract04ModelHints) throws -> Model?)? = nil,
        tool: ((String, String) throws -> Tool?)? = nil,
        policy: ((String) throws -> Contract04Policy?)? = nil,
        supportsCapability: ((String) -> Bool)? = nil,
        capabilities: [String] = [],
        mcpPlanner: ((String, String) throws -> Contract04McpPlan?)? = nil,
        mcpServers: [String: Any] = [:],
        supportsExtension: ((String) -> Bool)? = nil,
        extensionInstaller: Contract04ExtensionInstaller? = nil
    ) {
        self.model = model
        self.tool = tool
        self.policy = policy
        self.supportsCapability = supportsCapability
        self.capabilities = Set(capabilities)
        self.mcpPlanner = mcpPlanner
        self.mcpServers = mcpServers
        self.supportsExtension = supportsExtension
        self.extensionInstaller = extensionInstaller
    }
}

public final class Contract04ConfigException: Error, CustomStringConvertible {
    public let diagnostics: [Contract04Diagnostic]
    public let report: Contract04AssemblyReport?
    public let cleanupDiagnostics: [Contract04Diagnostic]

    public init(_ diagnostics: [Contract04Diagnostic],
                report: Contract04AssemblyReport? = nil,
                cleanupDiagnostics: [Contract04Diagnostic] = []) {
        self.diagnostics = diagnostics.map { $0.copy() }
        self.report = report
        self.cleanupDiagnostics = cleanupDiagnostics.map { $0.copy() }
    }

    public var primaryCode: String {
        diagnostics.first?.code ?? ""
    }

    public var description: String {
        "Contract04ConfigException: " +
            diagnostics.map(\.description).joined(separator: "; ")
    }
}

public final class Contract04ParseResult {
    public let document: [String: Any]?
    public let diagnostics: [Contract04Diagnostic]

    public init(document: [String: Any]? = nil,
                diagnostics: [Contract04Diagnostic]) {
        self.document = document
        self.diagnostics = diagnostics
    }

    public var isValid: Bool { diagnostics.isEmpty }
}
