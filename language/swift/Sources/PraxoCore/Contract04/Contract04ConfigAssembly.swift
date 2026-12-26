import Foundation

private struct Contract04McpOpenEntry {
    let serverId: String
    let path: [String]
    let open: (() throws -> Any?)?
    let close: ((Any) throws -> Void)?
}

private struct Contract04AssemblyPlan {
    let model: Model
    let registry: ToolRegistry
    let policyHandler: ((Action) throws -> Decision)?
    let scopeNames: [String]
    let maxSteps: Int
    let mcpEntries: [Contract04McpOpenEntry]
    let installer: Contract04ExtensionInstaller?
    let extensions: [Contract04ExtensionPlan]
}

public extension Contract04Config {
    static func assemble(
        _ text: String,
        _ bindings: Contract04Bindings,
        hostAllowNoPolicy: Bool = false,
        allowNoPolicy: Bool = false,
        installedContract: String? = nil,
        maxStepsCeiling: Int? = nil,
        openTimeout: TimeInterval = 5,
        cleanupTimeout: TimeInterval = 1,
        cancel: (() -> Bool)? = nil
    ) throws -> Contract04AssemblyHandle {
        try Contract04Assembler.assemble(
            text, bindings, hostAllowNoPolicy: hostAllowNoPolicy,
            allowNoPolicy: allowNoPolicy, installedContract: installedContract,
            maxStepsCeiling: maxStepsCeiling, openTimeout: openTimeout,
            cleanupTimeout: cleanupTimeout, cancel: cancel)
    }

    static func assemble(
        _ data: Data,
        _ bindings: Contract04Bindings,
        hostAllowNoPolicy: Bool = false,
        allowNoPolicy: Bool = false,
        installedContract: String? = nil,
        maxStepsCeiling: Int? = nil,
        openTimeout: TimeInterval = 5,
        cleanupTimeout: TimeInterval = 1,
        cancel: (() -> Bool)? = nil
    ) throws -> Contract04AssemblyHandle {
        try Contract04Assembler.assemble(
            data, bindings, hostAllowNoPolicy: hostAllowNoPolicy,
            allowNoPolicy: allowNoPolicy, installedContract: installedContract,
            maxStepsCeiling: maxStepsCeiling, openTimeout: openTimeout,
            cleanupTimeout: cleanupTimeout, cancel: cancel)
    }

    static func load(
        _ text: String,
        _ bindings: Contract04Bindings,
        hostAllowNoPolicy: Bool = false,
        allowNoPolicy: Bool = false,
        maxStepsCeiling: Int? = nil
    ) throws -> Contract04AssemblyHandle {
        try assemble(text, bindings, hostAllowNoPolicy: hostAllowNoPolicy,
                     allowNoPolicy: allowNoPolicy,
                     maxStepsCeiling: maxStepsCeiling)
    }
}

public enum Contract04Assembler {
    public static func assemble(
        _ text: String,
        _ bindings: Contract04Bindings,
        hostAllowNoPolicy: Bool = false,
        allowNoPolicy: Bool = false,
        installedContract: String? = nil,
        maxStepsCeiling: Int? = nil,
        openTimeout: TimeInterval = 5,
        cleanupTimeout: TimeInterval = 1,
        cancel: (() -> Bool)? = nil
    ) throws -> Contract04AssemblyHandle {
        try assemble(Data(text.utf8), bindings,
                     hostAllowNoPolicy: hostAllowNoPolicy,
                     allowNoPolicy: allowNoPolicy,
                     installedContract: installedContract,
                     maxStepsCeiling: maxStepsCeiling,
                     openTimeout: openTimeout,
                     cleanupTimeout: cleanupTimeout,
                     cancel: cancel)
    }

