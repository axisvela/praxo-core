import Foundation

enum PortableSharedConfig {
    enum Stage: String, Equatable {
        case parse
        case schema
        case semantics
        case binding
        case run
    }

    struct Diagnostic: Equatable, Error {
        let stage: Stage
        let code: String
        let path: [String]
        let message: String

        init(stage: Stage, code: String, path: [String] = [], message: String = "") {
            self.stage = stage
            self.code = code
            self.path = path
            self.message = message
        }
    }

    static let apiVersion = "praxo.config/v1"
    static let supportedContract = "0.3.0"
    static let maxPortableInt = 2147483647
    static let maxInputBytes = 1 << 20
    static let maxDepth = 64

    static func validate(_ text: String, allowNoPolicy: Bool = false) -> [Diagnostic] {
        validate(Data(text.utf8), allowNoPolicy: allowNoPolicy)
    }

    static func validate(_ data: Data, allowNoPolicy: Bool = false) -> [Diagnostic] {
        let document: [String: Any]
        switch parseDocument(data) {
        case .failure(let diagnostic):
            return [diagnostic]
        case .success(let parsed):
            document = parsed
        }
        var diagnostics = portableSharedSchemaDiagnostics(document)
            + portableSharedSemanticDiagnostics(document, allowNoPolicy: allowNoPolicy)
        if let contract = document["contractVersion"] as? String,
           portableSharedSemver(contract), contract != supportedContract {
            diagnostics.append(Diagnostic(
                stage: .semantics, code: "CONFIG_CONTRACT_UNSUPPORTED",
                path: ["contractVersion"],
                message: "execution contract is not supported by this implementation"))
        }
        return diagnostics.sorted(by: diagnosticOrder)
    }

    static func validateFile(_ path: String, allowNoPolicy: Bool = false) -> [Diagnostic] {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return [Diagnostic(stage: .parse, code: "CONFIG_JSON_INVALID", message: "configuration is not valid JSON")]
        }
        defer { try? handle.close() }
        do {
            let data = try handle.read(upToCount: maxInputBytes + 1) ?? Data()
            return validate(data, allowNoPolicy: allowNoPolicy)
        } catch {
            return [Diagnostic(stage: .parse, code: "CONFIG_JSON_INVALID", message: "configuration is not valid JSON")]
        }
    }

    static func parseDocument(_ data: Data) -> Result<[String: Any], Diagnostic> {
        if data.count > maxInputBytes {
            return .failure(parseFailure("CONFIG_JSON_TOO_LARGE", "configuration exceeds the input limit"))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(parseFailure("CONFIG_JSON_INVALID_UTF8", "configuration is not valid UTF-8"))
        }
        var scanner = PortableSharedScanner(text)
        do {
            try scanner.scanRoot()
        } catch let failure as PortableSharedParseFailure {
            return .failure(parseFailure(failure.code, failure.message))
        } catch {
            return .failure(parseFailure("CONFIG_JSON_INVALID", "configuration is not valid JSON"))
        }
        guard scanner.rootIsObject else {
            return .failure(parseFailure("CONFIG_JSON_NOT_OBJECT", "configuration must be a JSON object"))
        }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let document = object as? [String: Any] else {
            return .failure(parseFailure("CONFIG_JSON_INVALID", "configuration is not valid JSON"))
        }
        return .success(document)
    }

    private static func parseFailure(_ code: String, _ message: String) -> Diagnostic {
        Diagnostic(stage: .parse, code: code, message: message)
    }

    private static func diagnosticOrder(_ left: Diagnostic, _ right: Diagnostic) -> Bool {
        let order: [Stage: Int] = [.parse: 0, .schema: 1, .semantics: 2, .binding: 3, .run: 4]
        let leftStage = order[left.stage] ?? 9
        let rightStage = order[right.stage] ?? 9
        if leftStage != rightStage { return leftStage < rightStage }
        let leftPath = left.path.joined(separator: ".")
        let rightPath = right.path.joined(separator: ".")
        if leftPath != rightPath { return leftPath < rightPath }
        return left.code < right.code
    }
}

