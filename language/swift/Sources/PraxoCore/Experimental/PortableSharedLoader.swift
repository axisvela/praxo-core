import Foundation

struct PortableSharedModelHints: Equatable {
    var baseURL: String?
    var credentialEnv: String?
    var timeoutMs: Int?

    init(baseURL: String? = nil, credentialEnv: String? = nil, timeoutMs: Int? = nil) {
        self.baseURL = baseURL
        self.credentialEnv = credentialEnv
        self.timeoutMs = timeoutMs
    }
}

struct PortableSharedMCPServerBinding: Equatable {
    var id: String
    var binding: String
    var capabilities: Set<String>

    init(id: String, binding: String, capabilities: Set<String> = []) {
        self.id = id
        self.binding = binding
        self.capabilities = capabilities
    }
}

struct PortableSharedAssemblyReport: Equatable {
    var extensions: [String]
    var skippedExtensions: [String]
    var mcpServers: [String]
    var skippedMcpServers: [String]

    init(
        extensions: [String] = [],
        skippedExtensions: [String] = [],
        mcpServers: [String] = [],
        skippedMcpServers: [String] = []
    ) {
        self.extensions = extensions
        self.skippedExtensions = skippedExtensions
        self.mcpServers = mcpServers
        self.skippedMcpServers = skippedMcpServers
    }
}

struct PortableSharedBindings {
    typealias ModelFactory = (_ adapter: String, _ model: String) throws -> Model
    typealias ModelHintsFactory = (_ adapter: String, _ model: String, _ hints: PortableSharedModelHints) throws -> Model
    typealias ToolFactory = (_ name: String, _ binding: String) throws -> Tool
    typealias PolicyFactory = (_ binding: String) throws -> PolicyHook
    typealias ExtensionResolver = (_ config: [String: Any]) throws -> Void

    var model: ModelFactory
    var modelWithHints: ModelHintsFactory?
    var tool: ToolFactory
    var policy: PolicyFactory?
    var capabilities: Set<String>
    var extensions: [String: ExtensionResolver]
    var extensionInstaller: PortableSharedExtensionInstaller?
    var mcpServers: [String: PortableSharedMCPServerBinding]

    init(
        model: @escaping ModelFactory,
        modelWithHints: ModelHintsFactory? = nil,
        tool: @escaping ToolFactory,
        policy: PolicyFactory? = nil,
        capabilities: Set<String> = [],
        extensions: [String: ExtensionResolver] = [:],
        extensionInstaller: PortableSharedExtensionInstaller? = nil,
        mcpServers: [String: PortableSharedMCPServerBinding] = [:]
    ) {
        self.model = model
        self.modelWithHints = modelWithHints
        self.tool = tool
        self.policy = policy
        self.capabilities = capabilities
        self.extensions = extensions
        self.extensionInstaller = extensionInstaller
        self.mcpServers = mcpServers
    }
}

struct PortableSharedLoadResult {
    let agent: Agent
    let options: AgentOptions
    let report: PortableSharedAssemblyReport

    init(agent: Agent, options: AgentOptions, report: PortableSharedAssemblyReport) {
        self.agent = agent
        self.options = options
        self.report = report
    }
}

extension PortableSharedConfig {
    private static let noScopeTool = "__praxo_portable_scope_none__"

    static func load(
        _ text: String,
        bindings: PortableSharedBindings,
        allowNoPolicy: Bool = false,
        maxStepsCeiling: Int? = nil
    ) throws -> Agent {
        try load(Data(text.utf8), bindings: bindings,
                 allowNoPolicy: allowNoPolicy, maxStepsCeiling: maxStepsCeiling)
    }

    static func load(
        _ data: Data,
        bindings: PortableSharedBindings,
        allowNoPolicy: Bool = false,
        maxStepsCeiling: Int? = nil
    ) throws -> Agent {
        try loadWithReport(data, bindings: bindings,
                           allowNoPolicy: allowNoPolicy, maxStepsCeiling: maxStepsCeiling).agent
    }