    public static func assemble(
        _ data: Data,
        _ bindings: Contract04Bindings,
        hostAllowNoPolicy: Bool = false,
        allowNoPolicy: Bool = false,
        installedContract: String? = nil,
        maxStepsCeiling: Int? = nil,
        openTimeout: TimeInterval = 5,
        cleanupTimeout: TimeInterval = 1,
        cancel: (() -> Bool)? = nil
    ) throws -> Contract04AssemblyHandle {
        if openTimeout <= 0 || cleanupTimeout <= 0 {
            throw Contract04ConfigException([
                diagnostic("binding", "CONFIG_BINDING_UNRESOLVED", [],
                           "candidate preparation bounds are unavailable")
            ])
        }
        let bytes = Array(data)
        if bytes.count > Contract04Json.maxInputBytes {
            throw Contract04ConfigException([
                Contract04Diagnostic("parse", "CONFIG_JSON_TOO_LARGE", [],
                                     "input limit exceeded")
            ])
        }
        let revision = Contract04Sha256.hex(bytes)
        let lifetime = Contract04ResourceLifetime(cleanupTimeout: cleanupTimeout)
        let report = Contract04AssemblyReport(revision: revision, lifetime: lifetime)
        let hostAllow = hostAllowNoPolicy || allowNoPolicy
        let mcpResources = NSMutableDictionary()
        do {
            let document: [String: Any]
            do {
                document = try Contract04Json.parseDocument(data)
            } catch let error as Contract04JsonException {
                throw Contract04ConfigException([
                    Contract04Diagnostic("parse", error.code, [], error.message)
                ])
            }
            let diagnostics = Contract04Config.validateDocument(
                document, hostAllowNoPolicy: hostAllow)
            if !diagnostics.isEmpty {
                throw Contract04ConfigException(diagnostics)
            }
            let expectedContract = installedContract ?? Contract04Config.supportedContract
            if expectedContract != Contract04Config.supportedContract ||
                (document["contractVersion"] as? String) != expectedContract {
                throw Contract04ConfigException([
                    diagnostic("semantics", "CONFIG_CONTRACT_UNSUPPORTED",
                               ["contractVersion"],
                               "execution contract is not supported by this implementation")
                ])
            }
            if isCancelled(cancel) {
                throw refusal("CONFIG_BINDING_UNRESOLVED", [])
            }
            let plan = try preflight(document, bindings, report,
                                     maxStepsCeiling: maxStepsCeiling,
                                     hostAllowNoPolicy: hostAllow)
            var resources: [String: Any] = [:]
            for entry in plan.mcpEntries {
                guard let open = entry.open else { continue }
                if isCancelled(cancel) {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", entry.path)
                }
                let resource = try lifetime.openOwned(
                    path: entry.path, openTimeout: openTimeout,
                    open: open, close: entry.close)
                resources[entry.serverId] = resource
                mcpResources[entry.serverId] = resource
            }
            if let installer = plan.installer {
                for extPlan in plan.extensions {
                    if isCancelled(cancel) {
                        throw refusal("CONFIG_BINDING_UNRESOLVED", ["extensions"])
                    }
                    _ = try lifetime.openOwned(
                        path: ["extensions"], openTimeout: openTimeout,
                        failureCode: "CONFIG_EXTENSION_UNRESOLVED",
                        open: {
                            let installed = try installer.install?(extPlan) ?? nil
                            guard let resource = installed else {
                                throw NSError(domain: "Contract04", code: 3,
                                              userInfo: [NSLocalizedDescriptionKey:
                                                            "extension install returned no owned resource"])
                            }
                            do {
                                try installer.activate?(resource)
                            } catch {
                                throw Contract04PartialResourceException(resource)
                            }
                            return resource
                        },
                        close: { resource in
                            try installer.cleanup?(resource)
                        })
                    report.extensions.append(extPlan.id)
                }
            }
            if isCancelled(cancel) {
                throw refusal("CONFIG_BINDING_UNRESOLVED", [])
            }
            let options = CandidateOptions(plan.model)
            options.tools = plan.registry
            options.policyHandler = plan.policyHandler
            options.allowedTools = plan.scopeNames
            options.maxSteps = plan.maxSteps
            options.allowNoPolicy = plan.policyHandler == nil && hostAllow
            let runner = CandidateRunner(options)
            let canonical = (try? Json.stringify(document)) ?? "{}"
            let digest = Contract04Sha256.hex(canonical)
            return Contract04AssemblyHandle(
                runner: runner, options: options, report: report,
                revision: revision, definitionDigest: digest,
                mcpResources: resources)
        } catch let error as Contract04ConfigException {
            let cleanup = lifetime.release()
            throw Contract04ConfigException(
                error.diagnostics + cleanup,
                report: report, cleanupDiagnostics: cleanup)
        } catch {
            let cleanup = lifetime.release()
            throw Contract04ConfigException(
                [
                    diagnostic("binding", "CONFIG_ASSEMBLY_FAILED", ["agent"],
                               "candidate preparation failed")
                ] + cleanup,
                report: report, cleanupDiagnostics: cleanup)
        }
    }