struct PortableSharedConfigError: Error, CustomStringConvertible {
    let diagnostics: [PortableSharedConfig.Diagnostic]

    init(_ diagnostics: [PortableSharedConfig.Diagnostic]) {
        self.diagnostics = diagnostics
    }

    var description: String {
        diagnostics.map(\.code).joined(separator: "; ").isEmpty
            ? "invalid configuration"
            : diagnostics.map(\.code).joined(separator: "; ")
    }
}

private func portableSharedSemver(_ value: String) -> Bool {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return false }
    return parts.allSatisfy { part in
        !part.isEmpty && part.allSatisfy { $0.isNumber && $0.isASCII }
    }
}

private func portableSharedIsBool(_ value: Any) -> Bool {
    if let number = value as? NSNumber {
        return String(cString: number.objCType) == "c"
    }
    return value is Bool
}

private func portableSharedBool(_ value: Any?) -> Bool? {
    guard let value = value, portableSharedIsBool(value) else { return nil }
    if let number = value as? NSNumber { return number.boolValue }
    return value as? Bool
}

private func portableSharedInt(_ value: Any?) -> Int? {
    guard let value = value, let number = value as? NSNumber, !portableSharedIsBool(value) else {
        return nil
    }
    let numberValue = number.doubleValue
    guard numberValue.isFinite, numberValue.rounded() == numberValue,
          numberValue >= 1, numberValue <= Double(PortableSharedConfig.maxPortableInt) else {
        return nil
    }
    return Int(numberValue)
}

private func portableSharedHasNull(_ value: Any) -> Bool {
    if value is NSNull { return true }
    if let object = value as? [String: Any] {
        return object.values.contains(where: portableSharedHasNull)
    }
    if let array = value as? [Any] {
        return array.contains(where: portableSharedHasNull)
    }
    return false
}

private func portableSharedMatches(_ value: Any?, _ pattern: String) -> Bool {
    guard let text = value as? String else { return false }
    return text.range(of: pattern, options: .regularExpression) != nil
}

private func portableSharedBindingSafe(_ value: String) -> Bool {
    if value.isEmpty || value.hasPrefix(".") { return false }
    for token in ["://", "/", "\\", " ", "\t", "\n"] where value.contains(token) {
        return false
    }
    return true
}