    static func loadWithReport(
        _ text: String,
        bindings: PortableSharedBindings,
        allowNoPolicy: Bool = false,
        maxStepsCeiling: Int? = nil
    ) throws -> PortableSharedLoadResult {
        try loadWithReport(Data(text.utf8), bindings: bindings,
                           allowNoPolicy: allowNoPolicy, maxStepsCeiling: maxStepsCeiling)
    }

    static func loadWithReport(
        _ data: Data,
        bindings: PortableSharedBindings,
        allowNoPolicy: Bool = false,
        maxStepsCeiling: Int? = nil
    ) throws -> PortableSharedLoadResult {
        let diagnostics = validate(data, allowNoPolicy: allowNoPolicy)
        if !diagnostics.isEmpty {
            throw PortableSharedConfigError(diagnostics)
        }
        guard case .success(let document) = parseDocument(data) else {
            throw PortableSharedConfigError([
                Diagnostic(stage: .parse, code: "CONFIG_JSON_INVALID",
                           message: "configuration is not valid JSON")
            ])
        }
        guard let contractVersion = document["contractVersion"] as? String,
              contractVersion == supportedContract else {
            throw PortableSharedConfigError([
                Diagnostic(stage: .semantics, code: "CONFIG_CONTRACT_UNSUPPORTED",
                           path: ["contractVersion"],
                           message: "execution contract is not supported by this implementation")
            ])
        }
        guard let agentSpec = document["agent"] as? [String: Any] else {
            throw PortableSharedConfigError([
                Diagnostic(stage: .semantics, code: "CONFIG_ASSEMBLY_FAILED",
                           path: ["agent"],
                           message: "governed assembly rejected the resolved configuration")
            ])
        }
        let limits = agentSpec["limits"] as? [String: Any] ?? [:]
        let maxSteps = (limits["maxSteps"].flatMap(portableSharedIntValue)) ?? 8
        if let ceiling = maxStepsCeiling {
            guard ceiling >= 1, ceiling <= maxPortableInt else {
                throw PortableSharedConfigError([
                    Diagnostic(stage: .semantics, code: "CONFIG_HOST_LIMIT_INVALID",
                               path: ["agent", "limits", "maxSteps"],
                               message: "host ceiling is outside the supported range")
                ])
            }
            guard maxSteps <= ceiling else {
                throw PortableSharedConfigError([
                    Diagnostic(stage: .semantics, code: "CONFIG_LIMIT_EXCEEDS_CEILING",
                               path: ["agent", "limits", "maxSteps"],
                               message: "maxSteps exceeds the host ceiling")
                ])
            }
        }
        var report = PortableSharedAssemblyReport()
        let mcpServers = document["mcpServers"] as? [Any] ?? []
        for (index, item) in mcpServers.enumerated() {
            guard let server = item as? [String: Any],
                  let identifier = server["id"] as? String,
                  let binding = server["binding"] as? String else { continue }
            let required = portableSharedRequiredValue(server["required"]) ?? true
            let instance = bindings.mcpServers[binding]
            guard let instance = instance,
                  instance.id == identifier,
                  instance.binding == binding else {
                if required {
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                                   path: ["mcpServers", String(index)],
                                   message: "MCP server binding is not supplied by the host")
                    ])
                }
                report.skippedMcpServers.append(identifier)
                continue
            }
            let requested = (server["capabilities"] as? [Any] ?? []).compactMap { $0 as? String }
            if requested.contains(where: { !instance.capabilities.contains($0) }) {
                if required {
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                                   path: ["mcpServers", String(index), "capabilities"],
                                   message: "MCP server capability is not supplied by the host")
                    ])
                }
                report.skippedMcpServers.append(identifier)
                continue
            }
            report.mcpServers.append(identifier)
        }

        let requirements = agentSpec["requirements"] as? [Any] ?? []
        for requirement in requirements {
            guard let identifier = requirement as? String,
                  bindings.capabilities.contains(identifier) else {
                throw PortableSharedConfigError([
                    Diagnostic(stage: .semantics, code: "CONFIG_CAPABILITY_UNSUPPORTED",
                               path: ["agent", "requirements"],
                               message: "mandatory capability is not supported by the selected implementation")
                ])
            }
        }
        struct PendingExtension {
            let id: String
            let config: [String: Any]
            let plan: PortableSharedExtensionPlan?
        }
        var pendingExtensions: [PendingExtension] = []
        let extensionValues = document["extensions"] as? [Any] ?? []
        for extensionValue in extensionValues {
            guard let extensionValue = extensionValue as? [String: Any],
                  let identifier = extensionValue["id"] as? String else { continue }
            let config = extensionValue["config"] as? [String: Any] ?? [:]
            let required = portableSharedRequiredValue(extensionValue["required"]) ?? true
            if let installer = bindings.extensionInstaller {
                let plan: PortableSharedExtensionPlan
                do {
                    plan = try installer.plan(id: identifier, config: config)
                } catch {
                    if required {
                        throw PortableSharedConfigError([
                            Diagnostic(stage: .semantics, code: "CONFIG_EXTENSION_UNSUPPORTED",
                                       path: ["extensions"],
                                       message: "required extension is not supported by the selected implementation")
                        ])
                    }
                    report.skippedExtensions.append(identifier)
                    continue
                }
                guard plan.id == identifier else {
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_EXTENSION_UNRESOLVED",
                                   path: ["extensions"],
                                   message: "extension plan does not match the declared identifier")
                    ])
                }
                pendingExtensions.append(PendingExtension(id: identifier, config: config, plan: plan))
                continue
            }
            guard bindings.extensions[identifier] != nil else {
                if required {
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .semantics, code: "CONFIG_EXTENSION_UNSUPPORTED",
                                   path: ["extensions"],
                                   message: "required extension is not supported by the selected implementation")
                    ])
                }
                report.skippedExtensions.append(identifier)
                continue
            }
            pendingExtensions.append(PendingExtension(id: identifier, config: config, plan: nil))
        }

        guard let modelSpec = agentSpec["model"] as? [String: Any],
              let adapter = modelSpec["adapter"] as? String,
              let modelName = modelSpec["model"] as? String else {
            throw PortableSharedConfigError([
                Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                           path: ["agent", "model"],
                           message: "model binding is not supplied by the host")
            ])
        }
        let credentials = modelSpec["credentials"] as? [String: Any]
        let hints = PortableSharedModelHints(
            baseURL: modelSpec["baseUrl"] as? String,
            credentialEnv: credentials?["apiKeyEnv"] as? String,
            timeoutMs: modelSpec["timeoutMs"].flatMap(portableSharedIntValue)
        )
        let model: Model
        do {
            if let modelWithHints = bindings.modelWithHints {
                model = try modelWithHints(adapter, modelName, hints)
            } else {
                model = try bindings.model(adapter, modelName)
            }
        } catch {
            throw PortableSharedConfigError([
                Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                           path: ["agent", "model"],
                           message: "model binding is not supplied by the host")
            ])
        }

        let registry = ToolRegistry()
        let tools = agentSpec["tools"] as? [Any] ?? []
        for toolValue in tools {
            guard let toolSpec = toolValue as? [String: Any],
                  let name = toolSpec["name"] as? String,
                  let binding = toolSpec["binding"] as? String else { continue }
            do {
                let tool = try bindings.tool(name, binding)
                guard tool.name == name else {
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                                   path: ["agent", "tools"],
                                   message: "declared tool binding is not supplied by the host")
                    ])
                }
                registry.register(tool)
            } catch let error as PortableSharedConfigError {
                throw error
            } catch {
                throw PortableSharedConfigError([
                    Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                               path: ["agent", "tools"],
                               message: "declared tool binding is not supplied by the host")
                ])
            }
        }

        guard let governance = agentSpec["governance"] as? [String: Any],
              let policySpec = governance["policy"] as? [String: Any],
              let policyMode = policySpec["mode"] as? String,
              let scopeSpec = governance["toolScope"] as? [String: Any],
              let scopeMode = scopeSpec["mode"] as? String else {
            throw PortableSharedConfigError([
                Diagnostic(stage: .binding, code: "CONFIG_ASSEMBLY_FAILED",
                           path: ["agent"],
                           message: "governed assembly rejected the resolved configuration")
            ])
        }
        var policy: PolicyHook?
        if policyMode == "required" {
            guard let binding = policySpec["binding"] as? String,
                  let factory = bindings.policy else {
                throw PortableSharedConfigError([
                    Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                               path: ["agent", "governance", "policy"],
                               message: "policy binding is not supplied by the host")
                ])
            }
            do {
                policy = try factory(binding)
            } catch {
                throw PortableSharedConfigError([
                    Diagnostic(stage: .binding, code: "CONFIG_BINDING_UNRESOLVED",
                               path: ["agent", "governance", "policy"],
                               message: "policy binding is not supplied by the host")
                ])
            }
        }

        let options = AgentOptions(model)
        options.tools = registry
        options.policy = policy
        options.maxSteps = maxSteps
        switch scopeMode {
        case "named":
            let names = (scopeSpec["names"] as? [Any] ?? []).compactMap { $0 as? String }
            options.allowedTools = names
            options.requireToolScope = true
        case "all-registered":
            options.allowedTools = []
            options.requireToolScope = false
        case "none":
            options.allowedTools = [noScopeTool]
            options.requireToolScope = true
        default:
            throw PortableSharedConfigError([
                Diagnostic(stage: .binding, code: "CONFIG_ASSEMBLY_FAILED",
                           path: ["agent"],
                           message: "governed assembly rejected the resolved configuration")
            ])
        }
        options.requirePolicy = policyMode == "required"

        let agent: Agent
        do {
            agent = try Agent(options)
        } catch {
            throw PortableSharedConfigError([
                Diagnostic(stage: .binding, code: "CONFIG_ASSEMBLY_FAILED",
                           path: ["agent"],
                           message: "governed assembly rejected the resolved configuration")
            ])
        }
        var activatedPlans: [PortableSharedExtensionPlan] = []
        for pending in pendingExtensions {
            if let installer = bindings.extensionInstaller, let plan = pending.plan {
                let installed: Any
                do {
                    installed = try installer.install(plan)
                } catch {
                    cleanupExtensions(installer, activatedPlans)
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_EXTENSION_UNRESOLVED",
                                   path: ["extensions"],
                                   message: "extension installation or activation failed")
                    ])
                }
                do {
                    try installer.activate(installed)
                } catch {
                    activatedPlans.append(plan)
                    cleanupExtensions(installer, activatedPlans)
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_EXTENSION_UNRESOLVED",
                                   path: ["extensions"],
                                   message: "extension installation or activation failed")
                    ])
                }
                activatedPlans.append(plan)
            } else if let resolver = bindings.extensions[pending.id] {
                do {
                    try resolver(pending.config)
                } catch {
                    throw PortableSharedConfigError([
                        Diagnostic(stage: .binding, code: "CONFIG_EXTENSION_UNRESOLVED",
                                   path: ["extensions"],
                                   message: "extension binding is not supplied by the host")
                    ])
                }
            }
            report.extensions.append(pending.id)
        }
        return PortableSharedLoadResult(agent: agent, options: options, report: report)
    }
}

private func cleanupExtensions(
    _ installer: PortableSharedExtensionInstaller,
    _ plans: [PortableSharedExtensionPlan]
) {
    for plan in plans.reversed() {
        try? installer.cleanup(plan)
    }
}

private func portableSharedIntValue(_ value: Any) -> Int? {
    guard let number = value as? NSNumber else { return nil }
    if String(cString: number.objCType) == "c" { return nil }
    let numberValue = number.doubleValue
    guard numberValue.isFinite, numberValue.rounded() == numberValue,
          numberValue >= 1, numberValue <= Double(PortableSharedConfig.maxPortableInt) else {
        return nil
    }
    return Int(numberValue)
}

private func portableSharedRequiredValue(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber else {
        return value as? Bool
    }
    guard String(cString: number.objCType) == "c" else { return nil }
    return number.boolValue
}