    private static func preflight(
        _ document: [String: Any],
        _ bindings: Contract04Bindings,
        _ report: Contract04AssemblyReport,
        maxStepsCeiling: Int?,
        hostAllowNoPolicy: Bool
    ) throws -> Contract04AssemblyPlan {
        let agentSpec = Contract04Config.mapping(document["agent"])
        let limits = Contract04Config.mapping(agentSpec["limits"])
        let maxSteps = Contract04Json.intValue(limits["maxSteps"]) ?? 8
        if let ceiling = maxStepsCeiling {
            if ceiling < 1 || ceiling > Contract04Config.maxPortableInt {
                throw refusal("CONFIG_HOST_LIMIT_INVALID",
                              ["agent", "limits", "maxSteps"], stage: "semantics")
            }
            if maxSteps > ceiling {
                throw refusal("CONFIG_LIMIT_EXCEEDS_CEILING",
                              ["agent", "limits", "maxSteps"], stage: "semantics")
            }
        }
        let mcpEntries = try preflightMcp(document, bindings, report)
        let requirements = (agentSpec["requirements"] as? [Any] ?? [])
            .compactMap { $0 as? String }
        for requirement in requirements {
            let supported: Bool
            if let predicate = bindings.supportsCapability {
                supported = predicate(requirement)
            } else {
                supported = bindings.capabilities.contains(requirement)
            }
            if !supported {
                throw refusal("CONFIG_CAPABILITY_UNSUPPORTED",
                              ["agent", "requirements"], stage: "semantics")
            }
        }
        let extensions = try preflightExtensions(document, bindings, report)
        var toolsByName: [String: Tool] = [:]
        var declaredNames: [String] = []
        for item in (agentSpec["tools"] as? [Any] ?? []) {
            let entry = Contract04Config.mapping(item)
            guard let name = entry["name"] as? String,
                  let binding = entry["binding"] as? String else { continue }
            let resolved = (try? bindings.tool?(name, binding)) ?? nil
            guard let tool = resolved, tool.name == name else {
                throw refusal("CONFIG_BINDING_UNRESOLVED", ["agent", "tools"])
            }
            toolsByName[name] = tool
            declaredNames.append(name)
        }
        let registry = ToolRegistry()
        for name in declaredNames.sorted() {
            if let tool = toolsByName[name] { registry.register(tool) }
        }
        let governance = Contract04Config.mapping(agentSpec["governance"])
        let policySpec = Contract04Config.mapping(governance["policy"])
        let policyMode = policySpec["mode"] as? String ?? ""
        var policyHandler: ((Action) throws -> Decision)?
        if policyMode == "required" {
            guard let binding = policySpec["binding"] as? String else {
                throw refusal("CONFIG_BINDING_UNRESOLVED",
                              ["agent", "governance", "policy"])
            }
            let resolved: Contract04Policy?
            do {
                resolved = try bindings.policy?(binding) ?? nil
            } catch {
                throw refusal("CONFIG_BINDING_UNRESOLVED",
                              ["agent", "governance", "policy"])
            }
            guard let inner = resolved else {
                throw refusal("CONFIG_BINDING_UNRESOLVED",
                              ["agent", "governance", "policy"])
            }
            let wrapped: Contract04Policy = { action in
                do {
                    return try inner(action)
                } catch let error as PraxoError {
                    throw error
                } catch {
                    throw PraxoError("POLICY_ERROR", "policy backend unavailable")
                }
            }
            policyHandler = wrapped
        } else if !hostAllowNoPolicy {
            throw refusal("CONFIG_POLICY_NOT_PERMITTED",
                          ["agent", "governance", "policy", "mode"],
                          stage: "semantics")
        }
        let modelSpec = Contract04Config.mapping(agentSpec["model"])
        let credentials = Contract04Config.mapping(modelSpec["credentials"])
        let hints = Contract04ModelHints(
            baseUrl: modelSpec["baseUrl"] as? String,
            credentialEnv: credentials["apiKeyEnv"] as? String,
            timeoutMs: Contract04Json.intValue(modelSpec["timeoutMs"]))
        guard let adapter = modelSpec["adapter"] as? String,
              let modelName = modelSpec["model"] as? String else {
            throw refusal("CONFIG_BINDING_UNRESOLVED", ["agent", "model"])
        }
        let resolvedModel = (try? bindings.model?(adapter, modelName, hints)) ?? nil
        guard let model = resolvedModel else {
            throw refusal("CONFIG_BINDING_UNRESOLVED", ["agent", "model"])
        }
        let scopeSpec = Contract04Config.mapping(governance["toolScope"])
        let scopeMode = scopeSpec["mode"] as? String ?? ""
        let scopeNames: [String]
        if scopeMode == "named" {
            scopeNames = (scopeSpec["names"] as? [Any] ?? []).compactMap { $0 as? String }
        } else if scopeMode == "all-registered" {
            scopeNames = declaredNames
        } else {
            scopeNames = []
        }
        return Contract04AssemblyPlan(
            model: model,
            registry: registry,
            policyHandler: policyHandler,
            scopeNames: scopeNames,
            maxSteps: maxSteps,
            mcpEntries: mcpEntries,
            installer: bindings.extensionInstaller,
            extensions: extensions)
    }