private func portableSharedSchemaDiagnostics(_ document: [String: Any]) -> [PortableSharedConfig.Diagnostic] {
    var out: [PortableSharedConfig.Diagnostic] = []
    func add(_ path: [String], _ message: String) {
        out.append(PortableSharedConfig.Diagnostic(
            stage: .schema, code: "CONFIG_SCHEMA_INVALID", path: path, message: message
        ))
    }
    func unknown(_ value: Any?, _ allowed: [String], _ path: [String]) {
        guard let object = value as? [String: Any] else { return }
        for key in object.keys where !allowed.contains(key) {
            add(path + [key], "unknown field")
        }
    }

    unknown(document, ["apiVersion", "contractVersion", "agent", "extensions", "mcpServers"], [])
    if portableSharedHasNull(document) {
        add([], "null is not a supported value")
    }
    if (document["apiVersion"] as? String) != PortableSharedConfig.apiVersion {
        add(["apiVersion"], "unsupported apiVersion")
    }
    if !portableSharedMatches(document["contractVersion"], "^[0-9]+\\.[0-9]+\\.[0-9]+$") {
        add(["contractVersion"], "contractVersion must be a semantic version")
    }

    guard let agent = document["agent"] as? [String: Any] else {
        add(["agent"], "agent is required")
        return out
    }
    unknown(agent, ["model", "governance", "tools", "limits", "requirements"], ["agent"])

    let model = agent["model"] as? [String: Any] ?? [:]
    if (agent["model"] as? [String: Any]) == nil { add(["agent", "model"], "model is required") }
    unknown(model, ["adapter", "model", "baseUrl", "credentials", "timeoutMs"], ["agent", "model"])
    if !portableSharedMatches(model["adapter"], "^.+$") {
        add(["agent", "model", "adapter"], "adapter is required")
    }
    if !portableSharedMatches(model["model"], "^.+$") {
        add(["agent", "model", "model"], "model is required")
    }
    if let baseURL = model["baseUrl"] {
        if !portableSharedMatches(baseURL, "^https?://") {
            add(["agent", "model", "baseUrl"], "baseUrl must be an HTTP(S) URL")
        }
    }
    if let credentialsValue = model["credentials"] {
        if let credentials = credentialsValue as? [String: Any] {
            unknown(credentials, ["apiKeyEnv"], ["agent", "model", "credentials"])
            if !portableSharedMatches(credentials["apiKeyEnv"], "^[A-Za-z_][A-Za-z0-9_]*$") {
                add(["agent", "model", "credentials", "apiKeyEnv"], "apiKeyEnv must be an environment variable name")
            }
        } else {
            add(["agent", "model", "credentials"], "credentials must be an object")
        }
    }
    if let timeout = model["timeoutMs"], portableSharedInt(timeout) == nil {
        add(["agent", "model", "timeoutMs"], "timeoutMs is outside the portable range")
    }

    let governance = agent["governance"] as? [String: Any] ?? [:]
    if (agent["governance"] as? [String: Any]) == nil {
        add(["agent", "governance"], "governance is required")
    }
    unknown(governance, ["policy", "toolScope"], ["agent", "governance"])
    if let policyValue = governance["policy"] {
        if let policy = policyValue as? [String: Any] {
            unknown(policy, ["mode", "binding"], ["agent", "governance", "policy"])
            let mode = policy["mode"] as? String
            if mode == "required" {
                if !portableSharedMatches(policy["binding"], "^.+$") {
                    add(["agent", "governance", "policy", "binding"], "required policy needs a binding")
                }
            } else if mode == "none" {
                if let binding = policy["binding"] {
                    if let text = binding as? String {
                        if !text.isEmpty {
                            add(["agent", "governance", "policy", "binding"], "no-policy mode must not set a binding")
                        }
                    } else {
                        add(["agent", "governance", "policy", "binding"], "no-policy mode must not set a binding")
                    }
                }
            } else {
                add(["agent", "governance", "policy", "mode"], "unsupported policy mode")
            }
        } else {
            add(["agent", "governance", "policy"], "policy must be an object")
        }
    }

    let scope = governance["toolScope"] as? [String: Any] ?? [:]
    if (governance["toolScope"] as? [String: Any]) == nil {
        add(["agent", "governance", "toolScope"], "toolScope is required")
    }
    unknown(scope, ["mode", "names"], ["agent", "governance", "toolScope"])
    let scopeMode = scope["mode"] as? String
    let scopeNames = scope["names"] as? [Any]
    if scopeMode == "none" || scopeMode == "all-registered" {
        if let names = scope["names"], !(names is NSNull) {
            if let list = names as? [Any], !list.isEmpty {
                add(["agent", "governance", "toolScope", "names"], "names are not valid for this scope mode")
            } else if !(names is [Any]) {
                add(["agent", "governance", "toolScope", "names"], "names are not valid for this scope mode")
            }
        }
    } else if scopeMode == "named" {
        if let list = scopeNames, !list.isEmpty,
           list.allSatisfy({ ($0 as? String)?.isEmpty == false }) {
            if Set(list.compactMap { $0 as? String }).count != list.count {
                add(["agent", "governance", "toolScope", "names"], "named scope names must be unique")
            }
        } else {
            add(["agent", "governance", "toolScope", "names"], "named scope needs non-empty names")
        }
    } else {
        add(["agent", "governance", "toolScope", "mode"], "unsupported tool scope mode")
    }

    if let toolsValue = agent["tools"] {
        if let tools = toolsValue as? [Any] {
            for (index, item) in tools.enumerated() {
                guard let tool = item as? [String: Any] else {
                    add(["agent", "tools", String(index)], "tool entry must be an object")
                    continue
                }
                unknown(tool, ["name", "binding"], ["agent", "tools", String(index)])
                if !portableSharedMatches(tool["name"], "^.+$") {
                    add(["agent", "tools", String(index), "name"], "tool name is required")
                }
                if !portableSharedMatches(tool["binding"], "^.+$") {
                    add(["agent", "tools", String(index), "binding"], "tool binding is required")
                }
            }
        } else {
            add(["agent", "tools"], "tools must be an array")
        }
    }

    if let limitsValue = agent["limits"] {
        if let limits = limitsValue as? [String: Any] {
            unknown(limits, ["maxSteps"], ["agent", "limits"])
            if let maxSteps = limits["maxSteps"], portableSharedInt(maxSteps) == nil {
                add(["agent", "limits", "maxSteps"], "maxSteps is outside the portable range")
            }
        } else {
            add(["agent", "limits"], "limits must be an object")
        }
    }

    if let requirementsValue = agent["requirements"] {
        if let requirements = requirementsValue as? [Any] {
            var seen = Set<String>()
            for (index, requirement) in requirements.enumerated() {
                guard portableSharedMatches(requirement, "^[a-z0-9][a-z0-9.-]*$") else {
                    add(["agent", "requirements", String(index)], "invalid capability identifier")
                    continue
                }
                let text = requirement as? String ?? ""
                if !seen.insert(text).inserted {
                    add(["agent", "requirements", String(index)], "duplicate capability identifier")
                }
            }
        } else {
            add(["agent", "requirements"], "requirements must be an array")
        }
    }

    if let extensionsValue = document["extensions"] {
        if let extensions = extensionsValue as? [Any] {
            for (index, item) in extensions.enumerated() {
                guard let extensionValue = item as? [String: Any] else {
                    add(["extensions", String(index)], "extension entry must be an object")
                    continue
                }
                unknown(extensionValue, ["id", "required", "config"], ["extensions", String(index)])
                if !portableSharedMatches(extensionValue["id"], "^[a-z][a-z0-9-]*([.][a-z0-9][a-z0-9-]*)+[.]v[0-9]+$") {

                    add(["extensions", String(index), "id"], "extension id must be a versioned stable identifier")
                }
                if let required = extensionValue["required"], portableSharedBool(required) == nil {
                    add(["extensions", String(index), "required"], "required must be a boolean")
                }
                if let config = extensionValue["config"], !(config is [String: Any]) {
                    add(["extensions", String(index), "config"], "extension config must be a JSON object")
                }
            }
        } else {
            add(["extensions"], "extensions must be an array")
        }
    }

    if let serversValue = document["mcpServers"] {
        if let servers = serversValue as? [Any] {
            let allowedCapabilities = ["tools.list", "tools.call", "tools.read"]
            for (index, item) in servers.enumerated() {
                guard let server = item as? [String: Any] else {
                    add(["mcpServers", String(index)], "MCP server entry must be an object")
                    continue
                }
                let path = ["mcpServers", String(index)]
                unknown(server, ["id", "transport", "required", "capabilities", "binding"], path)
                if !portableSharedMatches(
                    server["id"], "^[a-z][a-z0-9-]*([.][a-z0-9][a-z0-9-]*)+[.]v[0-9]+$"
                ) {
                    add(path + ["id"], "MCP server id must be a versioned stable identifier")
                }
                if (server["transport"] as? String) != "host-bound" {
                    add(path + ["transport"], "only host-bound MCP transport is supported")
                }
                if let required = server["required"], portableSharedBool(required) == nil {
                    add(path + ["required"], "required must be a boolean")
                }
                if !portableSharedMatches(server["binding"], "^.+$") {
                    add(path + ["binding"], "MCP server binding is required")
                }
                if let capabilitiesValue = server["capabilities"] {
                    if let capabilities = capabilitiesValue as? [Any] {
                        var seen = Set<String>()
                        for (capIndex, capability) in capabilities.enumerated() {
                            let capPath = path + ["capabilities", String(capIndex)]
                            guard let text = capability as? String,
                                  allowedCapabilities.contains(text) else {
                                add(capPath, "unsupported MCP capability")
                                continue
                            }
                            if !seen.insert(text).inserted {
                                add(capPath, "duplicate MCP capability")
                            }
                        }
                    } else {
                        add(path + ["capabilities"], "capabilities must be an array")
                    }
                }
            }
        } else {
            add(["mcpServers"], "mcpServers must be an array")
        }
    }
    return out
}