    private static func preflightMcp(
        _ document: [String: Any],
        _ bindings: Contract04Bindings,
        _ report: Contract04AssemblyReport
    ) throws -> [Contract04McpOpenEntry] {
        var out: [Contract04McpOpenEntry] = []
        for (index, item) in (document["mcpServers"] as? [Any] ?? []).enumerated() {
            let server = Contract04Config.mapping(item)
            let id = server["id"] as? String ?? ""
            let bindingId = server["binding"] as? String ?? ""
            let required = Contract04Json.boolValue(server["required"]) ?? true
            let path = ["mcpServers", String(index)]
            var plan: Contract04McpPlan?
            var absent = false
            if let planner = bindings.mcpPlanner {
                do {
                    plan = try planner(id, bindingId)
                } catch is Contract04McpAbsentException {
                    absent = true
                } catch {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", path)
                }
            } else {
                let table = bindings.mcpServers
                let key = table[bindingId] != nil ? bindingId : id
                if table[key] == nil {
                    absent = true
                } else if let raw = table[key] {
                    if let candidate = raw as? Contract04McpPlan {
                        plan = candidate
                    } else if let candidate = raw as? Contract04McpServerBinding {
                        plan = Contract04McpPlan(binding: candidate)
                    }
                }
            }
            if absent {
                if required {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", path)
                }
                report.skippedMcpServers.append(id)
                continue
            }
            guard let resolved = plan,
                  resolved.binding.id == id,
                  resolved.binding.binding == bindingId else {
                throw refusal("CONFIG_BINDING_UNRESOLVED", path)
            }
            for capability in (server["capabilities"] as? [Any] ?? []).compactMap({ $0 as? String }) {
                if !resolved.binding.capabilities.contains(capability) {
                    throw refusal("CONFIG_BINDING_UNRESOLVED", path + ["capabilities"])
                }
            }
            out.append(Contract04McpOpenEntry(
                serverId: id, path: path, open: resolved.open, close: resolved.close))
            report.mcpServers.append(id)
        }
        return out
    }

    private static func preflightExtensions(
        _ document: [String: Any],
        _ bindings: Contract04Bindings,
        _ report: Contract04AssemblyReport
    ) throws -> [Contract04ExtensionPlan] {
        let rawExtensions = document["extensions"] as? [Any] ?? []
        if rawExtensions.isEmpty { return [] }
        let installer = bindings.extensionInstaller
        var items: [Contract04ExtensionPlan] = []
        for raw in rawExtensions {
            let ext = Contract04Config.mapping(raw)
            let id = ext["id"] as? String ?? ""
            let required = Contract04Json.boolValue(ext["required"]) ?? true
            let supported = bindings.supportsExtension.map { $0(id) } ?? (installer != nil)
            if !supported {
                if required {
                    throw refusal("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"],
                                  stage: "semantics")
                }
                report.skippedExtensions.append(id)
                continue
            }
            guard let installer = installer, installer.isComplete else {
                throw refusal("CONFIG_EXTENSION_LIFECYCLE_UNSUPPORTED", ["extensions"])
            }
            let config = (Contract04Json.deepCopy(ext["config"]) as? [String: Any]) ?? [:]
            let planned: Contract04ExtensionPlan?
            do {
                planned = try installer.plan?(id, config) ?? nil
            } catch {
                throw refusal("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"],
                              stage: "semantics")
            }
            guard let plan = planned else {
                if required {
                    throw refusal("CONFIG_EXTENSION_UNSUPPORTED", ["extensions"],
                                  stage: "semantics")
                }
                report.skippedExtensions.append(id)
                continue
            }
            guard plan.id == id else {
                throw refusal("CONFIG_EXTENSION_UNRESOLVED", ["extensions"])
            }
            var verified = false
            do {
                verified = try installer.verify?(plan) ?? false
            } catch {
                verified = false
            }
            if !verified {
                throw refusal("CONFIG_EXTENSION_UNRESOLVED", ["extensions"])
            }
            items.append(plan)
        }
        return items
    }

    private static func isCancelled(_ cancel: (() -> Bool)?) -> Bool {
        guard let cancel = cancel else { return false }
        return cancel()
    }

    private static func diagnostic(
        _ stage: String, _ code: String, _ path: [String], _ message: String
    ) -> Contract04Diagnostic {
        Contract04Diagnostic(stage, code, path, message)
    }

    private static func refusal(
        _ code: String, _ path: [String], stage: String = "binding"
    ) -> Contract04ConfigException {
        Contract04ConfigException([
            diagnostic(stage, code, path,
                       "candidate preparation rejected the definition or host binding")
        ])
    }
}