private func portableSharedSemanticDiagnostics(
    _ document: [String: Any],
    allowNoPolicy: Bool
) -> [PortableSharedConfig.Diagnostic] {
    var out: [PortableSharedConfig.Diagnostic] = []
    func add(_ code: String, _ path: [String], _ message: String) {
        out.append(PortableSharedConfig.Diagnostic(
            stage: .semantics, code: code, path: path, message: message
        ))
    }

    let agent = document["agent"] as? [String: Any] ?? [:]
    let governance = agent["governance"] as? [String: Any] ?? [:]
    let policy = governance["policy"] as? [String: Any]

    if policy == nil {
        add("CONFIG_POLICY_REQUIRED", ["agent", "governance", "policy"],
            "policy must be explicitly configured or explicitly opted out")
    } else if let policy = policy {
        if (policy["mode"] as? String) == "none", !allowNoPolicy {
            add("CONFIG_POLICY_NOT_PERMITTED", ["agent", "governance", "policy", "mode"],
                "no-policy mode requires a trusted host opt-in")
        }
        if let binding = policy["binding"] as? String, !binding.isEmpty, !portableSharedBindingSafe(binding) {
            add("CONFIG_BINDING_INVALID", ["agent", "governance", "policy", "binding"],
                "binding must be a stable identifier, not a URL or path")
        }
    }

    var declared = Set<String>()
    var duplicateNames = Set<String>()
    let tools = agent["tools"] as? [Any] ?? []
    for (index, item) in tools.enumerated() {
        guard let tool = item as? [String: Any] else { continue }
        if let name = tool["name"] as? String {
            if declared.contains(name) {
                duplicateNames.insert(name)
            } else {
                declared.insert(name)
            }
        }
        if let binding = tool["binding"] as? String, !binding.isEmpty, !portableSharedBindingSafe(binding) {
            add("CONFIG_BINDING_INVALID", ["agent", "tools", String(index), "binding"],
                "binding must be a stable identifier, not a URL or path")
        }
    }
    for _ in duplicateNames.sorted() {
        add("CONFIG_DUPLICATE_TOOL", ["agent", "tools"], "duplicate tool name")
    }

    let scope = governance["toolScope"] as? [String: Any] ?? [:]
    if (scope["mode"] as? String) == "named", let names = scope["names"] as? [Any] {
        for (index, name) in names.enumerated() {
            if let text = name as? String, !declared.contains(text) {
                add("CONFIG_SCOPE_UNKNOWN_TOOL",
                    ["agent", "governance", "toolScope", "names", String(index)],
                    "named scope references an undeclared tool")
            }
        }
    }

    let extensions = document["extensions"] as? [Any] ?? []
    var declaredExtensions = Set<String>()
    var duplicateExtension = false
    for extensionValue in extensions {
        guard let extensionValue = extensionValue as? [String: Any],
              let identifier = extensionValue["id"] as? String else { continue }
        if declaredExtensions.contains(identifier) {
            duplicateExtension = true
        } else {
            declaredExtensions.insert(identifier)
        }
    }
    if duplicateExtension {
        add("CONFIG_DUPLICATE_EXTENSION", ["extensions"], "duplicate extension id")
    }

    let servers = document["mcpServers"] as? [Any] ?? []
    var declaredServers = Set<String>()
    var duplicateServer = false
    for (index, item) in servers.enumerated() {
        guard let server = item as? [String: Any] else { continue }
        if let identifier = server["id"] as? String {
            if declaredServers.contains(identifier) {
                duplicateServer = true
            } else {
                declaredServers.insert(identifier)
            }
        }
        if let binding = server["binding"] as? String,
           !binding.isEmpty,
           !portableSharedBindingSafe(binding) {
            add("CONFIG_BINDING_INVALID",
                ["mcpServers", String(index), "binding"],
                "binding must be a stable identifier, not a URL or path")
        }
    }
    if duplicateServer {
        add("CONFIG_DUPLICATE_MCP_SERVER", ["mcpServers"], "duplicate MCP server id")
    }
    return out
}
